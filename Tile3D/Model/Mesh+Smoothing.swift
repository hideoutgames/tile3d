import Foundation
import simd

/// Letting tiles go over into each other, and finding the edges where they do not.
nonisolated extension Mesh {
    /// Pairs of sides that belong to the same edge, each as the number of the tile times four plus its corner. Edges with one tile or with more
    /// than two are left out.
    private var sidePairs: [(Int, Int)] {
        var sides: [(key: UInt64, side: Int)] = []
        sides.reserveCapacity(faces.count * 4)
        for (index, face) in faces.enumerated() {
            let count = face.count
            for corner in 0..<count {
                let a = UInt64(face.corners[corner]), b = UInt64(face.corners[(corner + 1) % count])
                sides.append((min(a, b) << 32 | max(a, b), index * 4 + corner))
            }
        }
        // Sorting is much faster than hashing.
        sides.sort { $0.key < $1.key }
        var result: [(Int, Int)] = [], start = 0
        result.reserveCapacity(sides.count / 2)
        while start < sides.count {
            var end = start + 1
            while end < sides.count, sides[end].key == sides[start].key { end += 1 }
            if end - start == 2 { result.append((sides[start].side, sides[start + 1].side)) }
            start = end
        }
        return result
    }

    /// Edges between two tiles that look into directions this far apart, in degrees.
    func sharpEdges(from low: Float, to high: Float) -> Set<Edge> {
        let normals = normals, most = cos(low / 180 * .pi), least = cos(high / 180 * .pi)
        var result: Set<Edge> = []
        for (one, other) in sidePairs {
            let between = dot(normals[one / 4], normals[other / 4])
            guard between < most, between > least else { continue }
            let face = faces[one / 4]
            result.insert(Edge(face[one % 4], face[(one % 4 + 1) % face.count]))
        }
        return result
    }

    /// The same mesh with light that goes over from tile to tile wherever they meet at no more than an angle. Along all other edges each side has
    /// points of its own, so every tile stays where it is, and its number stays the same.
    func smoothed(upTo angle: Float) -> Mesh {
        let normals = normals, least = cos(min(max(angle, 0), 180) / 180 * .pi) - 1e-4
        // Corners at the same point belong together when there is a way from one to the other that crosses no sharp edge.
        var roots = Array(0..<faces.count * 4)
        func root(_ corner: Int) -> Int {
            var corner = corner
            while roots[corner] != corner {
                roots[corner] = roots[roots[corner]]
                corner = roots[corner]
            }
            return corner
        }
        for (one, other) in sidePairs where dot(normals[one / 4], normals[other / 4]) >= least {
            let face = faces[one / 4], second = faces[other / 4]
            let start = one, end = one / 4 * 4 + (one % 4 + 1) % face.count, otherStart = other, otherEnd = other / 4 * 4 + (other % 4 + 1) % second.count
            // Neighbors run along their edge in opposite directions, unless one of them is turned over.
            let isSame = face[start % 4] == second[otherStart % 4]
            for (a, b) in [(start, isSame ? otherStart : otherEnd), (end, isSame ? otherEnd : otherStart)] {
                let first = root(a), last = root(b)
                if first != last { roots[max(first, last)] = min(first, last) }
            }
        }

        var points = vertices, owner = [Int](repeating: -1, count: vertices.count), copies: [Int: Int] = [:], bent = [Bool](repeating: false, count: faces.count * 4)
        var result = faces
        for (index, face) in faces.enumerated() {
            for corner in 0..<face.count {
                let group = root(index * 4 + corner), point = face[corner]
                if dot(normals[index], normals[group / 4]) < 0.9998 { bent[group] = true }
                if owner[point] < 0 { owner[point] = group }
                guard owner[point] != group else { continue }
                if copies[group] == nil {
                    copies[group] = points.count
                    points.append(vertices[point])
                }
                result[index][corner] = copies[group]!
            }
        }
        // In the middle of something flat, there is nothing to go over into.
        for (index, face) in faces.enumerated() where (0..<face.count).contains(where: { bent[root(index * 4 + $0)] }) { result[index].isSmooth = true }
        return Mesh(vertices: points, faces: result)
    }
}
