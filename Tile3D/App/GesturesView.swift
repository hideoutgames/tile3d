import SwiftUI

/// Everything that fingers and Apple Pencil can do on the canvas, shown instead of described.
struct GesturesView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let settings = CanvasSettings.shared

    var body: some View {
        ScrollView {
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                VStack(alignment: .leading, spacing: 26) {
                    section("Fingers", settings.drawsWithFinger ? Gesture.drawingFingers : Gesture.fingers, time)
                    section("Apple Pencil", Gesture.pencil, time)
                }
                .padding(24)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: 700, idealHeight: 640)
    }

    private func section(_ title: LocalizedStringKey, _ gestures: [Gesture], _ time: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142, maximum: 200), spacing: 16)], alignment: .leading, spacing: 18) {
                ForEach(gestures, id: \.self) { gesture in
                    GestureCard(gesture: gesture, progress: reduceMotion ? 0.62 : (time / gesture.duration).truncatingRemainder(dividingBy: 1))
                }
            }
        }
    }
}

private enum Gesture: CaseIterable {
    case tap, drag, pressDrag, press, pinch, move, undo, redo, fingerDrag, twoFingers, pencilDrag, pencilHover

    static let fingers: [Gesture] = [.tap, .drag, .pressDrag, .press, .pinch, .move, .undo, .redo]
    /// When one finger draws, two of them do the turning.
    static let drawingFingers: [Gesture] = [.tap, .fingerDrag, .press, .twoFingers, .move, .undo, .redo]
    static let pencil: [Gesture] = [.pencilDrag, .pencilHover]

    var duration: Double {
        switch self {
        case .drag, .pinch, .move, .twoFingers: 3.6
        case .pressDrag, .fingerDrag, .pencilDrag, .pencilHover: 3.4
        default: 2.8
        }
    }

    var result: LocalizedStringKey {
        switch self {
        case .tap: "Place or Select"
        case .drag: "Turn"
        case .pressDrag, .fingerDrag, .pencilDrag: "Draw"
        case .twoFingers: "Turn and Zoom"
        case .press: "Options"
        case .pinch: "Zoom"
        case .move: "Move"
        case .undo: "Undo"
        case .redo: "Redo"
        case .pencilHover: "Preview"
        }
    }

    var action: LocalizedStringKey {
        switch self {
        case .tap: "Tap"
        case .drag: "Drag"
        case .pressDrag: "Press, then drag"
        case .press: "Press"
        case .pinch: "Pinch"
        case .move: "Drag with three fingers"
        case .undo: "Tap with two fingers"
        case .redo: "Tap with three fingers"
        case .twoFingers: "Drag or pinch"
        case .fingerDrag, .pencilDrag: "Drag"
        case .pencilHover: "Hover"
        }
    }
}

private struct GestureCard: View {
    let gesture: Gesture
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                var scene = GestureScene(context: context, size: size)
                scene.draw(gesture, at: progress)
            }
            .aspectRatio(1.35, contentMode: .fit)
            .background { Backdrop() }
            .clipShape(.rect(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 1) {
                Text(gesture.result).font(.subheadline.weight(.semibold))
                Text(gesture.action).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Draws one moment of a gesture: a few blocks, and the fingers or the Pencil above them.
private struct GestureScene {
    var context: GraphicsContext
    let size: CGSize

    /// The side of a block in points.
    private var unit: CGFloat { size.height * 0.27 }
    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height * 0.53) }

    init(context: GraphicsContext, size: CGSize) {
        self.context = context
        self.size = size
    }

    mutating func draw(_ gesture: Gesture, at t: Double) {
        switch gesture {
        case .tap:
            floor()
            let press = pulse(t, 0.36)
            block(0, 0, scale: pop(t, from: 0.4, to: 0.9))
            finger(point(0, 0, 0.5), press: press, opacity: fade(t, in: 0.12, out: 0.62))
        case .drag:
            let swing = sin(t * 2 * .pi)
            cube(at: middle, side: unit * 1.7, yaw: .pi / 4 + swing * 0.75)
            finger(CGPoint(x: middle.x + swing * size.width * 0.24, y: size.height * 0.8), press: 1)
        case .twoFingers:
            let swing = sin(t * 2 * .pi), spread = 0.5 - 0.5 * cos(t * 2 * .pi)
            cube(at: middle, side: unit * (1.2 + 0.6 * spread), yaw: .pi / 4 + swing * 0.75)
            for side in [-1.0, 1] {
                finger(CGPoint(x: middle.x + swing * size.width * 0.1 + side * size.width * (0.14 + 0.14 * spread), y: middle.y - side * size.height * (0.1 + 0.12 * spread)), press: 1)
            }
        case .pressDrag, .fingerDrag, .pencilDrag:
            floor()
            let way = ease(t, 0.34, 0.74), x = -1 + 2 * way
            for index in 0..<3 where x > Double(index) - 1.5 {
                block(Double(index - 1), 0, scale: t < 0.3 ? 0 : t > 0.92 ? 1 - (t - 0.92) / 0.08 : 1, height: 0.35)
            }
            let place = point(x, 0, 0.35)
            if gesture == .pencilDrag {
                pencil(place, opacity: fade(t, in: 0.14, out: 0.84))
            } else {
                finger(place, press: t > 0.2 && t < 0.78 ? 1 : 0, hold: gesture == .pressDrag ? ease(t, 0.18, 0.32) : 0, opacity: fade(t, in: 0.1, out: 0.84))
            }
        case .press:
            floor()
            block(0, 0, height: 0.6)
            let place = point(0, 0, 0.6)
            finger(place, press: t > 0.2 && t < 0.86 ? 1 : 0, hold: ease(t, 0.2, 0.46), opacity: fade(t, in: 0.1, out: 0.92))
            menu(at: CGPoint(x: place.x, y: place.y - unit * 0.5), scale: ease(t, 0.46, 0.54) * (1 - ease(t, 0.9, 0.96)))
        case .pinch:
            let spread = 0.5 - 0.5 * cos(t * 2 * .pi)
            cube(at: middle, side: unit * (1.1 + 0.9 * spread), yaw: .pi / 4)
            for side in [-1.0, 1] {
                finger(CGPoint(x: middle.x + side * size.width * (0.12 + 0.2 * spread), y: middle.y - side * size.height * (0.1 + 0.18 * spread)), press: 1)
            }
        case .move:
            let shift = CGSize(width: sin(t * 2 * .pi) * size.width * 0.17, height: sin(t * 4 * .pi) * size.height * 0.04)
            cube(at: CGPoint(x: middle.x + shift.width, y: middle.y - size.height * 0.1 + shift.height), side: unit * 1.3, yaw: .pi / 4)
            for index in -1...1 {
                finger(CGPoint(x: middle.x + CGFloat(index) * 27 + shift.width, y: size.height * 0.82 - (index == 0 ? 6 : 0) + shift.height), press: 1)
            }
        case .undo, .redo:
            floor()
            let press = pulse(t, 0.4), isThere = gesture == .undo ? 1 - ease(t, 0.44, 0.52) : ease(t, 0.44, 0.52)
            block(-1, 0, height: 0.5)
            block(0, 0, height: 0.5)
            block(1, 0, scale: isThere * (gesture == .redo ? 1 - ease(t, 0.94, 1) : 1) + (gesture == .undo ? ease(t, 0.94, 1) : 0), height: 0.5)
            let count = gesture == .undo ? 2 : 3
            for index in 0..<count {
                finger(CGPoint(x: size.width / 2 + (CGFloat(index) - CGFloat(count - 1) / 2) * 27, y: size.height * 0.82 - (index == 1 && count == 3 ? 6 : 0)), press: press, opacity: fade(t, in: 0.14, out: 0.66))
            }
        case .pencilHover:
            floor()
            let x = sin(t * 2 * .pi) * 1.2, cell = x.rounded()
            block(cell, 0, height: 0.02, opacity: 0.55)
            var tip = point(x, 0, 0)
            tip.y -= size.height * 0.13
            pencil(tip)
        }
    }

    // MARK: Timing

    /// From 0 to 1 between two moments.
    private func ease(_ t: Double, _ start: Double, _ end: Double) -> Double {
        let x = min(max((t - start) / (end - start), 0), 1)
        return x * x * (3 - 2 * x)
    }

    private func fade(_ t: Double, in start: Double, out end: Double) -> Double { ease(t, start - 0.1, start) * (1 - ease(t, end, end + 0.1)) }

    /// A short touch around a moment.
    private func pulse(_ t: Double, _ moment: Double) -> Double { ease(t, moment - 0.06, moment) * (1 - ease(t, moment + 0.04, moment + 0.12)) }

    /// Grows a little too far, comes back, and leaves at the end.
    private func pop(_ t: Double, from start: Double, to end: Double) -> Double {
        let grown = ease(t, start, start + 0.08), settle = sin(min(max((t - start) / 0.2, 0), 1) * .pi) * 0.14
        return (grown + settle) * (1 - ease(t, end, end + 0.06))
    }

    // MARK: Blocks

    /// A place on the floor, counted in blocks from the middle.
    private func point(_ x: Double, _ z: Double, _ y: Double) -> CGPoint {
        CGPoint(x: middle.x + (x - z) * 0.866 * unit, y: middle.y + (x + z) * 0.5 * unit - y * unit + unit * 0.25)
    }

    private mutating func fill(_ points: [CGPoint], _ color: Color, _ opacity: Double = 1) {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        context.fill(path, with: .color(color.opacity(opacity)))
        // Neighbors share an edge, and a thin line of the same color closes the gap between them.
        if opacity == 1 { context.stroke(path, with: .color(color), lineWidth: 0.5) }
    }

    private mutating func floor() {
        for x in -1...1 {
            for z in -1...1 {
                let a = Double(x), b = Double(z)
                fill([point(a - 0.47, b - 0.47, 0), point(a + 0.47, b - 0.47, 0), point(a + 0.47, b + 0.47, 0), point(a - 0.47, b + 0.47, 0)], .white, 0.35)
            }
        }
    }

    private mutating func block(_ x: Double, _ z: Double, scale: Double = 1, height: Double = 1, opacity: Double = 1) {
        guard scale > 0.02 else { return }
        let r = 0.5 * scale, h = height * scale
        fill([point(x - r, z + r, 0), point(x + r, z + r, 0), point(x + r, z + r, h), point(x - r, z + r, h)], TileColor.left, opacity)
        fill([point(x + r, z + r, 0), point(x + r, z - r, 0), point(x + r, z - r, h), point(x + r, z + r, h)], TileColor.right, opacity)
        fill([point(x - r, z - r, h), point(x + r, z - r, h), point(x + r, z + r, h), point(x - r, z + r, h)], TileColor.top, opacity)
    }

    /// A single block that turns around its middle.
    private mutating func cube(at center: CGPoint, side: CGFloat, yaw: Double) {
        func corner(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
            let turned = x * cos(yaw) + z * sin(yaw), depth = -x * sin(yaw) + z * cos(yaw)
            return CGPoint(x: center.x + turned * side, y: center.y + (depth * 0.5 - y * 0.866) * side)
        }
        let sides: [(Double, Double)] = [(0, 1), (1, 0), (0, -1), (-1, 0)]
        for (x, z) in sides {
            let facing = -x * sin(yaw) + z * cos(yaw), toRight = x * cos(yaw) + z * sin(yaw)
            guard facing > 0.001 else { continue }
            let along = (z, -x)
            func p(_ s: Double, _ y: Double) -> CGPoint { corner(x / 2 + along.0 * s, y, z / 2 + along.1 * s) }
            fill([p(-0.5, -0.5), p(0.5, -0.5), p(0.5, 0.5), p(-0.5, 0.5)], TileColor.left.mix(with: TileColor.right, by: (toRight + 1) / 2))
        }
        fill([corner(-0.5, 0.5, -0.5), corner(0.5, 0.5, -0.5), corner(0.5, 0.5, 0.5), corner(-0.5, 0.5, 0.5)], TileColor.top)
    }

    // MARK: Hands

    private mutating func finger(_ place: CGPoint, press: Double, hold: Double = 0, opacity: Double = 1) {
        guard opacity > 0 else { return }
        let radius = 13 - 2.5 * press
        let circle = Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2))
        context.fill(circle, with: .color(.white.opacity((0.55 + 0.35 * press) * opacity)))
        context.stroke(circle, with: .color(.black.opacity(0.35 * opacity)), lineWidth: 1)
        guard hold > 0 else { return }
        // Fills up while the finger rests.
        var ring = Path()
        ring.addArc(center: place, radius: radius + 5, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * hold), clockwise: false)
        context.stroke(ring, with: .color(.white.opacity(opacity)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    private mutating func pencil(_ tip: CGPoint, opacity: Double = 1) {
        guard opacity > 0 else { return }
        var copy = context
        copy.translateBy(x: tip.x, y: tip.y)
        copy.rotate(by: .degrees(32))
        copy.opacity = opacity
        var point = Path()
        point.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 5, y: -14), CGPoint(x: -5, y: -14)])
        point.closeSubpath()
        copy.fill(point, with: .color(Color(white: 0.78)))
        let shaft = Path(roundedRect: CGRect(x: -5, y: -70, width: 10, height: 57), cornerRadius: 4)
        copy.fill(shaft, with: .color(.white))
        copy.stroke(shaft, with: .color(.black.opacity(0.18)), lineWidth: 1)
    }

    private mutating func menu(at place: CGPoint, scale: Double) {
        guard scale > 0.02 else { return }
        var copy = context
        copy.translateBy(x: place.x, y: place.y)
        copy.scaleBy(x: scale, y: scale)
        copy.opacity = min(scale * 1.5, 1)
        let box = CGRect(x: -38, y: -28, width: 76, height: 24)
        copy.fill(Path(roundedRect: box, cornerRadius: 12), with: .color(.white.opacity(0.95)))
        for index in 0..<3 {
            copy.fill(Path(roundedRect: CGRect(x: box.minX + 10 + CGFloat(index) * 20, y: box.midY - 2.5, width: 15, height: 5), cornerRadius: 2.5), with: .color(.black.opacity(0.3)))
        }
    }
}

/// Warm sides that stand out from the sky.
private enum TileColor {
    static let top = Color(red: 0.98, green: 0.82, blue: 0.40)
    static let left = Color(red: 0.90, green: 0.47, blue: 0.35)
    static let right = Color(red: 0.62, green: 0.23, blue: 0.33)
}

#Preview { GesturesView() }
