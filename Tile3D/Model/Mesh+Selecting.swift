import simd

/// Tells which faces use an edge. Sorting numbers is much faster than hashing thousands of edges.
nonisolated struct EdgeTable: Sendable {
    struct Use: Sendable, Equatable {
        var face: Int
        /// The corner of the face where the edge starts.
        var corner: Int
    }

    private struct Entry: Sendable {
        var key: UInt64
        var face: Int32
        var corner: Int32
    }

    private let entries: [Entry]

    /// Some faces can be left out, as if they were not there.
    init(_ mesh: Mesh, without excluded: Set<Int> = []) {
        var entries: [Entry] = []
        entries.reserveCapacity(mesh.faces.count * 4)
        for (index, face) in mesh.faces.enumerated() where excluded.isEmpty || !excluded.contains(index) {
            let count = face.count
            for corner in 0..<count {
                let key = Self.key(UInt64(face.corners[corner]), UInt64(face.corners[(corner + 1) % count]))
                entries.append(Entry(key: key, face: Int32(index), corner: Int32(corner)))
            }
        }
        entries.sort { $0.key < $1.key }
        self.entries = entries
    }

    private static func key(_ a: UInt64, _ b: UInt64) -> UInt64 { min(a, b) << 32 | max(a, b) }

    /// Every edge once, with the first two faces that use it.
    var pairs: [(edge: Edge, faces: (Int, Int?))] {
        var result: [(edge: Edge, faces: (Int, Int?))] = []
        var start = 0
        while start < entries.count {
            var end = start + 1
            while end < entries.count, entries[end].key == entries[start].key { end += 1 }
            let key = entries[start].key
            result.append((Edge(Int(key >> 32), Int(key & 0xFFFF_FFFF)), (Int(entries[start].face), end > start + 1 ? Int(entries[start + 1].face) : nil)))
            start = end
        }
        return result
    }

    func uses(of edge: Edge) -> [Use] {
        let key = Self.key(UInt64(edge.a), UInt64(edge.b))
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].key < key { low = middle + 1 } else { high = middle }
        }
        var result: [Use] = []
        while low < entries.count, entries[low].key == key {
            result.append(Use(face: Int(entries[low].face), corner: Int(entries[low].corner)))
            low += 1
        }
        return result
    }

    /// Edges with a face on one side only.
    var borders: [Edge] {
        var result: [Edge] = []
        var index = 0
        while index < entries.count {
            var end = index + 1
            while end < entries.count, entries[end].key == entries[index].key { end += 1 }
            if end - index == 1 { result.append(Edge(Int(entries[index].key >> 32), Int(entries[index].key & 0xFFFF_FFFF))) }
            index = end
        }
        return result
    }
}

/// Tells which faces use a vertex.
nonisolated struct VertexTable: Sendable {
    private let starts: [Int32]
    private let items: [Int32]

    init(_ mesh: Mesh) {
        var starts = [Int32](repeating: 0, count: mesh.vertices.count + 1)
        for face in mesh.faces {
            for corner in 0..<face.count { starts[face[corner] + 1] += 1 }
        }
        for index in 1..<starts.count { starts[index] += starts[index - 1] }
        var next = starts, items = [Int32](repeating: 0, count: Int(starts.last ?? 0))
        for (index, face) in mesh.faces.enumerated() {
            for corner in 0..<face.count {
                items[Int(next[face[corner]])] = Int32(index)
                next[face[corner]] += 1
            }
        }
        (self.starts, self.items) = (starts, items)
    }

    func faces(of vertex: Int) -> ArraySlice<Int32> { items[Int(starts[vertex])..<Int(starts[vertex + 1])] }
}

nonisolated extension Mesh {
    /// Faces that share a vertex, directly or through other faces.
    func connected(to start: Int) -> Set<Int> { spread(from: [start]) { _, _ in true } }

    func connected(to start: Set<Int>) -> Set<Int> { spread(from: start) { _, _ in true } }

    /// Faces around a start that lie in the same plane and hang together.
    func flatArea(around start: Int) -> Set<Int> {
        let normal = normal(of: start), center = center(of: start)
        let table = EdgeTable(self)
        var result: Set<Int> = [start], queue = [start]
        while let face = queue.popLast() {
            for edge in faces[face].edges {
                for use in table.uses(of: edge) where !result.contains(use.face) {
                    guard abs(dot(self.normal(of: use.face), normal)) > 0.999,
                          abs(dot(self.center(of: use.face) - center, normal)) < 0.01 else { continue }
                    result.insert(use.face)
                    queue.append(use.face)
                }
            }
        }
        return result
    }

    private func spread(from start: Set<Int>, where allows: (Int, Int) -> Bool) -> Set<Int> {
        let table = VertexTable(self)
        var isReached = [Bool](repeating: false, count: faces.count)
        var queue = start.filter(faces.indices.contains)
        for face in queue { isReached[face] = true }
        var pending = Array(queue)
        while let face = pending.popLast() {
            for corner in 0..<faces[face].count {
                for next in table.faces(of: faces[face][corner]) where !isReached[Int(next)] && allows(face, Int(next)) {
                    isReached[Int(next)] = true
                    pending.append(Int(next))
                    queue.insert(Int(next))
                }
            }
        }
        return queue
    }

    /// Faces that show the same part of the same sheet, turned any way.
    func sameTile(as start: Int) -> Set<Int> {
        let sheet = faces[start].sheet, area = faces[start].uvBounds
        return Set(faces.indices.filter { index in
            guard faces[index].sheet == sheet else { return false }
            let other = faces[index].uvBounds
            return simd_distance(other.min, area.min) < 0.1 && simd_distance(other.max, area.max) < 0.1
        })
    }

    /// Faces that look the same way.
    func sameFacing(as start: Int) -> Set<Int> {
        let normal = normal(of: start)
        return Set(faces.indices.filter { dot(self.normal(of: $0), normal) > 0.99 })
    }

    /// The belt of quads through a face, leaving through the side that starts at `corner` and the opposite one.
    func faceLoop(through start: Int, corner: Int) -> Set<Int> {
        let table = EdgeTable(self)
        var result: Set<Int> = [start]
        guard faces[start].count == 4 else { return result }
        for side in [corner, (corner + 2) % 4] {
            var face = start, side = side
            while true {
                let edge = Edge(faces[face][side], faces[face][(side + 1) % 4])
                let next = table.uses(of: edge).filter { $0.face != face }
                guard next.count == 1, let next = next.first, faces[next.face].count == 4, result.insert(next.face).inserted else { break }
                (face, side) = (next.face, (next.corner + 2) % 4)
            }
        }
        return result
    }

    /// The line of edges that runs straight on from an edge. Along an outer border it follows the border.
    func edgeLoop(through start: Edge) -> Set<Edge> {
        let table = EdgeTable(self), corners = VertexTable(self)
        let isBorder = table.uses(of: start).count == 1
        var result: Set<Edge> = [start]
        for end in [start.a, start.b] {
            var edge = start, vertex = end
            while true {
                let around = corners.faces(of: vertex).map(Int.init)
                let touching = Set(table.uses(of: edge).map(\.face))
                var spokes: Set<Edge> = []
                for face in around { spokes.formUnion(faces[face].edges.filter { $0.a == vertex || $0.b == vertex }) }
                let next: [Edge]
                if isBorder {
                    next = spokes.filter { $0 != edge && table.uses(of: $0).count == 1 }
                } else {
                    guard spokes.count == 4, around.count == 4 else { break }
                    next = spokes.filter { $0 != edge && touching.isDisjoint(with: table.uses(of: $0).map(\.face)) }
                }
                guard next.count == 1, let following = next.first, result.insert(following).inserted else { break }
                vertex = following.a == vertex ? following.b : following.a
                edge = following
            }
        }
        return result
    }
}
