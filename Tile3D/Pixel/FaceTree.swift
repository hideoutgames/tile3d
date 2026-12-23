import simd

/// Finds faces of a mesh quickly, by the ray that hits them or by the edge that they share.
nonisolated final class FaceTree: Sendable {
    let mesh: Mesh

    private struct Node {
        var low: SIMD3<Float>
        var high: SIMD3<Float>
        /// The first face of a leaf, or the second child of a branch. The first child always comes right after its parent.
        var first: Int32
        /// Zero for a branch.
        var count: Int32
    }

    private let nodes: [Node]
    private let order: [Int32]
    /// The faces around every vertex, one list after the other.
    private let fanStarts: [Int32]
    private let fanFaces: [Int32]

    /// Hidden faces are not a part of it, but the others keep their numbers.
    init(_ mesh: Mesh, hiding isHidden: [Bool] = []) {
        self.mesh = mesh
        let shown = mesh.faces.indices.filter { isHidden.isEmpty || !isHidden[$0] }
        let boxes = mesh.faces.map { face in
            var low = mesh.position(face[0]), high = low
            for corner in 1..<face.count {
                low = simd_min(low, mesh.position(face[corner]))
                high = simd_max(high, mesh.position(face[corner]))
            }
            return (low: low, high: high)
        }
        var nodes: [Node] = [], order = shown.map(Int32.init)

        func build(_ range: Range<Int>) {
            var low = SIMD3<Float>(repeating: .infinity), high = -low, middleLow = low, middleHigh = high
            for index in range {
                let box = boxes[Int(order[index])], middle = (box.low + box.high) / 2
                low = simd_min(low, box.low)
                high = simd_max(high, box.high)
                middleLow = simd_min(middleLow, middle)
                middleHigh = simd_max(middleHigh, middle)
            }
            let place = nodes.count, spread = middleHigh - middleLow
            nodes.append(Node(low: low, high: high, first: Int32(range.lowerBound), count: Int32(range.count)))
            guard range.count > 4, spread.max() > 1e-6 else { return }
            let axis = spread.x >= spread.y && spread.x >= spread.z ? 0 : spread.y >= spread.z ? 1 : 2
            let half = middleLow[axis] + middleHigh[axis]
            var split = order[range].partition { boxes[Int($0)].low[axis] + boxes[Int($0)].high[axis] > half }
            if split == range.lowerBound || split == range.upperBound { split = (range.lowerBound + range.upperBound) / 2 }
            nodes[place].count = 0
            build(range.lowerBound..<split)
            nodes[place].first = Int32(nodes.count)
            build(split..<range.upperBound)
        }
        if !shown.isEmpty { build(shown.indices) }
        self.nodes = nodes
        self.order = order

        var starts = [Int32](repeating: 0, count: mesh.vertices.count + 1)
        for index in shown {
            for corner in 0..<mesh.faces[index].count { starts[mesh.faces[index][corner] + 1] += 1 }
        }
        for index in 1..<starts.count { starts[index] += starts[index - 1] }
        var next = starts, faces = [Int32](repeating: 0, count: Int(starts.last ?? 0))
        for index in shown {
            let face = mesh.faces[index]
            for corner in 0..<face.count {
                faces[Int(next[face[corner]])] = Int32(index)
                next[face[corner]] += 1
            }
        }
        fanStarts = starts
        fanFaces = faces
    }

    /// Faces closer together than this count as lying on top of each other.
    static let tieDistance: Float = 1e-4

    /// The closest face that a ray hits. Of faces in the same place it is the one drawn last, because that one shows.
    func hit(_ ray: Ray) -> (face: Int, distance: Float)? {
        guard !nodes.isEmpty else { return nil }
        // A direction of exactly zero would turn a ray along the side of a box into a miss.
        let inverse = 1 / ray.direction.replacing(with: SIMD3(repeating: 1e-12), where: simd_abs(ray.direction) .< 1e-12)
        var best: (face: Int, distance: Float)?

        func entry(_ node: Node) -> Float? {
            let a = (node.low - ray.origin) * inverse, b = (node.high - ray.origin) * inverse
            let near = simd_min(a, b).max(), far = simd_max(a, b).min()
            // Flat boxes need some tolerance.
            return near <= far + 1e-4 * max(abs(far), 1) && far >= 0 && near <= (best?.distance ?? .infinity) + Self.tieDistance ? near : nil
        }

        var stack = [0]
        while let index = stack.popLast() {
            let node = nodes[index]
            guard entry(node) != nil else { continue }
            if node.count == 0 {
                let children = (index + 1, Int(node.first))
                let isFirstCloser = (entry(nodes[children.0]) ?? .infinity) <= (entry(nodes[children.1]) ?? .infinity)
                stack.append(isFirstCloser ? children.1 : children.0)
                stack.append(isFirstCloser ? children.0 : children.1)
                continue
            }
            for slot in Int(node.first)..<Int(node.first + node.count) {
                let index = Int(order[slot]), face = mesh.faces[index]
                let a = mesh.position(face[0]), c = mesh.position(face[2])
                var distance = ray.distance(toTriangle: a, mesh.position(face[1]), c)
                if distance == nil, face.count == 4 { distance = ray.distance(toTriangle: a, c, mesh.position(face[3])) }
                guard let distance else { continue }
                if let known = best, abs(distance - known.distance) < Self.tieDistance ? index < known.face : distance > known.distance { continue }
                best = (index, distance)
            }
        }
        return best
    }

    /// The face on the other side of an edge. Where more than two meet, the one that continues most evenly.
    func neighbor(of face: Int, acrossEdgeAt corner: Int) -> Int? {
        let owner = mesh.faces[face], a = owner[corner], b = owner[(corner + 1) % owner.count]
        let normal = mesh.normal(of: face)
        var best: (face: Int, fit: Float)?
        for slot in Int(fanStarts[a])..<Int(fanStarts[a + 1]) {
            let other = Int(fanFaces[slot])
            guard other != face, mesh.faces[other].indices.contains(b) else { continue }
            let fit = dot(mesh.normal(of: other), normal)
            if fit > best?.fit ?? -.infinity { best = (other, fit) }
        }
        return best?.face
    }
}
