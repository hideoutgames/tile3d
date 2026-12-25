import Foundation
import simd

/// Sorts triangles into nested boxes, so that thousands of rays can be tested quickly.
nonisolated struct TriangleTree: Sendable {
    private struct Node: Sendable {
        var low: SIMD3<Float>
        var high: SIMD3<Float>
        /// The first triangle of a leaf, or the second child of a branch. The first child comes right after its parent.
        var start: Int32
        /// Zero for branches.
        var count: Int32
    }

    private struct Triangle: Sendable {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>
        var center: SIMD3<Float> { (a + b + c) / 3 }
    }

    private var nodes: [Node] = []
    private var triangles: [Triangle]

    init(_ meshes: [Mesh]) {
        triangles = meshes.flatMap { mesh in
            mesh.faces.flatMap { face in
                face.triangles.map { Triangle(a: mesh.position(face[$0.0]), b: mesh.position(face[$0.1]), c: mesh.position(face[$0.2])) }
            }
        }
        if !triangles.isEmpty { split(0..<triangles.count) }
    }

    private mutating func split(_ range: Range<Int>) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        var centerLow = low, centerHigh = high
        for triangle in triangles[range] {
            low = simd_min(low, simd_min(triangle.a, simd_min(triangle.b, triangle.c)))
            high = simd_max(high, simd_max(triangle.a, simd_max(triangle.b, triangle.c)))
            centerLow = simd_min(centerLow, triangle.center)
            centerHigh = simd_max(centerHigh, triangle.center)
        }
        let index = nodes.count, size = centerHigh - centerLow
        nodes.append(Node(low: low, high: high, start: Int32(range.lowerBound), count: Int32(range.count)))
        guard range.count > 4, size.max() > 0 else { return }
        let axis = size.x == size.max() ? 0 : size.y == size.max() ? 1 : 2
        let limit = (centerLow[axis] + centerHigh[axis]) / 2
        var middle = triangles[range].partition { $0.center[axis] >= limit }
        if middle == range.lowerBound || middle == range.upperBound { middle = (range.lowerBound + range.upperBound) / 2 }
        split(range.lowerBound..<middle)
        nodes[index].start = Int32(nodes.count)
        nodes[index].count = 0
        split(middle..<range.upperBound)
    }

    /// The distance to the closest triangle, or nil when there is none within reach.
    func hit(_ ray: Ray, within reach: Float) -> Float? { closest(to: ray, within: reach)?.distance }

    /// Whether a ray gets out into the open. Something close is in its way, and so is the inside of a body, however far away that is.
    func isOpen(_ ray: Ray, beyond reach: Float) -> Bool {
        guard let (distance, index) = closest(to: ray, within: .greatestFiniteMagnitude) else { return true }
        let triangle = triangles[index]
        return distance > reach && dot(cross(triangle.b - triangle.a, triangle.c - triangle.a), ray.direction) < 0
    }

    private func closest(to ray: Ray, within reach: Float) -> (distance: Float, triangle: Int)? {
        guard !nodes.isEmpty else { return nil }
        let inverse = 1 / ray.direction
        var nearest = reach, found = -1
        nodes.withUnsafeBufferPointer { nodes in
            triangles.withUnsafeBufferPointer { triangles in
                withUnsafeTemporaryAllocation(of: Int32.self, capacity: 128) { stack in
                    var depth = 1
                    stack[0] = 0
                    while depth > 0 {
                        depth -= 1
                        let index = Int(stack[depth]), node = nodes[index]
                        let first = (node.low - ray.origin) * inverse, second = (node.high - ray.origin) * inverse
                        // Boxes around tiles are flat, so without some room a ray that meets the very edge of one would miss it.
                        let enter = max(simd_min(first, second).max(), 0), leave = min(simd_max(first, second).min(), nearest)
                        guard enter <= leave * 1.00001 + 1e-5 else { continue }
                        if node.count == 0 {
                            guard depth + 2 <= stack.count else { continue }
                            stack[depth] = node.start
                            stack[depth + 1] = Int32(index + 1)
                            depth += 2
                        } else {
                            for index in Int(node.start)..<Int(node.start + node.count) {
                                let triangle = triangles[index]
                                if let distance = ray.distance(toTriangle: triangle.a, triangle.b, triangle.c), distance < nearest { (nearest, found) = (distance, index) }
                            }
                        }
                    }
                }
            }
        }
        return found >= 0 ? (nearest, found) : nil
    }
}

nonisolated extension Mesh {
    /// How open each corner of each face is to its surroundings, from 0 to 1.
    ///
    /// Rays leave a corner in all directions that its face can see. The sooner they meet something, the darker it is.
    func openness(among tree: TriangleTree, reach: Float, rays: Int = 64) -> [SIMD4<Float>] {
        let directions = Self.directions(rays)
        var result = [SIMD4<Float>](repeating: .one, count: faces.count)
        let chunk = 32
        result.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer
            DispatchQueue.concurrentPerform(iterations: (faces.count + chunk - 1) / chunk) { part in
                for index in part * chunk..<min((part + 1) * chunk, faces.count) {
                    let normal = normal(of: index), center = center(of: index)
                    for corner in 0..<faces[index].count {
                        // A little toward the middle, or walls that stand right on the corner would not count.
                        let origin = simd_mix(position(faces[index][corner]), center, SIMD3(repeating: 0.02)) + normal * reach * 0.005
                        var open: Float = 0, total: Float = 0
                        for direction in directions {
                            let slope = dot(direction, normal)
                            guard slope > 0.02 else { continue }
                            total += slope
                            open += slope * (tree.hit(Ray(origin: origin, direction: direction), within: reach) ?? reach) / reach
                        }
                        buffer[index][corner] = total > 0 ? open / total : 1
                    }
                }
            }
        }
        return smoothed(result)
    }

    /// Evens out small differences between neighbors in one plane, which would show as edges.
    private func smoothed(_ values: [SIMD4<Float>]) -> [SIMD4<Float>] {
        let table = VertexTable(self), normals = faces.indices.map { normal(of: $0) }
        var result = values
        for (index, face) in faces.enumerated() {
            for corner in 0..<face.count {
                var sum: Float = 0, count: Float = 0
                for other in table.faces(of: face[corner]).map(Int.init) where dot(normals[other], normals[index]) > 0.99 {
                    for slot in 0..<faces[other].count where faces[other][slot] == face[corner] && abs(values[other][slot] - values[index][corner]) < 0.15 {
                        sum += values[other][slot]
                        count += 1
                    }
                }
                if count > 0 { result[index][corner] = sum / count }
            }
        }
        return result
    }

    /// Evenly spread directions all around.
    static func directions(_ count: Int) -> [SIMD3<Float>] {
        (0..<count).map { index in
            let y = 1 - 2 * (Float(index) + 0.5) / Float(count)
            let turn = Float(index) * 2.399963
            return SIMD3(cos(turn) * sqrt(1 - y * y), y, sin(turn) * sqrt(1 - y * y))
        }
    }

    // MARK: Corner colors

    /// Mixes a color into the corners of another version of this mesh. `amounts` tells how much of it each corner gets.
    mutating func tint(_ color: RGBA, amounts: [Int: SIMD4<Float>], over base: Mesh) {
        edit { _, faces in
            for (index, amount) in amounts where faces.indices.contains(index) {
                faces[index] = base.faces[index]
                for corner in 0..<faces[index].count where amount[corner] > 0 {
                    faces[index].setTint(base.faces[index].tint(at: corner).mixed(with: color, amount[corner]), at: corner)
                }
            }
        }
        chooseDiagonals(of: amounts.keys)
    }

    mutating func clearTints(of selected: some Sequence<Int>) {
        edit { _, faces in
            for index in selected { faces[index].tints = Face.untinted }
        }
    }

    /// Turns openness and soft light from above into corner colors. Shadows lean toward blue, the way they do outdoors.
    mutating func bake(_ openness: [SIMD4<Float>], strength: Float, of selected: some Sequence<Int>) {
        let mesh = self, light = simd_normalize(SIMD3<Float>(0.35, 0.8, 0.45))
        edit { _, faces in
            for index in selected {
                let normal = mesh.normal(of: index)
                let side = 0.74 + 0.18 * max(dot(normal, light), 0) + 0.10 * (normal.y * 0.5 + 0.5)
                for corner in 0..<faces[index].count {
                    let value = min(side, 1) * (0.3 + 0.7 * openness[index][corner])
                    let dark = (1 - value) * strength
                    let color = simd_clamp(1 - dark * SIMD3<Float>(1.06, 1, 0.86), .zero, .one) * 255
                    faces[index].setTint(RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255), at: corner)
                }
            }
        }
        chooseDiagonals(of: selected)
    }
}
