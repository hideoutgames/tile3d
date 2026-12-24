import simd

nonisolated extension AutoWeights {
    /// The middle of the block behind every tile. The sides of one block share it.
    static func blocks(of mesh: Mesh) -> [SIMD3<Float>] {
        var result = [SIMD3<Float>](repeating: .zero, count: mesh.faces.count)
        for faces in mesh.pieces {
            let grid = FaceGrid(mesh: mesh, faces: faces)
            var sides: [Edge: Int] = [:]
            for edge in faces.flatMap({ mesh.faces[$0].edges }) { sides[edge, default: 0] += 1 }
            // Without holes, there is always something behind a tile.
            let isClosed = sides.values.allSatisfy { $0 % 2 == 0 }
            for face in faces {
                let points = mesh.positions(of: face), center = points.reduce(.zero, +) / Float(points.count)
                let inward = -mesh.normal(of: face), depth = min(simd_distance(points[0], points[1]), simd_distance(points[1], points[2]))
                let start = center + inward * 0.004
                let far = mesh.crossings(Ray(origin: start, direction: inward), faces: grid.faces(from: start, to: start + inward * depth)).first { $0.distance > 0.002 }?.distance
                // For thin things this is the tile itself.
                result[face] = far.map { center + inward * min($0, depth) / 2 } ?? (isClosed ? center + inward * depth / 2 : center)
            }
        }
        return result
    }
}

/// Finds the faces near a line quickly.
private nonisolated struct FaceGrid {
    private var cells: [SIMD3<Int32>: [Int]] = [:]
    private let size: Float
    private let all: [Int]

    init(mesh: Mesh, faces: [Int]) {
        all = faces
        // Small meshes are faster without a grid.
        guard faces.count > 60 else {
            size = 0
            return
        }
        let length = faces.reduce(Float.zero) { $0 + simd_distance(mesh.position(mesh.faces[$1][0]), mesh.position(mesh.faces[$1][2])) }
        size = max(length / Float(faces.count) * 1.5, 1e-3)
        for face in faces {
            let points = mesh.positions(of: face)
            let low = points.dropFirst().reduce(points[0], simd_min), high = points.dropFirst().reduce(points[0], simd_max)
            forEachCell(low, high) { cells[$0, default: []].append(face) }
        }
    }

    private func forEachCell(_ low: SIMD3<Float>, _ high: SIMD3<Float>, _ body: (SIMD3<Int32>) -> Void) {
        let a = SIMD3<Int32>(((low - 1e-3) / size).rounded(.down)), b = SIMD3<Int32>(((high + 1e-3) / size).rounded(.down))
        for x in a.x...b.x { for y in a.y...b.y { for z in a.z...b.z { body(SIMD3(x, y, z)) } } }
    }

    func faces(from start: SIMD3<Float>, to end: SIMD3<Float>) -> [Int] {
        guard size > 0 else { return all }
        let steps = (simd_abs(end - start) / size).sum()
        // Looking at every cell would take longer than looking at every face.
        guard steps < 40 else { return all }
        var result: Set<Int> = []
        forEachCell(simd_min(start, end), simd_max(start, end)) { cell in cells[cell].map { result.formUnion($0) } }
        return Array(result)
    }
}
