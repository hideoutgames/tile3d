import simd

/// Edges that can be part of the outline of a mesh, with the tiles beside them.
///
/// Which of them are depends on the point of view: those between a tile that faces the viewer and one that does not.
nonisolated struct Contour: Sendable {
    private struct Side {
        var start: SIMD3<Float>
        var end: SIMD3<Float>
        var normals: (SIMD3<Float>, SIMD3<Float>)
        /// Nothing continues here, so this always is an outline.
        var isRim: Bool
    }

    private var sides: [Side] = []

    init(_ mesh: Mesh) {
        let normals = mesh.faces.indices.map { mesh.normal(of: $0) }
        for (edge, faces) in EdgeTable(mesh).pairs {
            let first = normals[faces.0], second = faces.1.map { normals[$0] }
            // Between tiles of a flat surface there never is one.
            if let second, dot(first, second) > 0.9999 { continue }
            sides.append(Side(start: mesh.position(edge.a), end: mesh.position(edge.b), normals: (first, second ?? first), isRim: second == nil))
        }
    }

    /// The outline of the mesh after it was moved by a matrix.
    func lines(_ camera: OrbitCamera, moved matrix: simd_float4x4) -> [(SIMD3<Float>, SIMD3<Float>)] {
        // Looks from where the viewer would be if the mesh had stayed. That is right for any matrix.
        let back = matrix.inverse, viewer = back.transform(point: camera.position), direction = back.transform(direction: camera.back)
        let isMoved = matrix != .identity
        return sides.compactMap { side in
            if !side.isRim {
                let way = camera.isOrthographic ? direction : viewer - side.start
                guard (dot(side.normals.0, way) > 0) != (dot(side.normals.1, way) > 0) else { return nil }
            }
            return isMoved ? (matrix.transform(point: side.start), matrix.transform(point: side.end)) : (side.start, side.end)
        }
    }
}
