import CoreGraphics
import simd

/// Changes how strongly one bone moves the points under a round brush.
nonisolated struct WeightBrush: Sendable {
    enum Mode: String, Sendable, Codable { case add, subtract, smooth }

    var mode: Mode
    var bone: Int
    /// In model space.
    var radius: Float
    var strength: Float

    /// The brush reaches from `near` to `far`, so that a thin arm is painted all the way around.
    struct Dab: Sendable {
        var near: SIMD3<Float>
        var far: SIMD3<Float>
        /// Corners of the tile under the finger.
        var corners: [Int]

        init(_ hit: VolumeHit, in mesh: Mesh, radius: Float) {
            near = hit.near
            far = hit.far.flatMap { simd_distance($0, hit.near) <= radius * 2 ? $0 : nil } ?? hit.near
            corners = mesh.faces[hit.face].indices
        }

        /// The same dab on the other side of the model. There it only reaches what lies inside the brush.
        func mirrored(_ mirror: (SIMD3<Float>) -> SIMD3<Float>) -> Dab {
            var result = self
            (result.near, result.far, result.corners) = (mirror(near), mirror(far), [])
            return result
        }
    }

    /// Full in the middle, fading softly to nothing at the rim.
    func falloff(_ distance: Float) -> Float {
        let t = min(max(distance / max(radius, 1e-6), 0), 1)
        return (1 - t * t) * (1 - t * t)
    }

    /// The vertices that a dab reaches and how strongly. The nearest corner of a large tile always counts,
    /// because otherwise a small brush in its middle would do nothing.
    func reach(of dab: Dab, in mesh: Mesh) -> [Int: Float] {
        let core = Bone(id: 0, name: "", parent: nil, head: dab.near, tail: dab.far)
        var result: [Int: Float] = [:]
        for (index, vertex) in mesh.vertices.enumerated() {
            let value = falloff(core.distance(to: vertex.position))
            if value > 0.001 { result[index] = value }
        }
        if result.isEmpty, let nearest = dab.corners.min(by: { core.distance(to: mesh.position($0)) < core.distance(to: mesh.position($1)) }) {
            result[nearest] = falloff(radius * 0.7)
        }
        return result
    }

    /// Applies one dab. An `amount` of 1 has the full effect of the strength setting in the middle of the brush.
    func apply(_ dab: Dab, amount: Float, skeleton: Skeleton, neighbors: [[Int]], to mesh: inout Mesh) {
        let reach = reach(of: dab, in: mesh)
        let before = mesh.vertices
        mesh.updateVertices(reach.keys) { index, vertex in
            let old = vertex.weight(of: bone), change = min(strength * amount * reach[index]!, 1)
            switch mode {
            case .add:
                vertex.setWeight(old + change, of: bone)
            case .subtract:
                guard old > 0 else { return }
                reduce(&vertex, to: old - change, skeleton)
            case .smooth:
                let around = neighbors[index]
                guard !around.isEmpty else { return }
                let average = around.reduce(0) { $0 + before[$1].weight(of: bone) } / Float(around.count)
                let next = old + (average - old) * change
                if next < old { reduce(&vertex, to: next, skeleton) } else { vertex.setWeight(next, of: bone) }
            }
        }
    }

    /// Lowers the weight. Weights always add up to 1, so when no other bone moves the vertex, the closest one takes over.
    private func reduce(_ vertex: inout Vertex, to value: Float, _ skeleton: Skeleton) {
        guard vertex.weight(of: bone) > 0.999 else { return vertex.setWeight(value, of: bone) }
        let place = vertex.position
        let others = skeleton.bones.filter { $0.id != bone }
        if let next = others.min(by: { $0.distance(to: place) < $1.distance(to: place) }) {
            vertex.setWeight(1 - max(value, 0), of: next.id)
        } else if value < 0.9 {
            vertex.removeBone(bone)
        }
    }
}

/// Places dabs at even distances along a stroke, so that the result does not depend on how often touches arrive.
nonisolated struct StrokePath: Sendable {
    struct Sample: Sendable, Equatable {
        var point: CGPoint
        var pressure: Float
    }

    let spacing: CGFloat
    private var last: Sample?
    /// Distance covered since the last dab.
    private var covered: CGFloat = 0

    init(spacing: CGFloat) { self.spacing = max(spacing, 1) }

    mutating func add(_ point: CGPoint, pressure: Float) -> [Sample] {
        let next = Sample(point: point, pressure: pressure)
        guard let start = last else {
            last = next
            return [next]
        }
        last = next
        let length = hypot(point.x - start.point.x, point.y - start.point.y)
        guard length > 0 else { return [] }
        var result: [Sample] = []
        var position = spacing - covered
        while position <= length {
            let t = position / length
            result.append(Sample(
                point: CGPoint(x: start.point.x + (point.x - start.point.x) * t, y: start.point.y + (point.y - start.point.y) * t),
                pressure: start.pressure + (pressure - start.pressure) * Float(t)))
            position += spacing
        }
        covered = length - (position - spacing)
        return result
    }
}
