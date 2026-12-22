import simd

nonisolated enum WeightStyle: Sendable {
    /// Every block or point follows a single bone.
    case rigid
    /// Points near a joint follow both bones a little.
    case smooth
}

/// Works out which bones move which parts of the model.
///
/// A part that touches nothing else, such as a block on its own, follows the bone that runs through it. A part with
/// several bones is divided point by point. Going to a bone through the outside of the part counts as a long way, which
/// keeps one leg from following the other.
nonisolated struct AutoWeights: Sendable {
    struct Influence: Sendable, Equatable {
        var bones = SIMD4<Int32>(repeating: -1)
        var weights = SIMD4<Float>.zero
    }

    private let skeleton: Skeleton
    private let style: WeightStyle
    /// The size of a sheet pixel in space.
    private let pixel: Float

    /// The weights of every vertex of every mesh. Runs in the background.
    @concurrent static func solve(_ meshes: [Mesh], skeleton: Skeleton, style: WeightStyle, pixel: Float) async -> [[Influence]] {
        AutoWeights(skeleton: skeleton, style: style, pixel: pixel).influences(for: meshes)
    }

    init(skeleton: Skeleton, style: WeightStyle, pixel: Float) {
        (self.skeleton, self.style, self.pixel) = (skeleton, style, pixel)
    }

    func influences(for meshes: [Mesh]) -> [[Influence]] {
        guard !skeleton.isEmpty else { return meshes.map { $0.vertices.map { _ in Influence() } } }
        var shares = meshes.map { mesh -> [[Int: Float]] in
            var result = [[Int: Float]](repeating: [:], count: mesh.vertices.count)
            for faces in mesh.pieces { assign(Piece(mesh: mesh, faces: faces), into: &result) }
            return result
        }
        if style == .smooth { joinSeams(meshes, &shares) }
        return shares.map { $0.map(influence) }
    }

    // MARK: Pieces

    private struct Piece {
        let mesh: Mesh
        let faces: [Int]
        let vertices: [Int]
        /// Normals of the faces around each vertex, added up.
        let outward: [Int: SIMD3<Float>]
        /// Whether the faces enclose a space without holes.
        let isClosed: Bool

        init(mesh: Mesh, faces: [Int]) {
            (self.mesh, self.faces) = (mesh, faces)
            var outward: [Int: SIMD3<Float>] = [:]
            for face in faces {
                let normal = mesh.normal(of: face)
                for vertex in mesh.faces[face].indices { outward[vertex, default: .zero] += normal }
            }
            self.outward = outward
            vertices = outward.keys.sorted()
            var sides: [Edge: Int] = [:]
            for edge in faces.flatMap({ mesh.faces[$0].edges }) { sides[edge, default: 0] += 1 }
            isClosed = sides.values.allSatisfy { $0 % 2 == 0 }
        }

        /// How much of a bone runs inside the piece, from 0 to 1. For open shapes such as flat figures, running along
        /// the surface counts too.
        func coverage(of bone: Bone, margin: Float) -> Float {
            let margin = isClosed ? 0 : margin
            let samples = 10
            let inside = (0..<samples).filter { index in
                let point = simd_mix(bone.head, bone.tail, SIMD3(repeating: (Float(index) + 0.5) / Float(samples)))
                return contains(point, margin: margin)
            }
            return Float(inside.count) / Float(samples)
        }

        /// Adds up how much of the view around a point the faces fill. This also works for shapes with holes.
        private func contains(_ point: SIMD3<Float>, margin: Float) -> Bool {
            var angle: Float = 0
            for face in faces {
                let corners = mesh.positions(of: face)
                for triangle in mesh.faces[face].triangles {
                    let a = corners[triangle.0] - point, b = corners[triangle.1] - point, c = corners[triangle.2] - point
                    if margin > 0, Self.distance(to: a, b, c) < margin { return true }
                    let la = length(a), lb = length(b), lc = length(c)
                    angle += 2 * atan2(dot(a, cross(b, c)), la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb)
                }
            }
            return abs(angle) > 2 * .pi
        }

        /// Distance from the origin to a triangle.
        private static func distance(to a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float {
            let normal = cross(b - a, c - a).normalizedOrZero
            let foot = normal * dot(a, normal)
            let isInside = [(a, b), (b, c), (c, a)].allSatisfy { dot(cross($0.1 - $0.0, foot - $0.0), normal) >= 0 }
            if normal != .zero, isInside { return length(foot) }
            return [(a, b), (b, c), (c, a)].map { start, end in
                let edge = end - start
                return length(start + edge * min(max(-dot(start, edge) / max(length_squared(edge), 1e-10), 0), 1))
            }.min()!
        }

        /// Distance from a vertex to a bone, made longer for every time the way there passes through the surface.
        func distance(from vertex: Int, to bone: Bone, pixel: Float) -> Float {
            let start = mesh.position(vertex) - outward[vertex]!.normalizedOrZero * 0.004
            let path = bone.closestPoint(to: start) - start
            let reach = length(path)
            let straight = bone.distance(to: mesh.position(vertex))
            guard reach > 0.01 else { return straight }
            let ray = Ray(origin: start, direction: path / reach)
            let walls = mesh.crossings(ray, faces: faces).filter { $0.distance > 0.002 && $0.distance < reach - 0.002 }.count
            return (straight + pixel * Float(walls)) * (1 + 0.75 * Float(walls))
        }
    }

    private func assign(_ piece: Piece, into result: inout [[Int: Float]]) {
        let coverage = skeleton.bones.map { (bone: $0, share: piece.coverage(of: $0, margin: pixel * 1.5)) }
        let own = coverage.filter { $0.share >= 0.5 }.map(\.bone)
        // A plain block never bends, and neither does a part with one bone.
        if own.count > 1, piece.vertices.count > 8 {
            for vertex in piece.vertices { result[vertex] = share(of: vertex, in: piece, among: own) }
        } else if let bone = mainBone(of: piece, coverage) {
            for vertex in piece.vertices { result[vertex] = [bone: 1] }
        }
    }

    /// The bone with the longest stretch inside a piece, or the closest one for things that are only attached.
    private func mainBone(of piece: Piece, _ coverage: [(bone: Bone, share: Float)]) -> Int? {
        let inside = coverage.filter { $0.share > 0 }
        if let longest = inside.map({ $0.share * $0.bone.length }).max() {
            return inside.first { $0.share * $0.bone.length > longest * 0.98 }?.bone.id
        }
        let distances = skeleton.bones.map { bone in
            (bone.id, piece.vertices.reduce(0) { $0 + bone.distance(to: piece.mesh.position($1)) })
        }
        guard let least = distances.map(\.1).min() else { return nil }
        return owner(among: distances.filter { $0.1 <= least * 1.02 + 1e-4 }.map(\.0))
    }

    /// Points right between bones go to the bone that the others hang from.
    private func owner(among tied: [Int]) -> Int? {
        tied.count > 1 ? skeleton.commonAncestor(of: tied) ?? tied.first : tied.first
    }

    private func share(of vertex: Int, in piece: Piece, among bones: [Bone]) -> [Int: Float] {
        let position = piece.mesh.position(vertex)
        var distances: [Int: Float] = [:]
        var least = Float.infinity
        for (bone, straight) in bones.map({ ($0, $0.distance(to: position)) }).sorted(by: { $0.1 < $1.1 }) {
            // The way around can only be longer, so bones that are too far already need no closer look.
            if straight > least * 1.02 + blendZone(bone, bone) { continue }
            distances[bone.id] = piece.distance(from: vertex, to: bone, pixel: pixel)
            least = min(least, distances[bone.id]!)
        }
        let tied = bones.map(\.id).filter { distances[$0].map { $0 <= least * 1.02 + 1e-4 } ?? false }
        guard let main = owner(among: tied) else { return [:] }
        guard style == .smooth, let mainBone = skeleton.bone(main) else { return [main: 1] }
        var result: [Int: Float] = [main: 1]
        for bone in bones where bone.id != main && areJoined(bone, mainBone) {
            guard let distance = distances[bone.id] else { continue }
            let pull = 1 - smoothstep((distance - least) / blendZone(bone, mainBone))
            if pull > 0 { result[bone.id] = pull }
        }
        let total = result.values.reduce(0, +)
        return result.mapValues { $0 / total }
    }

    /// How far the influence of two neighbors overlaps.
    private func blendZone(_ a: Bone, _ b: Bone) -> Float { max(min(a.length, b.length) * 0.25, pixel) }

    private func areJoined(_ a: Bone, _ b: Bone) -> Bool { a.parent == b.id || b.parent == a.id }

    private func smoothstep(_ value: Float) -> Float {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: Seams

    /// Gives points of separate parts that meet at a joint the same weights, so that no gap opens between them.
    /// Parts that only touch, such as an arm beside the body, stay apart.
    private func joinSeams(_ meshes: [Mesh], _ shares: inout [[[Int: Float]]]) {
        struct Place { var mesh: Int, vertex: Int }
        var groups: [SIMD3<Int32>: [Place]] = [:]
        for (index, mesh) in meshes.enumerated() {
            for (vertex, value) in mesh.vertices.enumerated() {
                let key = SIMD3<Int32>((value.position / Mesh.weldDistance).rounded(.toNearestOrAwayFromZero))
                groups[key, default: []].append(Place(mesh: index, vertex: vertex))
            }
        }
        for group in groups.values where group.count > 1 {
            let old = group.map { shares[$0.mesh][$0.vertex] }
            let mains = old.map { share in skeleton.bones.max { share[$0.id] ?? 0 < share[$1.id] ?? 0 } }
            for (index, place) in group.enumerated() {
                guard let main = mains[index] else { continue }
                let position = meshes[place.mesh].position(place.vertex)
                let joined = group.indices.filter { other in
                    guard let bone = mains[other] else { return false }
                    return bone.id == main.id || areJoined(bone, main)
                        && simd_distance(bone.closestPoint(to: position), main.closestPoint(to: position)) < pixel
                }
                var sum: [Int: Float] = [:]
                for other in joined { sum.merge(old[other]) { $0 + $1 } }
                shares[place.mesh][place.vertex] = sum.mapValues { $0 / Float(joined.count) }
            }
        }
    }

    private func influence(_ share: [Int: Float]) -> Influence {
        var result = Influence()
        let strongest = share.filter { $0.value > 0.03 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4)
        let total = strongest.reduce(0) { $0 + $1.value }
        for (slot, entry) in strongest.enumerated() {
            result.bones[slot] = Int32(entry.key)
            result.weights[slot] = entry.value / total
        }
        return result
    }
}

nonisolated extension Mesh {
    /// Takes over computed weights for all vertices.
    mutating func apply(_ influences: [AutoWeights.Influence]) {
        guard influences.count == vertices.count else { return }
        updateVertices(vertices.indices) { index, vertex in
            (vertex.bones, vertex.weights) = (influences[index].bones, influences[index].weights)
        }
    }
}
