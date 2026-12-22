import CoreGraphics
import Foundation
import simd

/// Knows which face is in front at every spot of the screen, at half the resolution.
nonisolated struct ScreenMap {
    private static let scale: CGFloat = 0.5
    private let camera: OrbitCamera
    private let size: CGSize
    private let width: Int
    private let height: Int
    private var owners: [Int32]
    /// Larger is closer.
    private var depths: [Float]

    /// `layers` hide each other. Only faces of `active` are told apart.
    init(_ layers: [ModelLayer], active: UUID?, camera: OrbitCamera, size: CGSize) {
        self.camera = camera
        self.size = size
        width = max(Int(size.width * Self.scale), 1)
        height = max(Int(size.height * Self.scale), 1)
        owners = [Int32](repeating: -1, count: width * height)
        depths = [Float](repeating: -.infinity, count: width * height)
        for layer in layers where layer.isVisible {
            let places = layer.mesh.vertices.map { place($0.position) }
            for (index, face) in layer.mesh.faces.enumerated() {
                for (a, b, c) in face.triangles {
                    guard let a = places[face[a]], let b = places[face[b]], let c = places[face[c]] else { continue }
                    fill(a, b, c, owner: layer.id == active ? Int32(index) : -1)
                }
            }
        }
    }

    /// Where a point is on the map, and how close. Nil behind the camera.
    private func place(_ point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let spot = camera.project(point, in: size) else { return nil }
        let depth = dot(camera.position - point, camera.back)
        // Both of these change evenly across a triangle on the screen.
        let closeness = camera.isOrthographic ? -depth : 1 / max(depth, 1e-4)
        return SIMD3(Float(spot.x * Self.scale), Float(spot.y * Self.scale), closeness)
    }

    private mutating func fill(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, owner: Int32) {
        let low = simd_min(a, simd_min(b, c)), high = simd_max(a, simd_max(b, c))
        guard high.x >= 0, high.y >= 0, low.x < Float(width), low.y < Float(height) else { return }
        let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        guard abs(area) > 1e-6 else { return }
        for y in max(Int(low.y), 0)...min(Int(high.y), height - 1) {
            for x in max(Int(low.x), 0)...min(Int(high.x), width - 1) {
                let px = Float(x) + 0.5, py = Float(y) + 0.5
                let u = ((b.x - px) * (c.y - py) - (b.y - py) * (c.x - px)) / area
                let v = ((c.x - px) * (a.y - py) - (c.y - py) * (a.x - px)) / area
                // A little too large rather than too small, or the back would show through between two triangles.
                guard u >= -1e-3, v >= -1e-3, u + v <= 1 + 1e-3 else { continue }
                let depth = u * a.z + v * b.z + (1 - u - v) * c.z
                if depth > depths[y * width + x] {
                    depths[y * width + x] = depth
                    owners[y * width + x] = owner
                }
            }
        }
    }

    /// Faces that lie in an area by at least half of what can be seen of them.
    func faces(in area: CGRect, of count: Int) -> Set<Int> {
        var seen = [Int32](repeating: 0, count: count), inside = seen
        let columns = Int(area.minX * Self.scale)...Int(area.maxX * Self.scale), rows = Int(area.minY * Self.scale)...Int(area.maxY * Self.scale)
        for y in 0..<height {
            for x in 0..<width {
                let owner = Int(owners[y * width + x])
                guard owner >= 0, owner < count else { continue }
                seen[owner] += 1
                if columns.contains(x), rows.contains(y) { inside[owner] += 1 }
            }
        }
        return Set((0..<count).filter { inside[$0] > 0 && inside[$0] * 2 >= seen[$0] })
    }

    /// Whether nothing is in front of a point. Looks at the spots around it, because points sit on the rim of faces.
    func isVisible(_ point: SIMD3<Float>) -> Bool {
        guard let place = place(point) else { return false }
        let slack = camera.isOrthographic ? camera.distance * 0.01 : place.z * 0.01
        for y in Int(place.y) - 1...Int(place.y) + 1 {
            for x in Int(place.x) - 1...Int(place.x) + 1 {
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                if depths[y * width + x] <= place.z + slack { return true }
            }
        }
        return false
    }
}
