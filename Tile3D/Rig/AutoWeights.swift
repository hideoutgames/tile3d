import simd

/// Works out which bones move which parts of the model.
///
/// A part that touches nothing else, such as a block on its own, follows the bone that runs through it. A part with
/// several bones is divided tile by tile, or point by point for soft bends. Going to a bone through the outside of the
/// part counts as a long way, which keeps one leg from following the other.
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
        var faces = meshes.map { [Int32](repeating: -1, count: $0.faces.count) }
        guard !skeleton.isEmpty else {
            return zip(meshes, faces).map { Result(vertices: $0.vertices.map { _ in Influence() }, faces: $1) }
        }
        var shares = meshes.indices.map { index -> [[Int: Float]] in
            let mesh = meshes[index]
            var result = [[Int: Float]](repeating: [:], count: mesh.vertices.count)
            for piece in mesh.pieces { assign(Piece(mesh: mesh, faces: piece), into: &result, &faces[index]) }
            return result
        }
        if style == .smooth { joinSeams(meshes, &shares) }
        return zip(shares, faces).map { Result(vertices: $0.map(influence), faces: $1) }
    }

    /// The middle of the block behind every tile. The sides of one block share it.
    static func blocks(of mesh: Mesh) -> [SIMD3<Float>] {
        var result = [SIMD3<Float>](repeating: .zero, count: mesh.faces.count)
        for faces in mesh.pieces {
            let piece = Piece(mesh: mesh, faces: faces)
            for face in faces { result[face] = piece.block(behind: face) }
        }
        return result
    }

    // MARK: Pieces

    private struct Piece {
        let mesh: Mesh
        let faces: [Int]
        let vertices: [Int]
        private let grid: FaceGrid
        /// Normals of the faces around each vertex, added up.
        let outward: [Int: SIMD3<Float>]
        /// Whether the faces enclose a space without holes.
        let isClosed: Bool

        init(mesh: Mesh, faces: [Int]) {
            (self.mesh, self.faces) = (mesh, faces)
            grid = FaceGrid(mesh: mesh, faces: faces)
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

        /// Distance from a point just inside the piece to a bone, made longer for every time the way there passes
        /// through the surface.
        func distance(from start: SIMD3<Float>, straight: Float, to bone: Bone, pixel: Float) -> Float {
            let path = bone.closestPoint(to: start) - start
            let reach = length(path)
            guard reach > 0.01 else { return straight }
            let ray = Ray(origin: start, direction: path / reach)
            let walls = mesh.crossings(ray, faces: grid.faces(from: start, to: start + path)).filter { $0.distance > 0.002 && $0.distance < reach - 0.002 }.count
            return (straight + pixel * Float(walls)) * (1 + 0.75 * Float(walls))
        }

        /// A little below the surface at a vertex.
        func inside(_ vertex: Int) -> SIMD3<Float> { mesh.position(vertex) - outward[vertex]!.normalizedOrZero * 0.004 }

        /// The middle of the block behind a tile. For thin things this is the tile itself.
        func block(behind face: Int) -> SIMD3<Float> {
            let points = mesh.positions(of: face), center = points.reduce(.zero, +) / Float(points.count)
            let inward = -mesh.normal(of: face), side = simd_distance(points[0], points[1]), other = simd_distance(points[1], points[2])
            let depth = min(side, other)
            let start = center + inward * 0.004
            let far = mesh.crossings(Ray(origin: start, direction: inward), faces: grid.faces(from: start, to: start + inward * depth))
                .first { $0.distance > 0.002 }?.distance
            guard let far else { return isClosed ? center + inward * depth / 2 : center }
            return center + inward * min(far, depth) / 2
        }

        /// Tiles that share an edge with each tile.
        func neighbors() -> [[Int]] {
            var owners: [Edge: [Int]] = [:]
            for (index, face) in faces.enumerated() {
                for edge in mesh.faces[face].edges { owners[edge, default: []].append(index) }
            }
            return faces.indices.map { index in mesh.faces[faces[index]].edges.flatMap { owners[$0]!.filter { $0 != index } } }
        }
    }

    private func assign(_ piece: Piece, into result: inout [[Int: Float]], _ tiles: inout [Int32]) {
        let coverage = skeleton.bones.map { (bone: $0, share: piece.coverage(of: $0, margin: pixel * 1.5)) }
        let own = coverage.filter { $0.share >= 0.5 }.map(\.bone)
        // A plain block never bends, and neither does a part with one bone.
        if own.count > 1, piece.vertices.count > 8 {
            if style == .rigid { return divide(piece, among: own, into: &result, &tiles) }
            for vertex in piece.vertices { result[vertex] = share(of: vertex, in: piece, among: own) }
        } else if let bone = mainBone(of: piece, coverage) {
            for vertex in piece.vertices { result[vertex] = [bone: 1] }
            if style == .rigid { for face in piece.faces { tiles[face] = Int32(bone) } }
        }
    }

    /// Gives every tile of a piece to one bone.
    private func divide(_ piece: Piece, among bones: [Bone], into result: inout [[Int: Float]], _ tiles: inout [Int32]) {
        var owners = piece.faces.map { face in
            let place = piece.block(behind: face)
            return owner(among: closest(to: place, straight: { $0.distance(to: place) }, in: piece, among: bones).tied)
        }
        // A single tile between tiles of another bone would only tear a hole.
        for (index, around) in piece.neighbors().enumerated() where !around.isEmpty {
            let votes = Dictionary(grouping: around.compactMap { owners[$0] }, by: { $0 })
            guard let own = owners[index], votes[own] == nil, let most = votes.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { continue }
            owners[index] = most.key
        }
        for (face, owner) in zip(piece.faces, owners) {
            guard let owner else { continue }
            tiles[face] = Int32(owner)
            for corner in piece.mesh.faces[face].indices { result[corner][owner, default: 0] += 1 }
        }
        // Points between tiles go to the bone with the most of them, for everything that only knows points.
        for vertex in piece.vertices {
            guard let main = result[vertex].max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { continue }
            result[vertex] = [main.key: 1]
        }
    }

    /// The bone with the longest stretch inside a piece, or the closest one for things that are only attached.
    private func mainBone(of piece: Piece, _ coverage: [(bone: Bone, share: Float)]) -> Int? {
        let inside = coverage.filter { $0.share > 0 }
        if let longest = inside.map({ $0.share * $0.bone.length }).max() {
            return inside.first { $0.share * $0.bone.length > longest * 0.98 }?.bone.id
        }
        // Something held in a hand reaches far away from it, so the place where it comes closest counts as well.
        let distances = skeleton.bones.map { bone in
            let all = piece.vertices.map { bone.distance(to: piece.mesh.position($0)) }
            return (bone.id, all.reduce(0, +) / Float(all.count) + all.min()!)
        }
        guard let least = distances.map(\.1).min() else { return nil }
        return owner(among: distances.filter { $0.1 <= least * 1.02 + 1e-4 }.map(\.0))
    }

    /// Points right between bones go to the bone that the others hang from.
    private func owner(among tied: [Int]) -> Int? {
        tied.count > 1 ? skeleton.commonAncestor(of: tied) ?? tied.first : tied.first
    }

    /// How far away the bones are, and which ones are the closest.
    private func closest(to place: SIMD3<Float>, straight: (Bone) -> Float, in piece: Piece, among bones: [Bone]) -> (tied: [Int], distances: [Int: Float], least: Float) {
        var distances: [Int: Float] = [:]
        var least = Float.infinity
        for (bone, straight) in bones.map({ ($0, straight($0)) }).sorted(by: { $0.1 < $1.1 }) {
            // The way around can only be longer, so bones that are too far already need no closer look.
            if straight > least * 1.02 + blendZone(bone, bone) { continue }
            distances[bone.id] = piece.distance(from: place, straight: straight, to: bone, pixel: pixel)
            least = min(least, distances[bone.id]!)
        }
        return (bones.map(\.id).filter { distances[$0].map { $0 <= least * 1.02 + 1e-4 } ?? false }, distances, least)
    }

    private func share(of vertex: Int, in piece: Piece, among bones: [Bone]) -> [Int: Float] {
        let position = piece.mesh.position(vertex)
        let (tied, distances, least) = closest(to: piece.inside(vertex), straight: { $0.distance(to: position) }, in: piece, among: bones)
        guard let main = owner(among: tied), let mainBone = skeleton.bone(main) else { return [:] }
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

/// Finds the faces near a line quickly.
nonisolated struct FaceGrid: Sendable {
    private var cells: [SIMD3<Int32>: [Int]] = [:]
    private let size: Float
    private let all: [Int]

    init(mesh: Mesh, faces: [Int]) {
        all = faces
        // Small meshes are faster without a grid.
        guard faces.count > 60 else {
            size = 0
            return
        }
        let length = faces.reduce(Float.zero) { $0 + simd_distance(mesh.position(mesh.faces[$1][0]), mesh.position(mesh.faces[$1][2])) }
        size = max(length / Float(faces.count) * 1.5, 1e-3)
        for face in faces {
            let points = mesh.positions(of: face)
            let low = points.dropFirst().reduce(points[0], simd_min), high = points.dropFirst().reduce(points[0], simd_max)
            forEachCell(low, high) { cells[$0, default: []].append(face) }
        }
    }

    private func forEachCell(_ low: SIMD3<Float>, _ high: SIMD3<Float>, _ body: (SIMD3<Int32>) -> Void) {
        let a = SIMD3<Int32>(((low - 1e-3) / size).rounded(.down)), b = SIMD3<Int32>(((high + 1e-3) / size).rounded(.down))
        for x in a.x...b.x { for y in a.y...b.y { for z in a.z...b.z { body(SIMD3(x, y, z)) } } }
    }

    func faces(from start: SIMD3<Float>, to end: SIMD3<Float>) -> [Int] {
        guard size > 0 else { return all }
        let steps = (simd_abs(end - start) / size).sum()
        // Looking at every cell would take longer than looking at every face.
        guard steps < 40 else { return all }
        var result: Set<Int> = []
        forEachCell(simd_min(start, end), simd_max(start, end)) { cell in cells[cell].map { result.formUnion($0) } }
        return Array(result)
    }
}
