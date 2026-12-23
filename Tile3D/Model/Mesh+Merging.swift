import simd

nonisolated extension Mesh {
    /// The same shape with as few faces as possible: tiles in one plane become one, or a few when their outline has a dent. Pictures get lost.
    func withoutSeams() -> Mesh {
        let normals = faces.indices.map { normal(of: $0) }
        var region = Array(faces.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while region[index] != index {
                region[index] = region[region[index]]
                index = region[index]
            }
            return index
        }
        for case (_, (let first, let second?)) in EdgeTable(self).pairs where dot(normals[first], normals[second]) > 0.99999 { region[root(second)] = root(first) }

        // The way around every region, or nil when it has a hole or touches itself.
        var outlines: [(faces: [Int], ring: [Int]?)] = []
        var needed: Set<Int> = []
        for (_, members) in Dictionary(grouping: faces.indices, by: root).sorted(by: { $0.key < $1.key }) {
            guard let ring = outline(of: members), let corners = corners(of: ring, normal: normals[members[0]]) else {
                outlines.append((members, nil))
                needed.formUnion(members.flatMap { faces[$0].indices })
                continue
            }
            outlines.append((members, ring))
            needed.formUnion(corners)
        }
        var result: [Face] = []
        for (members, ring) in outlines {
            guard let ring else {
                result += members.map { faces[$0] }
                continue
            }
            // Points in the middle of a side stay when something beside it needs them, or there would be a gap.
            let corners = ring.filter(needed.contains).map { FaceCorner(vertex: $0, uv: .zero, tint: .white) }
            result += Self.pieces(of: corners, sheet: faces[members[0]].sheet) { position($0) }
        }
        var mesh = Mesh(vertices: vertices, faces: result)
        mesh.removeUnusedVertices()
        return mesh
    }

    /// The points around some faces, in the direction of the faces. Nil when there is more than one way around.
    private func outline(of members: [Int]) -> [Int]? {
        var sides: Set<SIMD2<Int>> = []
        for member in members {
            let corners = faces[member].indices
            for index in corners.indices { sides.insert(SIMD2(corners[index], corners[(index + 1) % corners.count])) }
        }
        var next: [Int: Int] = [:]
        for side in sides where !sides.contains(SIMD2(side.y, side.x)) {
            guard next.updateValue(side.y, forKey: side.x) == nil else { return nil }
        }
        guard let start = next.keys.min() else { return nil }
        var ring = [start]
        while let step = next[ring.last!], step != start {
            guard ring.count < next.count else { return nil }
            ring.append(step)
        }
        return ring.count == next.count ? ring : nil
    }

    /// The points where an outline turns.
    private func corners(of ring: [Int], normal: SIMD3<Float>) -> [Int]? {
        var result: [Int] = []
        for index in ring.indices {
            let before = position(ring[(index + ring.count - 1) % ring.count]), here = position(ring[index]), after = position(ring[(index + 1) % ring.count])
            let turn = dot(cross((here - before).normalizedOrZero, (after - here).normalizedOrZero), normal)
            if abs(turn) > 1e-3 { result.append(ring[index]) }
        }
        return result.count > 2 ? result : nil
    }

    /// For each vertex the number of the shape that it belongs to. Shapes are parts that share no points.
    var shapeNumbers: [Int] {
        var result = [Int](repeating: -1, count: vertices.count)
        for (number, faces) in pieces.enumerated() { for face in faces { for vertex in self.faces[face].indices { result[vertex] = number } } }
        return result
    }
}
