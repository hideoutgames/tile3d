import simd
import UIKit

nonisolated struct LineInstance {
    var start: SIMD3<Float>
    var end: SIMD3<Float>
    var color: SIMD4<Float>
    var width: Float
    /// 1 when another line ends at the start of this one.
    var continues: Int32 = 0
}

nonisolated struct PointInstance {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
    var border: SIMD4<Float> = .zero
    var size: Float
    var borderWidth: Float = 0
}

nonisolated struct SolidVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
}

/// One digit of a small number, which keeps its size however close the camera is.
nonisolated struct DigitInstance {
    /// Where the number belongs, and how far that reaches to the right and down. It stands along these two ways.
    var corner: SIMD3<Float>
    var right: SIMD3<Float>
    var down: SIMD3<Float>
    var color: SIMD4<Float>
    /// The upper left corner of its picture, in points from where the number begins.
    var place: SIMD2<Float>
    /// How large the whole number is, and how large the place has to be at least before it shows, both in points.
    var size: SIMD2<Float>
    var least: SIMD2<Float>
    /// See `CanvasDigits`.
    var picture: Int32
}

/// Helper graphics drawn with the model: selections, handles and previews.
nonisolated struct SceneOverlay {
    /// Hidden behind the model.
    var lines: [LineInstance] = []
    var points: [PointInstance] = []
    var solids: [SolidVertex] = []
    var digits: [DigitInstance] = []
    /// Always on top.
    var topLines: [LineInstance] = []
    var topPoints: [PointInstance] = []
    var topSolids: [SolidVertex] = []
    /// Textured faces shown before they are placed.
    var preview: Mesh?
    var previewOpacity: Float = 0.7
    /// Large ones that rarely change. They stay apart, so that nobody has to copy thousands of lines for every image.
    var still: [SceneOverlay] = []
    /// Whether it is only another part of the one before it. Lines go through both as if they were one.
    var isPart = false
    var showsGrid = false
    /// Bone whose weights are shown as colors.
    var weightBone: Int?

    /// A line that starts where the last one ended joins it, so that see through paths have no dots at their corners.
    mutating func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ color: SIMD4<Float>, width: Float = 2, onTop: Bool = false) {
        let last = onTop ? topLines.last : lines.last
        add(LineInstance(start: a, end: b, color: color, width: width, continues: last?.end == a && last?.color == color ? 1 : 0), onTop: onTop)
    }

    /// A way through all points, which is closed when it ends where it began.
    mutating func path(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, width: Float = 2, onTop: Bool = false) {
        if points.count > 3, points.first == points.last { return outline(Array(points.dropLast()), color, width: width, onTop: onTop) }
        for (start, end) in zip(points, points.dropFirst()) { line(start, end, color, width: width, onTop: onTop) }
    }

    mutating func outline(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, width: Float = 2, onTop: Bool = false) {
        for index in points.indices {
            add(LineInstance(start: points[index], end: points[(index + 1) % points.count], color: color, width: width, continues: 1), onTop: onTop)
        }
    }

    private mutating func add(_ line: LineInstance, onTop: Bool) {
        if onTop { topLines.append(line) } else { lines.append(line) }
    }

    mutating func fill(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, onTop: Bool = false) {
        guard points.count >= 3 else { return }
        for index in 1..<points.count - 1 {
            let triangle = [points[0], points[index], points[index + 1]].map { SolidVertex(position: $0, color: color) }
            if onTop { topSolids += triangle } else { solids += triangle }
        }
    }

    /// Puts a small number into the corner of something flat, which reaches from there to the right and down. It only shows where that has room for it
    /// on the screen, and as many points as `least`.
    mutating func number(_ line: CanvasDigits.Line, in corner: SIMD3<Float>, right: SIMD3<Float>, down: SIMD3<Float>, least: SIMD2<Float> = .zero, _ color: SIMD4<Float>) {
        for digit in line.digits {
            digits.append(DigitInstance(corner: corner, right: right, down: down, color: color, place: digit.place, size: line.size, least: least, picture: digit.picture))
        }
    }

    mutating func point(_ position: SIMD3<Float>, _ color: SIMD4<Float>, size: Float, border: SIMD4<Float> = .zero, borderWidth: Float = 0, onTop: Bool = false) {
        let point = PointInstance(position: position, color: color, border: border, size: size, borderWidth: borderWidth)
        if onTop { topPoints.append(point) } else { points.append(point) }
    }
}

nonisolated extension SIMD4 where Scalar == Float {
    static let white = SIMD4<Float>(1, 1, 1, 1)

    func opacity(_ value: Float) -> SIMD4<Float> { SIMD4(x, y, z, w * value) }
}

extension UIColor {
    func components(_ traits: UITraitCollection) -> SIMD4<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4(Float(r), Float(g), Float(b), Float(a))
    }
}

/// The colors that canvas graphics share with the rest of the interface.
nonisolated struct CanvasColors: Sendable {
    var accent: SIMD4<Float>
    /// Marks selected parts. Differs from the accent so that it stands out on any tile.
    var selection: SIMD4<Float>
    /// The canvas at the height of the horizon, above it and below it.
    var background: SIMD4<Float>
    var sky: SIMD4<Float>
    var ground: SIMD4<Float>
    /// What shadows on the ground are made of. The alpha sets how deep they are.
    var shadow: SIMD4<Float>
    /// Stands for places that stay empty in a picture, in turn.
    var empty: (SIMD4<Float>, SIMD4<Float>)
    var grid: SIMD4<Float>
    var label: SIMD4<Float>
    var red: SIMD4<Float>
    var green: SIMD4<Float>
    var blue: SIMD4<Float>

    @MainActor init(_ traits: UITraitCollection) {
        accent = UIColor.tintColor.components(traits)
        selection = UIColor.systemOrange.components(traits)
        let isDark = traits.userInterfaceStyle == .dark
        background = isDark ? SIMD4(0.17, 0.175, 0.19, 1) : SIMD4(0.95, 0.95, 0.955, 1)
        sky = isDark ? SIMD4(0.085, 0.09, 0.105, 1) : SIMD4(0.85, 0.865, 0.89, 1)
        ground = isDark ? SIMD4(0.095, 0.1, 0.11, 1) : SIMD4(0.845, 0.85, 0.865, 1)
        shadow = isDark ? SIMD4(0, 0, 0.01, 1.5) : SIMD4(0.05, 0.07, 0.16, 1)
        empty = isDark ? (SIMD4(0.34, 0.34, 0.35, 1), SIMD4(0.29, 0.29, 0.3, 1)) : (SIMD4(0.96, 0.96, 0.965, 1), SIMD4(0.9, 0.9, 0.915, 1))
        grid = UIColor.label.components(traits).opacity(isDark ? 0.24 : 0.30)
        label = UIColor.label.components(traits)
        red = UIColor.systemRed.components(traits)
        green = UIColor.systemGreen.components(traits)
        blue = UIColor.systemBlue.components(traits)
    }

    /// The color of a world axis: 0 for x, 1 for y, 2 for z.
    func axis(_ index: Int) -> SIMD4<Float> { [red, green, blue][index] }
}
