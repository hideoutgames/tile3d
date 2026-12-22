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
        case .fly: "Fly"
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
}

private extension Motion {
    /// How far the model goes up, as a share of its height.
    var rise: Float {
        switch self {
        case .jump, .bounce: 0.6
        case .fly: 0.5
        case .float, .pop: 0.25
        default: 0.06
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
        VStack(alignment: .leading, spacing: 14) {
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
            if hasRig {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(MotionCard.size.width), spacing: 10), count: 3), spacing: 12) {
                    ForEach(Motion.all(for: editor.project.skeleton.withRoles.kind)) { motion in
                        MotionCard(title: Text(motion.title), pictures: previews.pictures[motion]) {
                            animation.add(motion)
                            close()
                        }
                    }
                }
                .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    ForEach(SkeletonKind.allCases) { kind in
                        SkeletonButton(kind: kind) { kind in withAnimation(.snappy(duration: 0.3)) { editor.rigging.fit(kind) } }
                    }
                }
            }
        }
        .padding(16)
        .animation(.snappy(duration: 0.3), value: hasRig)
        .task(id: hasRig ? editor.project.skeleton : nil) { await previews.load(editor) }
    }
}

private struct MotionCard: View {
    static let size = CGSize(width: 116, height: 96)

    let title: Text
    let pictures: [Image]?
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.fill.tertiary)
                    .overlay {
                        if let pictures, !pictures.isEmpty {
                            TimelineView(.periodic(from: .now, by: 1 / MotionPreviews.rate)) { context in
                                let step = Int(context.date.timeIntervalSinceReferenceDate * MotionPreviews.rate)
                                pictures[isStill ? pictures.count / 3 : step % pictures.count].resizable().scaledToFit()
                            }
                            .transition(.opacity)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 18))
                    .frame(width: Self.size.width, height: Self.size.height)
                title.font(.footnote.weight(.medium)).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 18))
        .hoverEffect(.lift)
    }
}

/// Small moving pictures of every motion, drawn once with the model as it is.
@Observable
private final class MotionPreviews {
    static let rate = 14.0
    private(set) var pictures: [Motion: [Image]] = [:]

    func load(_ editor: Editor) async {
        pictures = [:]
        guard editor.project.hasRig else { return }
        while editor.rigging.isWeighting { try? await Task.sleep(for: .milliseconds(30)) }
        let project = editor.project.solo, meshes = project.layers.map(\.mesh)
        guard let bounds = project.bounds else { return }
        let width = Int(MotionCard.size.width) * 2, height = Int(MotionCard.size.height) * 2
        for motion in Motion.all(for: project.skeleton.withRoles.kind) {
            guard let clip = motion.clip(named: "", skeleton: project.skeleton, meshes: meshes) else { continue }
            let count = max(Int((clip.duration * Self.rate).rounded()), 2)
            // Leaves room for whatever leaves the ground.
            let rise = SIMD3(0, (bounds.max.y - bounds.min.y) * motion.rise, 0)
            var camera = OrbitCamera()
            camera.frame((bounds.min, bounds.max + rise))
            (camera.yaw, camera.pitch) = (0.65, 0.22)
            camera.distance = simd_length(bounds.max + rise - bounds.min) / 2 / sin(OrbitCamera.fieldOfView / 2)
            var images: [Image] = []
            for index in 0..<count {
                guard !Task.isCancelled else { return }
                var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
                frame.apply { clip.pose(of: $0, at: Double(index) / Double(count) * Double(clip.frameCount)) }
                guard let picture = Renderer.pictures?.picture(of: frame, width: width, height: height) else { return }
                images.append(Image(decorative: picture.cgImage, scale: 2))
                await Task.yield()
            }
            withAnimation(.easeOut(duration: 0.2)) { pictures[motion] = images }
        }
    }
}
