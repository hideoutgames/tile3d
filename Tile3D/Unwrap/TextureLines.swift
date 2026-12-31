import CoreGraphics
import Foundation
import simd

/// The outlines of all pieces on a texture, so that people can tell what belongs to what on the flat sheet.
struct TextureLines {
    /// Around whole pieces.
    var borders = CGPath(rect: .null, transform: nil)
    /// Between the faces of a piece.
    var folds = CGPath(rect: .null, transform: nil)

    init(_ outlines: [[SIMD2<Float>]]) {
        // Faces that go on into each other have a side at the same place.
        var sides: [SIMD4<Int32>: Int] = [:]
        for outline in outlines {
            for corner in outline.indices {
                let a = SIMD2<Int32>((outline[corner] * 8).rounded(.toNearestOrAwayFromZero)), b = SIMD2<Int32>((outline[(corner + 1) % outline.count] * 8).rounded(.toNearestOrAwayFromZero))
                sides[(a.x, a.y) < (b.x, b.y) ? SIMD4(lowHalf: a, highHalf: b) : SIMD4(lowHalf: b, highHalf: a), default: 0] += 1
            }
        }
        let borders = CGMutablePath(), folds = CGMutablePath()
        for (side, count) in sides {
            let path = count > 1 ? folds : borders
            path.move(to: CGPoint(x: CGFloat(side[0]) / 8, y: CGFloat(side[1]) / 8))
            path.addLine(to: CGPoint(x: CGFloat(side[2]) / 8, y: CGFloat(side[3]) / 8))
        }
        (self.borders, self.folds) = (borders, folds)
    }
}

/// Everything that is worked out for a texture once, for as long as its faces stay where they are.
@MainActor
final class TextureLooks {
    private struct Look {
        var key: [Revision]
        var outlines: [[SIMD2<Float>]]
        var lines: TextureLines?
        var shown: PixelMask??
        var pieces: [PixelMask] = []
    }

    private var looks: [UUID: Look] = [:]

    private func look(of sheet: Sheet, in project: Project) -> Look {
        let layers = project.allLayers, key = layers.map(\.mesh.revision)
        if let known = looks[sheet.id], known.key == key { return known }
        // Linked copies all have the same faces.
        var seen: Set<SIMD8<Float>> = [], outlines: [[SIMD2<Float>]] = []
        for layer in layers { for face in layer.mesh.faces where face.sheet == sheet.id && seen.insert(face.uv).inserted { outlines.append((0..<face.count).map { face.uv(at: $0) }) } }
        // When the same faces have only moved in space, everything else still holds.
        var look = looks[sheet.id].flatMap { $0.outlines == outlines ? $0 : nil } ?? Look(key: key, outlines: outlines)
        look.key = key
        looks = looks.filter { project.sheet($0.key) != nil }
        looks[sheet.id] = look
        return look
    }

    func lines(of sheet: Sheet, in project: Project) -> TextureLines {
        var look = look(of: sheet, in: project)
        if let lines = look.lines { return lines }
        let lines = TextureLines(look.outlines)
        look.lines = lines
        looks[sheet.id] = look
        return lines
    }

    /// All pixels that some face shows. Whatever is painted beside them would be lost.
    func shownPixels(of sheet: Sheet, in project: Project) -> PixelMask? {
        var look = look(of: sheet, in: project)
        if let shown = look.shown { return shown }
        var bits = [Bool](repeating: false, count: sheet.width * sheet.height)
        for outline in look.outlines {
            outline.map { SIMD2<Double>($0) }.eachRow { y, columns in
                guard y >= 0, y < sheet.height else { return }
                for x in max(columns.lowerBound, 0)..<max(min(columns.upperBound, sheet.width), max(columns.lowerBound, 0)) { bits[y * sheet.width + x] = true }
            }
        }
        let shown = PixelMask(sheet.bounds, bits: bits)
        look.shown = .some(shown)
        looks[sheet.id] = look
        return shown
    }

    /// The piece that a pixel belongs to. Two pieces never touch each other.
    func piece(at point: PixelPoint, of sheet: Sheet, in project: Project) -> PixelMask? {
        guard let shown = shownPixels(of: sheet, in: project), shown.contains(point.x, point.y) else { return nil }
        if let known = looks[sheet.id]?.pieces.first(where: { $0.contains(point.x, point.y) }) { return known }
        guard let piece = PixelMask(connectedTo: [point], inside: PixelRegion(area: sheet.bounds), of: sheet.bounds, where: shown.contains) else { return nil }
        looks[sheet.id]?.pieces.append(piece)
        return piece
    }
}

nonisolated extension Project {
    /// The face that shows a pixel of a texture, the first one when several do.
    func face(showing point: PixelPoint, of sheet: UUID) -> FaceID? {
        for layer in allLayers {
            for (index, face) in layer.mesh.faces.enumerated() where face.sheet == sheet && face.pixelArea.contains(point.x, point.y) && face.shows(point) { return FaceID(layer: layer.id, face: index) }
        }
        return nil
    }
}
