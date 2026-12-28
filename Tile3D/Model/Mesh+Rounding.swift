import Foundation
import simd

/// Rounding everything by dividing all tiles, the way Catmull and Clark have described it.
nonisolated extension Mesh {
    /// Every tile becomes three or four smaller ones that show the same picture together, and all points move to where the surface gets rounder.
    /// What is open stays open, with a rim that is round as well. Only the corners of a flat piece stay where they are, or every sign and every
    /// leaf would become a disc.
    func rounded() -> Mesh {
        // Every edge once, and the number of the edge at each side of a tile. Sorting is much faster than hashing.
        var sides: [(key: UInt64, side: Int)] = []
        sides.reserveCapacity(faces.count * 4)
        for (index, face) in faces.enumerated() {
            let count = face.count
            for corner in 0..<count {
                let a = UInt64(face.corners[corner]), b = UInt64(face.corners[(corner + 1) % count])
                sides.append((min(a, b) << 32 | max(a, b), index * 4 + corner))
            }
        }
        sides.sort { $0.key < $1.key }
        var edgeAt = [Int](repeating: -1, count: faces.count * 4), edges: [(a: Int, b: Int, uses: Int)] = []
        edges.reserveCapacity(sides.count / 2 + 1)
        var last = UInt64.max
        for (key, side) in sides {
            if key != last { edges.append((Int(key >> 32), Int(key & 0xFFFF_FFFF), 0)) }
            last = key
            edges[edges.count - 1].uses += 1
            edgeAt[side] = edges.count - 1
        }

        let old = vertices.map(\.position)
        var centers = [SIMD3<Float>](), aroundEdge = [SIMD3<Float>](repeating: .zero, count: edges.count)
        var aroundPoint = [SIMD3<Float>](repeating: .zero, count: old.count), tiles = [Float](repeating: 0, count: old.count)
        centers.reserveCapacity(faces.count)
        for (index, face) in faces.enumerated() {
            let count = face.count
            var center = SIMD3<Float>.zero
            for corner in 0..<count { center += old[face[corner]] }
            center /= Float(count)
            centers.append(center)
            for corner in 0..<count {
                aroundEdge[edgeAt[index * 4 + corner]] += center
                aroundPoint[face[corner]] += center
                tiles[face[corner]] += 1
            }
        }

        // An edge that does not have a tile on either side is a rim. Points there only follow the rim.
        var middles = [SIMD3<Float>](repeating: .zero, count: old.count), rims = [SIMD3<Float>](repeating: .zero, count: old.count)
        var edgeCount = [Float](repeating: 0, count: old.count), rimCount = [Int](repeating: 0, count: old.count)
        for edge in edges {
            let middle = (old[edge.a] + old[edge.b]) / 2
            for (point, other) in [(edge.a, edge.b), (edge.b, edge.a)] {
                middles[point] += middle
                edgeCount[point] += 1
                if edge.uses != 2 {
                    rims[point] += old[other]
                    rimCount[point] += 1
                }
            }
        }

        var next = vertices
        next.reserveCapacity(vertices.count + edges.count + faces.count)
        for index in old.indices where tiles[index] > 0 {
            if rimCount[index] > 0 {
                // The same goes for places where rims cross, such as the tip of two tiles that only touch there.
                if rimCount[index] == 2, tiles[index] > 1 { next[index].position = old[index] * 0.75 + rims[index] * 0.125 }
            } else {
                let count = edgeCount[index]
                next[index].position = (aroundPoint[index] / tiles[index] + middles[index] / count * 2 + old[index] * (count - 3)) / count
            }
        }
        for (index, edge) in edges.enumerated() {
            var vertex = Vertex.mix(vertices[edge.a], vertices[edge.b], 0.5)
            if edge.uses == 2 { vertex.position = (old[edge.a] + old[edge.b] + aroundEdge[index]) / 4 }
            next.append(vertex)
        }
        for (index, face) in faces.enumerated() {
            var vertex = Vertex.mix(vertices[face[0]], vertices[face[1]], 0.5)
            vertex = .mix(vertex, face.count == 4 ? .mix(vertices[face[2]], vertices[face[3]], 0.5) : vertices[face[2]], face.count == 4 ? 0.5 : 1 / 3)
            vertex.position = centers[index]
            next.append(vertex)
        }

        var result: [Face] = []
        result.reserveCapacity(faces.count * 4)
        for (index, face) in faces.enumerated() {
            let count = face.count, corners = (0..<count).map(face.corner)
            let sideCorners = (0..<count).map { corner -> FaceCorner in
                var middle = FaceCorner.mix(corners[corner], corners[(corner + 1) % count], 0.5)
                middle.vertex = old.count + edgeAt[index * 4 + corner]
                return middle
            }
            var center = count == 4 ? FaceCorner.mix(sideCorners[0], sideCorners[2], 0.5) : .mix(sideCorners[0], corners[2], 1 / 3)
            center.vertex = old.count + edges.count + index
            for corner in 0..<count {
                let before = (corner + count - 1) % count
                var piece = Face([corners[corner], sideCorners[corner], center, sideCorners[before]], from: face)
                // The two sides in the middle of the tile are new, and the others go on as what they were.
                piece.innerSides = 0b0110 | (face.innerSides >> corner & 1) | (face.innerSides >> before & 1) << 3
                result.append(piece)
            }
        }
        return Mesh(vertices: next, faces: result)
    }
}
