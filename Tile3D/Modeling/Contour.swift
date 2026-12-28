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

    /// The outline as ways that go on for as long as they can. One that ends where it began is closed.
    ///
    /// See through lines have no dots where they meet when they are drawn as one way.
    func paths(_ camera: OrbitCamera, moved matrix: simd_float4x4) -> [[SIMD3<Float>]] {
        let lines = lines(camera, moved: matrix)
        guard lines.count < 4000 else { return lines.map { [$0.0, $0.1] } }
        var meeting: [SIMD3<Float>: [Int]] = [:], isDone = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() { for point in [line.0, line.1] { meeting[point, default: []].append(index) } }
        func follow(_ path: inout [SIMD3<Float>]) {
            while let last = path.last, let next = meeting[last]?.first(where: { !isDone[$0] }) {
                isDone[next] = true
                path.append(lines[next].0 == last ? lines[next].1 : lines[next].0)
            }
        }
        return lines.indices.compactMap { index in
            guard !isDone[index] else { return nil }
            isDone[index] = true
            var path = [lines[index].0, lines[index].1]
            follow(&path)
            if path.first != path.last {
                path.reverse()
                follow(&path)
            }
            return path
        }
    }

    /// The outline of the mesh after it was moved by a matrix.
    private func lines(_ camera: OrbitCamera, moved matrix: simd_float4x4) -> [(SIMD3<Float>, SIMD3<Float>)] {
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
