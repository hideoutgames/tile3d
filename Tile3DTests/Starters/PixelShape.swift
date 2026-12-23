import simd
@testable import Tile3D

/// How the pixels of a tile lie on its surface.
struct PixelShape {
    /// The largest difference to a square of the right size, as a share of its side.
    private(set) var error: Float = 0

    var isSquare: Bool { error < 0.03 }

    init(_ mesh: Mesh, _ index: Int) {
        let face = mesh.faces[index], points = face.indices.map { mesh.position($0) * 16 }, uv = (0..<face.count).map { face.uv(at: $0) }
        let halves = (face.count == 4 ? [(1, 2), (2, 3)] : [(1, 2)]).map { first, second in
            let a = points[first] - points[0], b = points[second] - points[0], c = uv[first] - uv[0], d = uv[second] - uv[0]
            return (a: a, b: b, c: c, d: d, area: c.x * d.y - c.y * d.x)
        }
        // Two corners that almost meet leave a half that says nothing about the picture.
        let largest = halves.map { abs($0.area) }.max()!
        guard largest > 1e-3 else {
            error = .infinity
            return
        }
        for (a, b, c, d, area) in halves where abs(area) > largest * 0.05 {
            // Where one pixel to the right and one pixel down lead on the surface.
            let right: SIMD3<Float> = (a * d.y - b * c.y) / area
            let down: SIMD3<Float> = (b * c.x - a * d.x) / area
            error = max(error, abs(simd_length(right) - 1), max(abs(simd_length(down) - 1), abs(dot(right, down))))
        }
    }
}
