import simd

/// A tile that a ray meets.
nonisolated struct TileHit: Sendable {
    var face: Int
    var distance: Float
    /// How directly the ray meets the tile, from 0 for its very edge to 1. Below zero, it meets the back.
    var directness: Float

    /// How far apart two tiles in one plane may be, in space.
    private static let slack: Float = 0.001

    /// Whether this tile shows and not one that comes earlier, the way `TileLevels` lets the canvas decide. In one plane, whatever faces the viewer is
    /// on top, and then whatever comes later.
    func shows(over earlier: TileHit?) -> Bool {
        guard let earlier else { return true }
        // Along a ray that is nearly in the plane, the smallest difference in height is a long way.
        guard abs(distance - earlier.distance) < Self.slack / max(min(abs(directness), abs(earlier.directness)), 0.01) else { return distance < earlier.distance }
        return directness > 0 || earlier.directness <= 0
    }
}

nonisolated extension Ray {
    /// Where the ray meets a tile. The last corner is nil for a triangle.
    func hit(_ face: Int, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>?) -> TileHit? {
        func hit(_ b: SIMD3<Float>, _ c: SIMD3<Float>) -> TileHit? {
            distance(toTriangle: a, b, c).map { TileHit(face: face, distance: $0, directness: -dot(cross(b - a, c - a).normalizedOrZero, direction)) }
        }
        return hit(b, c) ?? d.flatMap { hit(c, $0) }
    }
}
