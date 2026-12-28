import SwiftUI
import simd

extension Motion {
    var title: LocalizedStringResource {
        switch self {
        case .idle: "Idle"
        case .walk: "Walk"
        case .run: "Run"
        case .jump: "Jump"
        case .wave: "Wave"
        case .attack: "Attack"
        case .hurt: "Hurt"
        case .fall: "Fall"
        case .dance: "Dance"
        case .eat: "Eat"
        case .sit: "Sit"
        case .fly: "Fly"
        case .glide: "Glide"
        case .flap: "Flap"
        case .peck: "Peck"
        case .sway: "Sway"
        case .wiggle: "Wiggle"
        case .spin: "Spin"
        case .float: "Float"
        case .bounce: "Bounce"
        case .shake: "Shake"
        case .pop: "Pop"
        }
    }

    /// The moment that tells the most about it, from 0 at the beginning to 1 at the end.
    fileprivate var telling: Double {
        switch self {
        case .fall, .sit: 1
        case .run, .jump, .attack, .bounce: 0.5
        case .peck: 0.43
        case .hurt: 0.2
        default: 0.3
        }
    }
}

/// Ready made motion, shown on the model itself. A model without a skeleton gets one here first.
struct MotionGallery: View {
    let animation: AnimationController
    let close: () -> Void
    @State private var previews = MotionPreviews()

    private var editor: Editor { animation.editor }
    private var hasRig: Bool { editor.project.hasRig }

    var body: some View {
        VStack(alignment: .leading, spacing: MotionGrid.gap) {
            HStack {
                Text(hasRig ? "New Animation" : "What is your model?")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // Starts without any keys, also for models that move without bones.
                Button("Empty") {
                    animation.addClip()
                    close()
                }
            }
            .padding(.horizontal, 4)
            .frame(height: MotionGrid.titleHeight)
            if hasRig {
                cards(Motion.all(for: editor.project.skeleton)).transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    ForEach(SkeletonKind.allCases) { kind in
                        SkeletonButton(kind: kind) { kind in withAnimation(.snappy(duration: 0.3)) { editor.rigging.fit(kind) } }
                    }
                }
            }
        }
        .padding(MotionGrid.padding)
        .animation(.snappy(duration: 0.3), value: hasRig)
        .task(id: hasRig ? editor.project.skeleton : nil) { await previews.load(editor) }
    }

    @ViewBuilder private func cards(_ motions: [Motion]) -> some View {
        let grid = MotionGrid(count: motions.count, room: animation.freeArea)
        let rows = VStack(alignment: .leading, spacing: MotionGrid.gap) {
            ForEach(0..<grid.rows, id: \.self) { row in
                HStack(spacing: MotionGrid.gap) {
                    ForEach(motions.dropFirst(row * grid.columns).prefix(grid.columns)) { motion in
                        MotionCard(motion: motion, preview: previews.known[motion]) {
                            animation.add(motion, ready: previews.known[motion]?.clip)
                            close()
                        }
                    }
                }
            }
        }
        if grid.shown == grid.rows {
            rows.frame(width: grid.size.width, height: grid.size.height, alignment: .topLeading)
        } else {
            FadingScroll { rows }.frame(width: grid.size.width, height: grid.size.height)
        }
    }
}

/// Fades out at the bottom for as long as there is more below.
private struct FadingScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isAtEnd = false

    var body: some View {
        ScrollView { content }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 4 } action: { isAtEnd = $1 }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 36)
                }
                .animation(.easeOut(duration: 0.15), value: isAtEnd)
            }
    }
}

/// How the cards stand in rows. They are as full as they can be, and only whole ones show.
nonisolated struct MotionGrid: Equatable {
    static let picture = CGSize(width: 116, height: 96), card = CGSize(width: 116, height: 120)
    static let gap: CGFloat = 12, padding: CGFloat = 16, titleHeight: CGFloat = 24

    let columns: Int
    let rows: Int
    /// How many rows there is room for. The others can be scrolled to.
    let shown: Int

    /// `room` is what a window leaves for the whole gallery.
    init(count: Int, room: CGSize) {
        func fitting(_ length: CGFloat, _ card: CGFloat) -> Int { max(Int((length + Self.gap) / (card + Self.gap)), 1) }
        func rows(_ columns: Int) -> Int { max((count + columns - 1) / columns, 1) }
        let widest = max(fitting(room.width - 2 * Self.padding, Self.card.width), 2)
        let highest = fitting(room.height - 2 * Self.padding - Self.titleHeight - Self.gap, Self.card.height)
        // Nothing should have to be scrolled to. Apart from that, nine are three by three, and seven or eight are two rows of four.
        func cost(_ columns: Int) -> Double {
            let hidden = max(count - highest * columns, 0), empty = rows(columns) * columns - count
            return Double(hidden * 10 + empty + (columns > 4 ? 3 : 0)) + Double(rows(columns)) * 1.5
        }
        columns = (2...min(widest, 5)).min { cost($0) < cost($1) }!
        self.rows = rows(columns)
        shown = min(self.rows, highest)
    }

    /// The room that the cards take.
    var size: CGSize {
        CGSize(width: CGFloat(columns) * (Self.card.width + Self.gap) - Self.gap, height: CGFloat(shown) * (Self.card.height + Self.gap) - Self.gap)
    }
}

private struct MotionCard: View {
    let motion: Motion
    let preview: MotionPreviews.Preview?
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.fill.tertiary)
                    .overlay { if let preview { picture(preview).transition(.opacity) } }
                    .clipShape(.rect(cornerRadius: 18))
                    .frame(width: MotionGrid.picture.width, height: MotionGrid.picture.height)
                Text(motion.title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: MotionGrid.card.width, height: MotionGrid.card.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 18))
        .hoverEffect(.lift)
    }

    @ViewBuilder private func picture(_ preview: MotionPreviews.Preview) -> some View {
        if isStill || preview.pictures.isEmpty {
            preview.still.resizable().scaledToFit()
        } else {
            TimelineView(.periodic(from: .now, by: 1 / MotionPreviews.rate)) { context in
                // Whatever ends stays that way for a moment before it begins again.
                let count = preview.pictures.count, rest = preview.clip.loops ? 0 : Int(MotionPreviews.rate * 0.8)
                let step = Int(context.date.timeIntervalSinceReferenceDate * MotionPreviews.rate) % (count + rest)
                preview.pictures[min(step, count - 1)].resizable().scaledToFit()
            }
        }
    }
}

/// Small moving pictures of every motion, drawn once with the model as it is.
@Observable
private final class MotionPreviews {
    struct Preview {
        let clip: Clip
        /// The most telling picture. It is there before all the others.
        let still: Image
        var pictures: [Image] = []
    }

    static let rate = 14.0
    private(set) var known: [Motion: Preview] = [:]

    func load(_ editor: Editor) async {
        known = [:]
        guard editor.project.hasRig else { return }
        while editor.rigging.isWeighting, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
        let project = editor.project.solo, skeleton = project.skeleton, motions = Motion.all(for: skeleton)
        guard let bounds = project.bounds else { return }
        let puppet = await Self.puppet(skeleton, project.activeObject.pictureLayers.map(\.mesh)), front = puppet.heading.act(.forward), turn = atan2(front.x, front.z)
        var cameras: [Motion: OrbitCamera] = [:]
        for motion in motions {
            let clip = await Self.clip(motion, puppet)
            guard !Task.isCancelled else { return }
            guard let clip else { continue }
            let poses = Self.poses(clip)
            var camera = OrbitCamera()
            (camera.yaw, camera.pitch) = (turn + 0.65, 0.22)
            camera.fit(project.outerPoints(poses), around: (bounds.min + bounds.max) / 2, into: CGRect(origin: .zero, size: Self.size).insetBy(dx: 18, dy: 18), of: Self.size)
            cameras[motion] = camera
            guard let still = Self.picture(project, camera, turn, poses[min(Int(Double(poses.count) * motion.telling), poses.count - 1)]) else { return }
            withAnimation(.easeOut(duration: 0.2)) { known[motion] = Preview(clip: clip, still: still) }
        }
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for motion in motions {
            guard let clip = known[motion]?.clip, let camera = cameras[motion] else { continue }
            var pictures: [Image] = []
            for pose in Self.poses(clip) {
                await Task.yield()
                guard !Task.isCancelled, let picture = Self.picture(project, camera, turn, pose) else { return }
                pictures.append(picture)
            }
            known[motion]?.pictures = pictures
        }
    }

    private static let size = CGSize(width: MotionGrid.picture.width * 2, height: MotionGrid.picture.height * 2)

    private static func poses(_ clip: Clip) -> [(TrackTarget) -> Pose] {
        let count = max(Int((clip.duration * rate).rounded()), 2)
        // A loop goes on with its first picture, everything else ends with its last one.
        return (0..<count).map { index in { clip.pose(of: $0, at: Double(index) / Double(clip.loops ? count : count - 1) * Double(clip.frameCount)) } }
    }

    private static func picture(_ project: Project, _ camera: OrbitCamera, _ turn: Float, _ pose: (TrackTarget) -> Pose) -> Image? {
        var frame = SceneFrame(project: project.finished(), camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
        frame.apply(pose)
        frame.light.yaw += turn
        return Renderer.pictures?.picture(of: frame, width: Int(size.width), height: Int(size.height)).map { Image(decorative: $0.cgImage, scale: 2) }
    }

    // Large models keep the interface waiting otherwise.
    @concurrent private nonisolated static func puppet(_ skeleton: Skeleton, _ meshes: [Mesh]) async -> Puppet { Puppet(skeleton: skeleton, meshes: meshes) }
    @concurrent private nonisolated static func clip(_ motion: Motion, _ puppet: Puppet) async -> Clip? { motion.clip(named: "", for: puppet) }
}
