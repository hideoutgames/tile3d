import simd

/// More points, edges and tiles where there were fewer. Nothing looks any different afterwards.
nonisolated extension Mesh {
    struct Division {
        var mesh: Mesh
        /// The new point in the middle of each edge.
        var middles: [Edge: Int] = [:]
        /// The tile that each tile was a part of before.
        var origins: [Int]
    }

    /// Puts a point into the middle of some edges and divides the tiles there. A tile with a new point on every side becomes four, and one with
    /// points on two sides across from each other becomes two. Nil when there is nothing to divide.
    func divided(at edges: Set<Edge>, mirror: Mirror? = nil) -> Division? {
        var points = vertices, middles: [Edge: Int] = [:], result: [Face] = [], origins: [Int] = []
        for edge in edges.sorted(by: { ($0.a, $0.b) < ($1.a, $1.b) }) where edge.b < vertices.count {
            middles[edge] = points.count
            points.append(.mix(vertices[edge.a], vertices[edge.b], 0.5))
        }
        for (index, face) in faces.enumerated() {
            let count = face.count, new = (0..<count).map { middles[Edge(face[$0], face[($0 + 1) % count])] }
            func add(_ corners: [FaceCorner]) {
                var piece = Face(corners, from: face)
                piece.innerSides = 0
                result.append(piece)
                origins.append(index)
            }
            /// The new corner on a side.
            func middle(_ side: Int) -> FaceCorner {
                var corner = FaceCorner.mix(face.corner(side), face.corner((side + 1) % count), 0.5)
                corner.vertex = new[side]!
                return corner
            }
            switch new.count(where: { $0 != nil }) {
            case 0:
                result.append(face)
                origins.append(index)
            case 4:
                // Tiles are drawn as two halves that meet between the first and the third corner. With the new point on that line, even a bent one
                // keeps its shape.
                var center = FaceCorner.mix(face.corner(0), face.corner(2), 0.5)
                center.vertex = points.count
                points.append(.mix(vertices[face[0]], vertices[face[2]], 0.5))
                for corner in 0..<4 { add([face.corner(corner), middle(corner), center, middle((corner + 3) % 4)]) }
            case 3 where count == 3:
                for corner in 0..<3 { add([face.corner(corner), middle(corner), middle((corner + 2) % 3)]) }
                add([middle(0), middle(1), middle(2)])
            case 2 where count == 4 && (new[0] == nil) == (new[2] == nil):
                let side = new[0] == nil ? 1 : 0
                add([face.corner(side), middle(side), middle(side + 2), face.corner((side + 3) % 4)])
                add([middle(side), face.corner(side + 1), face.corner((side + 2) % 4), middle(side + 2)])
            default:
                let outline = (0..<count).flatMap { new[$0] == nil ? [face.corner($0)] : [face.corner($0), middle($0)] }
                for piece in Self.pieces(of: outline, from: face, mirror: mirror, position: { points[$0].position }) {
                    add(piece.indices.indices.map(piece.corner))
                }
            }
        }
        return middles.isEmpty ? nil : Division(mesh: Mesh(vertices: points, faces: result), middles: middles, origins: origins)
    }

    /// Joins points across the tiles between them with new edges. Nil when no two of them are across from each other on a tile.
    func linked(_ points: Set<Int>) -> Division? {
        var result: [Face] = [], origins: [Int] = []
        for (index, face) in faces.enumerated() {
            let first = (0..<2).first { face.count == 4 && points.contains(face[$0]) && points.contains(face[$0 + 2]) }
            guard let first else {
                result.append(face)
                origins.append(index)
                continue
            }
            for corners in [[first, first + 1, first + 2], [first, first + 2, (first + 3) % 4]] {
                var piece = Face(corners.map(face.corner), from: face)
                piece.innerSides = 0
                result.append(piece)
                origins.append(index)
            }
        }
        return result.count == faces.count ? nil : Division(mesh: Mesh(vertices: vertices, faces: result), origins: origins)
    }
}
