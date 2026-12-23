import Foundation
import simd
import Synchronization

nonisolated extension Sheet {
    /// The shape of the solid pixels in an area. Of something that moves, it is the shape of all its pictures together, and no piece shows
    /// anything beside it, or it would stand still.
    func silhouette(of area: PixelRect, only mask: PixelMask? = nil) -> Silhouette {
        Silhouette(parts: solidParts(of: area, only: mask), x: (area.x...area.maxX).map(Float.init), y: (area.y...area.maxY).map(Float.init))
    }

    /// For every pixel 0 when it is clear, 1 when it is solid, and a higher number when it belongs to a moving tile.
    ///
    /// A pixel is solid when at least half of it can be seen, as long as there are any like that, unless somebody says how much is enough.
    func solidParts(of area: PixelRect, only mask: PixelMask? = nil, least: UInt8? = nil) -> [UInt8] {
        let image = composite, moving = moving.prefix(250).enumerated().filter { !$0.element.area.intersection(area).isEmpty }
        var alphas = [UInt8](repeating: 0, count: area.width * area.height), parts = alphas
        for y in area.y..<area.maxY {
            for x in area.x..<area.maxX where mask?.contains(x, y) ?? true {
                let index = (y - area.y) * area.width + x - area.x, tile = moving.first { $0.element.area.contains(x, y) }
                alphas[index] = tile.map { tile in tile.element.frames.map { image[x + $0.x - tile.element.frames[0].x, y + $0.y - tile.element.frames[0].y].a }.max()! } ?? image[x, y].a
                parts[index] = UInt8((tile?.offset ?? -1) + 2)
            }
        }
        let least = least ?? (alphas.contains { $0 >= 128 } ? 128 : 1)
        return zip(alphas, parts).map { $0 >= least ? $1 : 0 }
    }
}

nonisolated extension Sheet {
    /// The tiles of a brush, cut out and with some thickness. One tile is one unit long, the front looks at the viewer, and the lower left corner
    /// of the back is where everything begins.
    func body(of brush: TileBrush, depth: Float) -> Mesh {
        let brush = brush.whole, shape = SilhouetteCache.shared.silhouette(of: brush.area, on: self)
        // Where three corners of the first tile are on the sheet tells how the whole picture lies in space.
        let corner = brush.pixel(cell: .zero, at: .zero, tileSize: tileSize), sides = simd_float2x2(
            brush.pixel(cell: .zero, at: SIMD2(1, 0), tileSize: tileSize) - corner, brush.pixel(cell: .zero, at: SIMD2(0, 1), tileSize: tileSize) - corner)
        let way = sides.inverse, start = way * -corner
        let plane = PicturePlane(origin: SIMD3(start, 0), right: SIMD3(way.columns.0, 0), down: SIMD3(way.columns.1, 0))
        var flat = shape.flat(of: id, on: plane)
        // Seen in a mirror, corners go around the other way.
        if plane.normal.z < 0 { flat.flip(Set(flat.faces.indices)) }
        return flat.thickened(Array(flat.faces.indices)) { $0 * depth }
    }
}

nonisolated extension Mesh {
    /// A body together with what mirrors show of it. Where it touches one of them, both halves become one.
    func joined(with reflections: [Reflection]) -> Mesh {
        var result = self, sides = [Array(vertices.indices)], hidden: Set<Int> = []
        for reflection in reflections {
            let other = reflected(reflection)
            // Whatever lies on a mirror is its own reflection.
            let numbers = vertices.indices.map { index -> Int in
                if let known = sides.first(where: { simd_distance(result.position($0[index]), other.position(index)) < Mirror.reach }) { return known[index] }
                result.edit { vertices, _ in vertices.append(other.vertices[index]) }
                return result.vertices.count - 1
            }
            let copies = other.faces.enumerated().map { index, face in
                var copy = face
                for corner in 0..<face.count { copy[corner] = numbers[face[corner]] }
                // Two walls that look at each other would be inside.
                if let twin = sides.firstIndex(where: { side in face.indices.allSatisfy { side[$0] == numbers[$0] } }) {
                    hidden.formUnion([twin * faces.count + index, sides.count * faces.count + index])
                }
                return copy
            }
            result.edit { _, faces in faces += copies }
            sides.append(numbers)
        }
        result.removeFaces(hidden)
        return result
    }
}

nonisolated extension TileBrush {
    /// The same tiles without anything random, because a picture in pieces has no outline.
    var whole: TileBrush {
        var brush = self
        (brush.mixesTiles, brush.turnsRandomly, brush.seed) = (false, false, 0)
        return brush
    }
}

/// Keeps the shapes of the last tiles that were chosen, because every step of a drag asks for them again.
private nonisolated final class SilhouetteCache: Sendable {
    static let shared = SilhouetteCache()

    private struct Key: Equatable {
        var sheet: UUID
        var layers: [Revision]
        var looks: [Float]
        var moving: [MovingTile]
        var area: PixelRect
    }

    private let known = Mutex<[(key: Key, shape: Silhouette)]>([])

    /// The area is measured in tiles.
    func silhouette(of area: PixelRect, on sheet: Sheet) -> Silhouette {
        let key = Key(
            sheet: sheet.id, layers: sheet.layers.map(\.image.revision), looks: sheet.layers.map { $0.isVisible ? $0.opacity : 0 }, moving: sheet.moving, area: area)
        if let shape = known.withLock({ known in known.first { $0.key == key }?.shape }) { return shape }
        let size = sheet.tileSize
        let shape = sheet.silhouette(of: PixelRect(x: area.x * size, y: area.y * size, width: area.width * size, height: area.height * size))
        known.withLock { known in
            if known.count == 12 { known.removeFirst() }
            known.append((key, shape))
        }
        return shape
    }
}
