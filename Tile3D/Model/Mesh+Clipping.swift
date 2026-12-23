import Foundation
import simd

nonisolated extension Mesh {
    /// Lets tiles show more or less of their picture after their corners have moved, instead of stretching it. The picture stays where it was
    /// and as large as it was, like the view through a window that is made larger or smaller.
    ///
    /// Nothing beyond the tiles of the sheet that it showed before ever appears, because that would be a part of another picture. From there on
    /// it stretches.
    mutating func clipTextures(of changed: [Int], since old: Mesh, tileSizes: [UUID: Float]) {
        let moved = self
        edit { _, faces in
            for index in changed {
                guard let tile = tileSizes[faces[index].sheet], let corners = moved.clippedTexture(of: index, since: old, tile: tile) else { continue }
                for (corner, uv) in corners.enumerated() { faces[index].setUV(uv, at: corner) }
            }
        }
    }

    /// Nil when nothing about the picture has to change.
    private func clippedTexture(of index: Int, since old: Mesh, tile: Float) -> [SIMD2<Float>]? {
        let before = old.positions(of: index), after = positions(of: index), count = before.count
        let isFixed = before.indices.map { before[$0] == after[$0] }, normal = old.normal(of: index), next = self.normal(of: index)
        guard isFixed.contains(false), normal != .zero, next != .zero, dot(normal, next) > -0.999 else { return nil }
        // A tile that was only moved or turned takes its picture along, even around one of its own corners.
        let hasSameShape = (1..<count).allSatisfy { a in
            (0..<a).allSatisfy { b in abs(simd_distance(before[a], before[b]) - simd_distance(after[a], after[b])) < 1e-4 }
        }
        guard !hasSameShape else { return nil }

        // Folds the new tile onto the plane of the old one. What has not moved stays where it is.
        func middle(_ points: [SIMD3<Float>]) -> SIMD3<Float> { points.reduce(.zero, +) / Float(points.count) }
        let fixed = before.indices.filter { isFixed[$0] }, unfold = simd_quatf(from: next, to: normal)
        let from = fixed.isEmpty ? middle(after) : middle(fixed.map { before[$0] }), to = fixed.isEmpty ? middle(before) : from
        let right = Self.surfaceAxes(normal: normal).right, up = cross(normal, right)
        func flat(_ way: SIMD3<Float>) -> SIMD2<Float> { SIMD2(dot(way, right), dot(way, up)) }
        let old2D = before.map { flat($0 - to) }
        var new2D = after.map { flat(unfold.act($0 - from)) }
        if fixed.isEmpty {
            // The same for one that also became larger or smaller.
            let angle = atan2(zip(new2D, old2D).reduce(0) { $0 + $1.0.x * $1.1.y - $1.0.y * $1.1.x }, zip(new2D, old2D).reduce(0) { $0 + dot($1.0, $1.1) })
            let turn = simd_float2x2(SIMD2(cos(angle), sin(angle)), SIMD2(-sin(angle), cos(angle)))
            new2D = new2D.map { turn * $0 }
        }

        // How the picture changes along the surface, as well as a straight mapping can say it.
        let uv = (0..<count).map { old.faces[index].uv(at: $0) }, center = uv.reduce(.zero, +) / Float(count), origin = old2D.reduce(.zero, +) / Float(count)
        var spread = simd_float2x2(), mapping = simd_float2x2()
        for corner in 0..<count {
            let place = old2D[corner] - origin, picture = uv[corner] - center
            spread += simd_float2x2(place * place.x, place * place.y)
            mapping += simd_float2x2(picture * place.x, picture * place.y)
        }
        let size = spread[0][0] + spread[1][1]
        guard size > 0, abs(spread.determinant) > size * size * 1e-6 else { return nil }
        let texture = mapping * spread.inverse

        let low = uv.dropFirst().reduce(uv[0], simd_min), high = uv.dropFirst().reduce(uv[0], simd_max)
        let least = ((low / tile + 1e-3).rounded(.down)) * tile, most = simd_max(((high / tile - 1e-3).rounded(.up)) * tile, least + tile)
        return (0..<count).map { corner in
            let way = new2D[corner] - old2D[corner]
            guard !isFixed[corner], simd_length(way) > 1e-5 else { return uv[corner] }
            return simd_clamp(uv[corner] + texture * way, simd_min(least, low), simd_max(most, high))
        }
    }
}
