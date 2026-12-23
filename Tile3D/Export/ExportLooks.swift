import Foundation
import simd

nonisolated extension ExportScene {
    /// What a face shows of a picture. Most models show the same few tiles again and again, so whatever takes time is done once for each look.
    struct Look: Hashable, Sendable {
        /// The position of the picture in `images`.
        var image: Int
        /// The corners in pixels, like those of a face.
        var uv: SIMD8<Float>
        var isQuad: Bool

        /// Too little to be seen, but enough for an engine to be sure which pixel is meant.
        private static let inset: Float = 1 / 64

        /// Finds a new place for every corner. Those on the edge of the area go a tiny bit inward.
        mutating func move(_ place: (SIMD2<Float>) -> SIMD2<Float>) {
            let count = isQuad ? 4 : 3, corners = (0..<count).map { place(SIMD2(uv[$0 * 2], uv[$0 * 2 + 1])) }
            let low = corners.dropFirst().reduce(corners[0], simd_min), high = corners.dropFirst().reduce(corners[0], simd_max)
            for (corner, point) in corners.enumerated() {
                for axis in 0..<2 {
                    let edge = point[axis].rounded(.toNearestOrAwayFromZero)
                    var place = point[axis]
                    if abs(place - edge) < Self.inset {
                        // Something without any width shows a single pixel.
                        if high[axis] - low[axis] < 0.05 { place = edge + 0.5 }
                        else if place - low[axis] < Self.inset { place = edge + Self.inset }
                        else if high[axis] - place < Self.inset { place = edge - Self.inset }
                    }
                    uv[corner * 2 + axis] = place
                }
            }
        }
    }

    /// An edge between two pieces of a tile, together with what the texture shows at both ends.
    private struct Seam: Hashable {
        var points: SIMD2<Int32>
        var texture: SIMD4<Int32>

        init(_ face: Face, _ corner: Int) {
            let next = (corner + 1) % face.count, isTurned = face.corners[corner] > face.corners[next], (a, b) = isTurned ? (next, corner) : (corner, next)
            points = SIMD2(face.corners[a], face.corners[b])
            texture = SIMD4<Int32>((SIMD4(lowHalf: face.uv(at: a), highHalf: face.uv(at: b)) * 64).rounded(.toNearestOrAwayFromZero))
        }
    }

    /// Keeps pieces of a tile together that continue each other on the model. Somebody has cut the tile there, and in pieces it would be hard
    /// to recognize.
    func joinPieces(_ areas: inout JoinedAreas, looks shown: [Int], tileSize: Int) {
        let (sources, numbers) = areas.result, tile = Float(max(tileSize, 1))
        // Only a few tiles are shown in pieces.
        var latest: [PixelPoint: Int] = [:], isPiece = [Bool](repeating: false, count: sources.count)
        for (index, source) in sources.enumerated() where source.width < tileSize || source.height < tileSize {
            for x in Set([source.x / tileSize, (source.maxX - 1) / tileSize]) {
                for y in Set([source.y / tileSize, (source.maxY - 1) / tileSize]) {
                    if let other = latest.updateValue(index, forKey: PixelPoint(x: x, y: y)) { (isPiece[other], isPiece[index]) = (true, true) }
                }
            }
        }
        guard isPiece.contains(true) else { return }
        var pieces: [Int: Int] = [:]
        for (position, look) in shown.enumerated() where isPiece[numbers[position]] { pieces[look] = position }
        for part in parts {
            var seams: [Seam: Int] = [:]
            for (face, look) in zip(part.mesh?.faces ?? [], part.looks) {
                guard let piece = pieces[look] else { continue }
                for corner in 0..<face.count {
                    let a = face.uv(at: corner), b = face.uv(at: (corner + 1) % face.count)
                    // Between two tiles, a border is just what is needed.
                    let isBetween = (0..<2).contains { axis in abs(a[axis] - b[axis]) < 0.02 && abs(a[axis] - (a[axis] / tile).rounded(.toNearestOrAwayFromZero) * tile) < 0.02 }
                    if !isBetween, let other = seams.updateValue(piece, forKey: Seam(face, corner)) { areas.join(other, piece) }
                }
            }
        }
        areas.settle()
    }
}

nonisolated extension Mesh {
    /// Without tiles that have lost their sheet. The canvas does not show them either.
    func showing(_ sheets: Set<UUID>) -> Mesh {
        var last: UUID?
        let isComplete = faces.allSatisfy { face in
            // Neighbors usually share a sheet.
            if face.sheet == last { return true }
            last = face.sheet
            return sheets.contains(face.sheet)
        }
        guard isComplete else { return extracting(faces.indices.filter { sheets.contains(faces[$0].sheet) }) }
        var result = self
        result.removeUnusedVertices()
        return result
    }

    /// The direction of every face. Those without a surface look up.
    var normals: [SIMD3<Float>] {
        faces.map { face in
            let corners = face.corners, a = vertices[Int(corners.x)].position, b = vertices[Int(corners.y)].position, c = vertices[Int(corners.z)].position
            let normal = (corners.w < 0 ? cross(b - a, c - a) : cross(c - a, vertices[Int(corners.w)].position - b)).normalizedOrZero
            return normal == .zero ? .up : normal
        }
    }
}

nonisolated extension PixelImage {
    /// Whether all pixels in an area have the same color.
    func isPlain(in area: PixelRect) -> Bool {
        guard area.intersection(bounds) == area else { return false }
        let color = self[area.x, area.y]
        return (area.y..<area.maxY).allSatisfy { y in pixels[y * width + area.x..<y * width + area.maxX].allSatisfy { $0 == color } }
    }
}
