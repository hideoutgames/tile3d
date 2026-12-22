import CoreGraphics
import simd

/// A slim octahedron that is widest near its head, so that it shows which way a bone points.
nonisolated struct BoneShape: Sendable {
    struct Facet: Sendable {
        var points: [SIMD3<Float>]
        var normal: SIMD3<Float>
    }

    static let color = SIMD4<Float>(0.93, 0.94, 0.96, 0.95)
    static let outline = SIMD4<Float>(0, 0, 0, 0.45)

    var head: SIMD3<Float>
    var tail: SIMD3<Float>

    /// All sides, with normals that point outward.
    func facets(radius: Float) -> [Facet] {
        let along = (tail - head).normalizedOrZero
        guard along != .zero else { return [] }
        let reference: SIMD3<Float> = abs(along.y) > 0.9 ? .forward : .up
        let side = cross(along, reference).normalizedOrZero, front = cross(side, along)
        let middle = head + (tail - head) * 0.18
        let ring = [side + front, front - side, -side - front, side - front].map { middle + $0.normalizedOrZero * radius }
        let center = (head + tail) / 2
        return [head, tail].flatMap { tip in
            (0..<4).map { index in
                let points = [tip, ring[index], ring[(index + 1) % 4]]
                let normal = cross(points[1] - points[0], points[2] - points[0]).normalizedOrZero
                return Facet(points: points, normal: dot(normal, points[1] + points[2] - center * 2) < 0 ? -normal : normal)
            }
        }
    }

    /// Draws the sides that face the viewer, on top of the model.
    func draw(into overlay: inout SceneOverlay, camera: OrbitCamera, size: CGSize, color: SIMD4<Float>, outline: SIMD4<Float>) {
        let middle = (head + tail) / 2
        let unit = camera.unitsPerPoint(at: middle, in: size)
        let radius = min(max(simd_distance(head, tail) * 0.09, 3.5 * unit), 11 * unit)
        let light = (camera.right * 0.5 + camera.up + camera.back * 0.8).normalizedOrZero
        for facet in facets(radius: radius) where dot(facet.normal, camera.directionToViewer(from: facet.points[1])) > 0 {
            let shade = 0.8 + 0.2 * dot(facet.normal, light)
            overlay.fill(facet.points, SIMD4(color.xyz * shade, color.w), onTop: true)
            overlay.outline(facet.points, outline, width: 1, onTop: true)
        }
    }
}
