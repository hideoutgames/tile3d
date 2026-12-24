import simd

/// Works out which bones move which parts of the model.
///
/// `BoneRegions` decides which bone each block follows, so a block keeps its shape. Models that bend softly blend between two bones around
/// the joint that connects them.
nonisolated struct AutoWeights: Sendable {
    struct Influence: Sendable, Equatable {
        var bones = SIMD4<Int32>(repeating: -1)
        var weights = SIMD4<Float>.zero
    }

    /// What one mesh follows.
    struct Result: Sendable {
        var vertices: [Influence]
        /// The bone of each tile as a whole. All -1 when the mesh bends softly.
        var faces: [Int32]
    }

    private let skeleton: Skeleton
    private let style: WeightStyle
    /// The size of a sheet pixel in space.
    private let pixel: Float

    /// The weights of every mesh. Runs in the background.
    @concurrent static func solve(_ meshes: [Mesh], skeleton: Skeleton, style: WeightStyle, pixel: Float) async -> [Result] {
        AutoWeights(skeleton: skeleton, style: style, pixel: pixel).results(for: meshes)
    }

    init(skeleton: Skeleton, style: WeightStyle, pixel: Float) {
        (self.skeleton, self.style, self.pixel) = (skeleton, style, pixel)
    }

    func results(for meshes: [Mesh]) -> [Result] {
        let owners = skeleton.isEmpty ? meshes.map { [Int32](repeating: -1, count: $0.faces.count) } : owners(for: meshes)
        let mains = zip(meshes, owners).map(mains)
        guard style == .smooth else {
            return zip(mains, owners).map { Result(vertices: $0.map { influence([$0: 1]) }, faces: $1) }
        }
        var shares = meshes.indices.map { blended(meshes[$0], owners[$0], mains[$0]) }
        joinSeams(meshes, &shares)
        return zip(shares, owners).map { Result(vertices: $0.map(influence), faces: $1.map { _ in -1 }) }
    }

    // MARK: Tiles

    /// The bone of every tile, `Face.still`, or -1.
    private func owners(for meshes: [Mesh]) -> [[Int32]] {
        let turn = skeleton.facing.turn.inverse, grid = SolidGrid(meshes, turnedBy: turn, middle: skeleton.middle)
        let bones = skeleton.bones.map { bone in
            var bone = bone
            (bone.head, bone.tail) = (turn.act(bone.head), turn.act(bone.tail))
            return bone
        }
        let sides = skeleton.bones.map { bone -> Float in
            guard let twin = skeleton.counterpart(of: bone.id).flatMap({ skeleton.bone($0) }) else { return 0 }
            return dot(bone.head + bone.tail - twin.head - twin.tail, skeleton.facing.side) > 0 ? 1 : -1
        }
        let stands = [.person, .animal, .bird].contains(skeleton.withRoles.kind)
        let regions = BoneRegions(grid, bones: bones, sides: sides, middle: skeleton.middle, reach: pixel, ground: stands ? grid.floorTop() : nil)
        return grid.blockOfFace.map { blocks in
            blocks.map { block in
                let owner = regions.owner(of: block)
                return owner == BoneRegions.floor ? Face.still : owner < 0 ? -1 : Int32(bones[owner].id)
            }
        }
    }

    /// The bone with the most tiles around each point, for everything that only knows points.
    private func mains(of mesh: Mesh, _ owners: [Int32]) -> [Int32] {
        around(mesh, owners).map { bones, counts in
            let most = (0..<4).filter { bones[$0] >= 0 }.max { (counts[$0], bones[$1]) < (counts[$1], bones[$0]) }
            return most.map { bones[$0] } ?? bones[0]
        }
    }

    /// The bones of the tiles around each point, and how many tiles each one has. Four are more than enough.
    private func around(_ mesh: Mesh, _ owners: [Int32]) -> [(bones: SIMD4<Int32>, counts: SIMD4<Int32>)] {
        var result = [(bones: SIMD4<Int32>, counts: SIMD4<Int32>)](repeating: (SIMD4(repeating: -1), .zero), count: mesh.vertices.count)
        for (face, owner) in zip(mesh.faces, owners) where owner != -1 {
            for corner in 0..<face.count {
                let vertex = face[corner]
                guard let slot = (0..<4).first(where: { result[vertex].bones[$0] == owner || result[vertex].bones[$0] == -1 }) else { continue }
                result[vertex].bones[slot] = owner
                result[vertex].counts[slot] += 1
            }
        }
        return result
    }

    // MARK: Bending

    /// Where the tiles of two bones meet, both move the points between them alike. Around their joint, that fades out.
    private func blended(_ mesh: Mesh, _ owners: [Int32], _ mains: [Int32]) -> [[Int32: Float]] {
        struct Border {
            let a: Bone, b: Bone
            var points: [Int] = []
        }
        var shares = mains.map { [$0: Float(1)] }
        let around = around(mesh, owners)
        for faces in mesh.pieces where faces.contains(where: { owners[$0] != owners[faces[0]] }) {
            let points = Set(faces.flatMap { mesh.faces[$0].indices }).sorted()
            var borders: [SIMD2<Int32>: Border] = [:]
            for point in points {
                let own = (0..<4).map { around[point].bones[$0] }.filter { $0 >= 0 }.sorted()
                for (index, first) in own.enumerated() {
                    for second in own[(index + 1)...] {
                        guard let a = skeleton.bone(Int(first)), let b = skeleton.bone(Int(second)), areJoined(a, b) else { continue }
                        borders[SIMD2(first, second), default: Border(a: a, b: b)].points.append(point)
                        (shares[point][first], shares[point][second]) = (1, 1)
                    }
                }
            }
            for border in borders.values {
                let joint = border.b.parent == border.a.id ? border.b.head : border.a.head, places = border.points.map(mesh.position)
                // An arm may also hang on to the side of the body, far away from the shoulder.
                let least = places.map { simd_distance($0, joint) }.min()!, ring = places.filter { simd_distance($0, joint) < least * 1.5 + pixel }
                let zone = blendZone(border.a, border.b), reach = ring.map { simd_distance($0, joint) }.max()! + zone
                for point in points where mains[point] == border.a.id || mains[point] == border.b.id {
                    let place = mesh.position(point), other = mains[point] == border.a.id ? border.b.id : border.a.id
                    guard shares[point][Int32(other)] == nil, simd_distance(place, joint) < reach else { continue }
                    let share = 1 - smoothstep(ring.map { simd_distance($0, place) }.min()! / zone)
                    if share > 0 { shares[point][Int32(other)] = share }
                }
            }
        }
        return shares.map { share in
            let total = share.values.reduce(0, +)
            return share.mapValues { $0 / total }
        }
    }

    /// How far the influence of two neighbors reaches beyond the place where they meet.
    private func blendZone(_ a: Bone, _ b: Bone) -> Float { max(min(a.length, b.length) * 0.25, pixel) }

    private func areJoined(_ a: Bone, _ b: Bone) -> Bool { a.parent == b.id || b.parent == a.id }

    private func smoothstep(_ value: Float) -> Float {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Gives points of separate parts that meet at a joint the same weights, so that no gap opens between them.
    /// Parts that only touch, such as an arm beside the body, stay apart.
    private func joinSeams(_ meshes: [Mesh], _ shares: inout [[[Int32: Float]]]) {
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
            let mains = old.map { share in skeleton.bones.max { share[Int32($0.id)] ?? 0 < share[Int32($1.id)] ?? 0 } }
            for (index, place) in group.enumerated() {
                guard let main = mains[index] else { continue }
                let position = meshes[place.mesh].position(place.vertex)
                let joined = group.indices.filter { other in
                    guard let bone = mains[other] else { return false }
                    return bone.id == main.id || areJoined(bone, main)
                        && simd_distance(bone.closestPoint(to: position), main.closestPoint(to: position)) < pixel
                }
                var sum: [Int32: Float] = [:]
                for other in joined { sum.merge(old[other]) { $0 + $1 } }
                shares[place.mesh][place.vertex] = sum.mapValues { $0 / Float(joined.count) }
            }
        }
    }

    private func influence(_ share: [Int32: Float]) -> Influence {
        var result = Influence()
        let strongest = share.filter { $0.key >= 0 && $0.value > 0.03 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4)
        if strongest.isEmpty, share[Face.still] != nil { result.bones[0] = Face.still }
        let total = strongest.reduce(0) { $0 + $1.value }
        for (slot, entry) in strongest.enumerated() {
            result.bones[slot] = entry.key
            result.weights[slot] = entry.value / total
        }
        return result
    }
}

nonisolated extension Mesh {
    /// Takes over computed weights. When `onlyMissing` is set, parts that follow a bone already stay as they are.
    mutating func apply(_ result: AutoWeights.Result, onlyMissing: Bool = false) {
        guard result.vertices.count == vertices.count, result.faces.count == faces.count else { return }
        updateVertices(vertices.indices) { index, vertex in
            if onlyMissing, vertex.isWeighted { return }
            (vertex.bones, vertex.weights) = (result.vertices[index].bones, result.vertices[index].weights)
        }
        updateFaces { index, face in
            if !onlyMissing || face.bone < 0 { face.bone = result.faces[index] }
        }
    }
}
