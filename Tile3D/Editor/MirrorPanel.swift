import SwiftUI
import simd

/// Switches a mirror on and opens the panel that explains it. It looks the same in every mode.
struct MirrorButton<Panel: View>: View {
    @Binding var isOn: Bool
    @Binding var showsPanel: Bool
    @ViewBuilder let panel: Panel

    var body: some View {
        BarButton(title: "Mirror", symbol: Symbols.flipHorizontally, isOn: isOn) {
            isOn = true
            showsPanel.toggle()
        }
        .popover(isPresented: $showsPanel) { panel.presentationCompactAdaptation(.popover) }
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

/// Shows with a moving picture what a mirror does, and which ways it can turn things around.
struct MirrorPanel<Action: View>: View {
    @Binding var isOn: Bool
    /// 0 for left and right, 1 for up and down, 2 for front and back.
    @Binding var axes: Set<Int>
    let subject: MirrorPicture.Subject
    /// What else can be done, below everything else.
    @ViewBuilder let action: Action

    /// Without any direction left there is no mirror, and choosing one brings it back.
    private func includes(_ axis: Int) -> Binding<Bool> {
        Binding { isOn && axes.contains(axis) } set: { isIncluded in
            if isIncluded {
                axes = isOn ? axes.union([axis]) : [axis]
                isOn = true
            } else if axes.count > 1 {
                axes.remove(axis)
            } else {
                isOn = false
            }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Toggle(isOn: $isOn) { Text("Mirror").font(.headline) }
            Group {
                MirrorPicture(subject: subject, axes: axes)
                    .frame(height: 176)
                    .background(.background.opacity(0.8), in: .rect(cornerRadius: 16))
                Text("What you do on one side also happens on the other. Drag the handle to move the mirror.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .opacity(isOn ? 1 : 0.35)
            HStack(spacing: 10) {
                SwitchTile(title: "Left and Right", symbol: "arrow.left.and.right", isOn: includes(0))
                if subject == .model { SwitchTile(title: "Front and Back", symbol: "arrow.down.left.and.arrow.up.right", isOn: includes(2)) }
                SwitchTile(title: "Up and Down", symbol: "arrow.up.and.down", isOn: includes(1))
            }
            action
        }
        .padding(20)
        .frame(width: 340)
        .animation(.snappy(duration: 0.2), value: isOn)
    }
}

/// The mirror of the model, for Model mode and for painting on the model.
struct ModelMirrorButton: View {
    let editor: Editor
    @Bindable private var mirror: ModelMirror

    init(editor: Editor) {
        self.editor = editor
        mirror = editor.mirror
    }

    var body: some View {
        MirrorButton(isOn: $mirror.isOn, showsPanel: $mirror.showsPanel) {
            MirrorPanel(isOn: $mirror.isOn, axes: $mirror.axes, subject: .model) {
                if editor.mode == .model { CopySideButton(modeling: editor.modeling) }
            }
        }
    }
}

/// Completes a model of which only one half is finished. It keeps its place when both halves are the same, so that nothing else in the panel moves.
private struct CopySideButton: View {
    let modeling: ModelingController

    var body: some View {
        let sides = modeling.mirrorSides
        if modeling.editor.activeLayer?.mesh.isEmpty == false {
            Group {
                if sides.count == 1 {
                    Button { modeling.copySide(sides[0]) } label: { label }
                } else {
                    Menu {
                        ForEach(sides) { side in
                            Button { modeling.copySide(side) } label: { Label { Text(side.title) } icon: { Image(systemName: side.symbol) } }
                        }
                    } label: { label }
                    .menuOrder(.fixed)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .needs(modeling.isSymmetric ? "Both sides already match" : sides.isEmpty ? modeling.editor.activeLayer?.editNeeds ?? "Both sides already match" : nil)
        }
    }

    private var label: some View { Label("Copy to the Other Side", systemImage: "square.filled.on.square").frame(maxWidth: .infinity) }
}

/// Something is built on one side of a mirror, and the same appears on the other one, over and over again.
struct MirrorPicture: View {
    enum Subject { case model, sheet }

    let subject: Subject
    let axes: Set<Int>
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let duration = 4.6
    /// When everything is there and nothing fades yet.
    private static let restingTime = 3.4

    var body: some View {
        TimelineView(.animation(paused: reducesMotion)) { timeline in
            let time = reducesMotion ? Self.restingTime : max(timeline.date.timeIntervalSince(start), 0).truncatingRemainder(dividingBy: Self.duration)
            Canvas { context, size in
                if subject == .model { drawModel(&context, size, time) } else { drawSheet(&context, size, time) }
            }
        }
        .onChange(of: axes) { start = .now }
        .accessibilityHidden(true)
    }

    /// From 0 to 1 within some time after a moment.
    private func share(_ time: Double, after moment: Double, for length: Double) -> Double {
        let t = min(max((time - moment) / length, 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func fade(_ time: Double) -> Double { 1 - share(time, after: Self.duration - 0.5, for: 0.4) }

    // MARK: Model

    private static let taps = [0.6, 1.4, 2.2]

    private func drawModel(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let mirrorsUp = axes.contains(1), floor: Float = mirrorsUp ? -2.2 : 0
        let camera = OrbitCamera(
            target: SIMD3(0, mirrorsUp ? 0 : 0.78, 0), yaw: 0.5, pitch: 0.46, distance: mirrorsUp ? 8 : 6, isOrthographic: true)
        func place(_ point: SIMD3<Float>) -> CGPoint { camera.project(point, in: size) ?? .zero }
        func outline(_ points: [SIMD3<Float>]) -> Path { Path { $0.addLines(points.map(place)); $0.closeSubpath() } }

        for line in -5...5 {
            let at = Float(line)
            for (a, b) in [(SIMD3<Float>(at, floor, -4), SIMD3<Float>(at, floor, 4)), (SIMD3(-5, floor, at), SIMD3(5, floor, at))] where abs(a.z) <= 4 {
                context.stroke(Path { $0.addLines([place(a), place(b)]) }, with: .color(.primary.opacity(0.08)), lineWidth: 1)
            }
        }

        // The corners of the blocks on the side that is being built, with the first one next to every mirror.
        let first = SIMD3<Float>(axes.contains(0) ? 0 : -0.5, 0, axes.contains(2) ? 0 : -0.5)
        let beside: SIMD3<Float> = axes.contains(2) ? SIMD3(axes.contains(0) ? 1 : 0, 0, 1) : SIMD3(1, 0, 0)
        let cells = [first, first + beside, first + .up], fade = fade(time)

        /// The blocks on one side of every mirror, from the farthest to the closest.
        func drawBlocks(_ signs: [Int: Float]) {
            let isTwin = signs.values.contains { $0 < 0 }
            let blocks = cells.enumerated().map { index, cell in
                (index, signs.reduce(into: cell) { corner, side in if side.value < 0 { corner[side.key] = -corner[side.key] - 1 } })
            }
            for (index, corner) in blocks.sorted(by: { simd_dot($0.1, camera.back) < simd_dot($1.1, camera.back) }) {
                let shown = share(time, after: Self.taps[index] + (isTwin ? 0.1 : 0), for: 0.24)
                guard shown > 0 else { continue }
                // Blocks grow out of the side that faces the mirror.
                let grown = Float(0.6 + 0.4 * shown), height: Float = signs[1] == -1 ? 1 : 0, middle = corner + SIMD3(0.5, height, 0.5)
                func point(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { middle + SIMD3(x - 0.5, y - height, z - 0.5) * grown }
                var block = context
                block.opacity = shown * fade
                let color = Color.accentColor.mix(with: .white, by: isTwin ? 0.45 : 0)
                for (corners, light) in [
                    ([point(0, 1, 1), point(1, 1, 1), point(1, 1, 0), point(0, 1, 0)], 0.28),
                    ([point(0, 0, 1), point(1, 0, 1), point(1, 1, 1), point(0, 1, 1)], 0),
                    ([point(1, 0, 1), point(1, 0, 0), point(1, 1, 0), point(1, 1, 1)], -0.2)
                ] {
                    let path = outline(corners), shade = color.mix(with: light > 0 ? .white : .black, by: abs(light))
                    block.fill(path, with: .color(shade))
                    block.stroke(path, with: .color(shade), lineWidth: 0.5)
                }
            }
        }
        /// The part of a mirror on one side of those that were drawn before.
        func drawGlass(_ axis: Int, _ signs: [Int: Float]) {
            func range(_ other: Int) -> (low: Float, high: Float) {
                let low = other == 1 ? floor : -1.9, high: Float = other == 1 ? (mirrorsUp ? 2.2 : 2.5) : 1.9
                return signs[other].map { $0 < 0 ? (low, 0) : (0, high) } ?? (low, high)
            }
            let isLevel = axis == 1, across = axis == 0 ? 2 : 0, up = isLevel ? 2 : 1, a = range(across), b = range(up)
            func point(_ x: Float, _ y: Float) -> SIMD3<Float> {
                var point = SIMD3<Float>.zero
                (point[across], point[up]) = (x, y)
                return point
            }
            let path = outline([point(a.low, b.low), point(a.high, b.low), point(a.high, b.high), point(a.low, b.high)])
            let fading = Gradient(colors: [.accentColor.opacity(0.36), .accentColor.opacity(0.08)])
            context.fill(path, with: isLevel ? .color(.accentColor.opacity(0.24)) : .linearGradient(fading, startPoint: place(point(0, floor)), endPoint: place(point(0, 2.5))))
            guard isLevel || b.low == floor else { return }
            context.stroke(
                isLevel ? path : Path { $0.addLines([place(point(a.low, b.low)), place(point(a.high, b.low))]) }, with: .color(.accentColor.opacity(0.9)),
                lineWidth: isLevel ? 1 : 2)
        }
        /// From the far side of every mirror to the near one, with the glass between them.
        func draw(_ mirrors: ArraySlice<Int>, _ signs: [Int: Float]) {
            guard let axis = mirrors.first else { return drawBlocks(signs) }
            draw(mirrors.dropFirst(), signs.merging([axis: -1]) { $1 })
            drawGlass(axis, signs)
            draw(mirrors.dropFirst(), signs.merging([axis: 1]) { $1 })
        }
        draw(ArraySlice([0, 2, 1].filter(axes.contains)), [:])

        // A finger goes from block to block.
        let spots = cells.map { place($0 + SIMD3(0.5, 0, 0.5)) }
        var spot = spots[0]
        for index in 1..<spots.count {
            let way = share(time, after: Self.taps[index - 1] + 0.25, for: 0.4)
            spot = CGPoint(x: spot.x + (spots[index].x - spot.x) * way, y: spot.y + (spots[index].y - spot.y) * way)
        }
        let press = Self.taps.map { tap in share(time, after: tap - 0.14, for: 0.14) - share(time, after: tap + 0.06, for: 0.16) }.max() ?? 0
        drawFinger(&context, at: spot, press: press, opacity: share(time, after: 0.15, for: 0.25) - share(time, after: 2.5, for: 0.3))
    }

    private func drawFinger(_ context: inout GraphicsContext, at spot: CGPoint, press: Double, opacity: Double) {
        guard opacity > 0 else { return }
        let radius = 15 - 4 * press
        var finger = context
        finger.opacity = opacity
        finger.addFilter(.shadow(color: .black.opacity(0.35), radius: 4, y: 1))
        finger.fill(Path(ellipseIn: CGRect(x: spot.x - radius, y: spot.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(0.78 + 0.2 * press)))
    }

    // MARK: Sheet

    /// The outline of a gem and the light in it, from the top to the left, counted from the middle.
    private static let quarter = [(0, 5), (1, 4), (2, 3), (3, 2), (4, 1), (5, 0), (2, 1), (1, 2)]

    private func drawSheet(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let pixel = (size.height - 34) / 12, middle = CGPoint(x: size.width / 2, y: size.height / 2 + 6), half = 6
        func frame(_ x: Int, _ y: Int) -> CGRect { CGRect(x: middle.x + CGFloat(x) * pixel, y: middle.y + CGFloat(y) * pixel, width: pixel, height: pixel) }
        for line in -half...half {
            let at = CGFloat(line) * pixel, end = CGFloat(half) * pixel
            for (a, b) in [(CGPoint(x: at, y: -end), CGPoint(x: at, y: end)), (CGPoint(x: -end, y: at), CGPoint(x: end, y: at))] {
                context.stroke(Path { $0.addLines([a, b].map { CGPoint(x: middle.x + $0.x, y: middle.y + $0.y) }) }, with: .color(.primary.opacity(0.1)), lineWidth: 1)
            }
        }

        // The pencil draws everything that no mirror adds: a half, or a quarter with two mirrors.
        let quarter = Self.quarter.map { (x: -$0.0 - 1, y: -$0.1 - 1) }
        let ring = quarter.prefix(6), light = quarter.suffix(2)
        let mirrorsSides = axes.contains(0), mirrorsEnds = axes.contains(1)
        let drawn: [(x: Int, y: Int, isLight: Bool)] = switch (mirrorsSides, mirrorsEnds) {
        case (true, true): ring.map { ($0.x, $0.y, false) } + light.map { ($0.x, $0.y, true) }
        case (false, true): ring.reversed().map { ($0.x, $0.y, false) } + ring.map { (-$0.x - 1, $0.y, false) } + light.map { ($0.x, $0.y, true) }
        default: ring.map { ($0.x, $0.y, false) } + ring.reversed().map { ($0.x, -$0.y - 1, false) } + light.map { ($0.x, $0.y, true) }
        }
        let begin = 0.5, pace = 2.4 / Double(drawn.count), fade = fade(time)
        for (index, dot) in drawn.enumerated() {
            for (x, y, isTwin) in [(dot.x, dot.y, false), (-dot.x - 1, dot.y, true), (dot.x, -dot.y - 1, true), (-dot.x - 1, -dot.y - 1, true)] {
                guard x == dot.x || mirrorsSides, y == dot.y || mirrorsEnds else { continue }
                let shown = share(time, after: begin + Double(index) * pace + (isTwin ? 0.05 : 0), for: 0.12)
                guard shown > 0 else { continue }
                let color = Color.accentColor.mix(with: .white, by: (dot.isLight ? 0.55 : 0) + (isTwin ? 0.3 : 0))
                context.fill(Path(frame(x, y).insetBy(dx: 0.5, dy: 0.5)), with: .color(color.opacity(shown * fade)))
            }
        }

        let end = CGFloat(half) * pixel + 6
        for isUpright in [true, false] where isUpright ? mirrorsSides : mirrorsEnds {
            let a = isUpright ? CGPoint(x: middle.x, y: middle.y - end) : CGPoint(x: middle.x - end, y: middle.y)
            let b = isUpright ? CGPoint(x: middle.x, y: middle.y + end) : CGPoint(x: middle.x + end, y: middle.y)
            context.stroke(Path { $0.addLines([a, b]) }, with: .color(.white.opacity(0.8)), lineWidth: 4)
            context.stroke(Path { $0.addLines([a, b]) }, with: .color(.accentColor), lineWidth: 2)
            let knob = CGRect(x: a.x - 5, y: a.y - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: knob), with: .color(.white))
            context.stroke(Path(ellipseIn: knob), with: .color(.accentColor), lineWidth: 2)
        }

        let step = min(max((time - begin) / pace, 0), Double(drawn.count - 1)), last = min(Int(step) + 1, drawn.count - 1), rest = step - step.rounded(.down)
        let from = drawn[Int(step)], to = drawn[last]
        let tip = CGPoint(
            x: middle.x + (CGFloat(from.x) + CGFloat(to.x - from.x) * rest + 0.5) * pixel, y: middle.y + (CGFloat(from.y) + CGFloat(to.y - from.y) * rest + 0.5) * pixel)
        var pencil = context
        pencil.opacity = share(time, after: 0.2, for: 0.2) - share(time, after: 3.1, for: 0.25)
        pencil.addFilter(.shadow(color: .black.opacity(0.3), radius: 3, y: 1))
        pencil.draw(Text(Image(systemName: "pencil")).font(.system(size: 25, weight: .semibold)).foregroundStyle(.primary), at: tip, anchor: UnitPoint(x: 0.12, y: 0.9))
    }
}
