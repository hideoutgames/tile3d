import simd
import UIKit

nonisolated struct LineInstance {
    var start: SIMD3<Float>
    var end: SIMD3<Float>
    var color: SIMD4<Float>
    var width: Float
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

/// Helper graphics drawn with the model: selections, handles and previews.
nonisolated struct SceneOverlay {
    /// Hidden behind the model.
    var lines: [LineInstance] = []
    var points: [PointInstance] = []
    var solids: [SolidVertex] = []
    /// Always on top.
    var topLines: [LineInstance] = []
    var topPoints: [PointInstance] = []
    var topSolids: [SolidVertex] = []
    /// Textured faces shown before they are placed.
    var preview: Mesh?
    var previewOpacity: Float = 0.7
    var showsGrid = false
    /// Bone whose weights are shown as colors.
    var weightBone: Int?

    mutating func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ color: SIMD4<Float>, width: Float = 2, onTop: Bool = false) {
        let line = LineInstance(start: a, end: b, color: color, width: width)
        if onTop { topLines.append(line) } else { lines.append(line) }
    }

    mutating func outline(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, width: Float = 2, onTop: Bool = false) {
        for index in points.indices { line(points[index], points[(index + 1) % points.count], color, width: width, onTop: onTop) }
    }

    mutating func fill(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, onTop: Bool = false) {
        guard points.count >= 3 else { return }
        for index in 1..<points.count - 1 {
            let triangle = [points[0], points[index], points[index + 1]].map { SolidVertex(position: $0, color: color) }
            if onTop { topSolids += triangle } else { solids += triangle }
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
    var background: SIMD4<Float>
    var grid: SIMD4<Float>
    var label: SIMD4<Float>
    var red: SIMD4<Float>
    var green: SIMD4<Float>
    var blue: SIMD4<Float>

    @MainActor init(_ traits: UITraitCollection) {
        accent = UIColor.tintColor.components(traits)
        selection = UIColor.systemOrange.components(traits)
        background = UIColor(dynamicProvider: {
            $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        }).components(traits)
        grid = UIColor.label.components(traits).opacity(traits.userInterfaceStyle == .dark ? 0.26 : 0.30)
        label = UIColor.label.components(traits)
        red = UIColor.systemRed.components(traits)
        green = UIColor.systemGreen.components(traits)
        blue = UIColor.systemBlue.components(traits)
    }

    /// The color of a world axis: 0 for x, 1 for y, 2 for z.
    func axis(_ index: Int) -> SIMD4<Float> { [red, green, blue][index] }
}
