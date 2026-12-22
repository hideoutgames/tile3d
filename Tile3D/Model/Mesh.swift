import Foundation
import simd

/// A shared corner point. Moving it moves every face that uses it.
nonisolated struct Vertex: Sendable, Equatable {
    var position: SIMD3<Float>
    /// Bone ids that influence this vertex. Unused slots are -1.
    var bones = SIMD4<Int32>(repeating: -1)
    var weights = SIMD4<Float>.zero

    var isWeighted: Bool { weights.sum() > 0 }

    func weight(of bone: Int) -> Float {
        for slot in 0..<4 where bones[slot] == Int32(bone) { return weights[slot] }
        return 0
    }

    /// Sets one bone's weight and scales the others so that the total stays 1.
    mutating func setWeight(_ value: Float, of bone: Int) {
        let value = min(max(value, 0), 1)
        var pairs: [(bone: Int32, weight: Float)] = []
        for slot in 0..<4 where bones[slot] >= 0 && bones[slot] != Int32(bone) && weights[slot] > 0 {
            pairs.append((bones[slot], weights[slot]))
        }
        pairs.sort { $0.weight > $1.weight }
        let others = Array(pairs.prefix(3))
        let total = others.reduce(0) { $0 + $1.weight }
        bones = SIMD4(repeating: -1)
        weights = .zero
        var slot = 0
        if value > 0.001 {
            bones[0] = Int32(bone)
            weights[0] = total > 0 ? value : 1
            slot = 1
        }
        guard total > 0 else { return }
        for pair in others where pair.weight / total * (1 - value) > 0.001 {
            bones[slot] = pair.bone
            weights[slot] = pair.weight / total * (1 - value)
            slot += 1
        }
        normalizeWeights()
    }

    mutating func normalizeWeights() {
        let total = weights.sum()
        weights = total > 0 ? weights / total : .zero
    }

    mutating func removeBone(_ bone: Int) {
        for slot in 0..<4 where bones[slot] == Int32(bone) {
            bones[slot] = -1
            weights[slot] = 0
        }
        normalizeWeights()
    }
}

/// A textured quad or triangle with counterclockwise corners.
nonisolated struct Face: Sendable, Equatable {
    /// Vertex indices. The last one is -1 for a triangle.
    var corners: SIMD4<Int32>
    /// The bone that this tile follows as a whole, or -1 when each of its corners follows bones of its own.
    var bone: Int32 = -1
    /// Texture coordinates in sheet pixels, with the origin at the top left.
    var uv: SIMD8<Float>
    var sheet: UUID
    /// A color per corner that the texture is multiplied with, four bytes each. White changes nothing.
    var tints = Face.untinted

    static let untinted = SIMD16<UInt8>(repeating: 255)

    var isTinted: Bool { tints != Face.untinted }

    func tint(at corner: Int) -> RGBA {
        RGBA(r: tints[corner * 4], g: tints[corner * 4 + 1], b: tints[corner * 4 + 2], a: 255)
    }

    mutating func setTint(_ value: RGBA, at corner: Int) {
        tints[corner * 4] = value.r
        tints[corner * 4 + 1] = value.g
        tints[corner * 4 + 2] = value.b
    }

    var count: Int { corners.w < 0 ? 3 : 4 }

    subscript(corner: Int) -> Int {
        get { Int(corners[corner]) }
        set { corners[corner] = Int32(newValue) }
    }

    func uv(at corner: Int) -> SIMD2<Float> { SIMD2(uv[corner * 2], uv[corner * 2 + 1]) }

    mutating func setUV(_ value: SIMD2<Float>, at corner: Int) {
        uv[corner * 2] = value.x
        uv[corner * 2 + 1] = value.y
    }

    var indices: [Int] { (0..<count).map { self[$0] } }

    var edges: [Edge] {
        let count = count
        return (0..<count).map { Edge(self[$0], self[($0 + 1) % count]) }
    }

    /// Corner numbers of the triangles that make up this face.
    var triangles: [(Int, Int, Int)] { count == 3 ? [(0, 1, 2)] : [(0, 1, 2), (0, 2, 3)] }

    /// The sheet area this face shows.
    var uvBounds: (min: SIMD2<Float>, max: SIMD2<Float>) {
        var low = uv(at: 0), high = low
        for corner in 1..<count {
            low = simd_min(low, uv(at: corner))
            high = simd_max(high, uv(at: corner))
        }
        return (low, high)
    }

    mutating func reverse() {
        let last = count - 1
        let old = self
        for corner in 0...last {
            self[corner] = old[last - corner]
            setUV(old.uv(at: last - corner), at: corner)
            setTint(old.tint(at: last - corner), at: corner)
        }
    }
}

/// An undirected edge between two vertices.
nonisolated struct Edge: Hashable, Sendable {
    let a: Int
    let b: Int

    init(_ first: Int, _ second: Int) {
        a = min(first, second)
        b = max(first, second)
    }
}

nonisolated struct Mesh: Sendable {
    private(set) var vertices: [Vertex] = []
    private(set) var faces: [Face] = []
    private(set) var revision = Revision()

    static let weldDistance: Float = 1e-3

    init() {}

    init(vertices: [Vertex], faces: [Face]) {
        self.vertices = vertices
        self.faces = faces
    }

    var isEmpty: Bool { faces.isEmpty }
    var triangleCount: Int { faces.reduce(0) { $0 + $1.count - 2 } }

    // MARK: Reading

    func position(_ index: Int) -> SIMD3<Float> { vertices[index].position }

    func positions(of face: Int) -> [SIMD3<Float>] { faces[face].indices.map { vertices[$0].position } }

    func center(of face: Int) -> SIMD3<Float> {
        let points = positions(of: face)
        return points.reduce(.zero, +) / Float(points.count)
    }

    func normal(of face: Int) -> SIMD3<Float> {
        let points = positions(of: face)
        let normal = points.count == 4
            ? cross(points[2] - points[0], points[3] - points[1])
            : cross(points[1] - points[0], points[2] - points[0])
        return normal.normalizedOrZero
    }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard var low = vertices.first?.position else { return nil }
        var high = low
        for vertex in vertices {
            low = simd_min(low, vertex.position)
            high = simd_max(high, vertex.position)
        }
        return (low, high)
    }

    /// Every edge once. Sorting numbers is much faster than hashing thousands of edges.
    var uniqueEdges: [Edge] {
        var keys: [UInt64] = []
        keys.reserveCapacity(faces.count * 4)
        for face in faces {
            let count = face.count
            for corner in 0..<count {
                let a = UInt64(face.corners[corner]), b = UInt64(face.corners[(corner + 1) % count])
                keys.append(min(a, b) << 32 | max(a, b))
            }
        }
        keys.sort()
        var result: [Edge] = []
        result.reserveCapacity(keys.count / 2)
        var last = UInt64.max
        for key in keys where key != last {
            result.append(Edge(Int(key >> 32), Int(key & 0xFFFF_FFFF)))
            last = key
        }
        return result
    }

    func vertices(of faces: some Sequence<Int>) -> Set<Int> {
        var result: Set<Int> = []
        for face in faces where self.faces.indices.contains(face) { result.formUnion(self.faces[face].indices) }
        return result
    }

    /// The closest face that a ray hits.
    func hit(_ ray: Ray) -> (face: Int, distance: Float)? {
        var best: (face: Int, distance: Float)?
        for (index, face) in faces.enumerated() {
            let a = vertices[face[0]].position, b = vertices[face[1]].position, c = vertices[face[2]].position
            var distance = ray.distance(toTriangle: a, b, c)
            if distance == nil, face.count == 4 {
                distance = ray.distance(toTriangle: a, c, vertices[face[3]].position)
            }
            if let distance, distance < best?.distance ?? .infinity { best = (index, distance) }
        }
        return best
    }

    /// Faces that share a vertex, directly or through other faces.
    func connected(to start: Int) -> Set<Int> {
        var byVertex: [Int: [Int]] = [:]
        for (index, face) in faces.enumerated() {
            for vertex in face.indices { byVertex[vertex, default: []].append(index) }
        }
        var result: Set<Int> = [start]
        var queue = [start]
        while let face = queue.popLast() {
            for vertex in faces[face].indices {
                for next in byVertex[vertex] ?? [] where result.insert(next).inserted { queue.append(next) }
            }
        }
        return result
    }

    func vertex(at position: SIMD3<Float>) -> Int? {
        let limit = Self.weldDistance * Self.weldDistance
        return vertices.firstIndex { distance_squared($0.position, position) < limit }
    }

    /// The face that uses exactly these vertices, in any order.
    func face(using corners: Set<Int>) -> Int? {
        faces.firstIndex { face in
            face.count == corners.count && face.indices.allSatisfy { corners.contains($0) }
        }
    }

    // MARK: Building

    private mutating func changed() { revision = Revision() }

    private mutating func weldedVertex(at position: SIMD3<Float>) -> Int {
        if let existing = vertex(at: position) { return existing }
        vertices.append(Vertex(position: position))
        return vertices.count - 1
    }

    private func isUsable(_ corners: [Int]) -> Bool { Set(corners).count == corners.count && corners.count >= 3 }

    /// Adds a face, or replaces the face already at the same place.
    @discardableResult
    mutating func setFace(_ points: [SIMD3<Float>], uv: [SIMD2<Float>], sheet: UUID) -> Int? {
        let corners = points.map { weldedVertex(at: $0) }
        guard isUsable(corners) else { return nil }
        var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: sheet)
        for (slot, corner) in corners.enumerated() {
            face[slot] = corner
            face.setUV(uv[slot], at: slot)
        }
        changed()
        if let existing = self.face(using: Set(corners)) {
            faces[existing] = face
            return existing
        }
        faces.append(face)
        return faces.count - 1
    }

    /// Adds the six sides of a block. Sides that touch an existing face cancel out, so nothing is hidden inside.
    mutating func addBlock(at corner: SIMD3<Float>, size: Float, uv: (BlockSide) -> [SIMD2<Float>], sheet: UUID) {
        var covered: [Int] = []
        for side in BlockSide.allCases {
            let points = side.corners.map { corner + $0 * size }
            let existing = points.compactMap { vertex(at: $0) }
            if existing.count == 4, let match = face(using: Set(existing)) {
                covered.append(match)
            } else {
                setFace(points, uv: uv(side), sheet: sheet)
            }
        }
        removeFaces(Set(covered))
    }

    mutating func update(face index: Int, _ change: (inout Face) -> Void) {
        guard faces.indices.contains(index) else { return }
        change(&faces[index])
        changed()
    }

    mutating func removeFaces(_ removed: Set<Int>) {
        guard !removed.isEmpty else { return }
        faces = faces.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
        removeUnusedVertices()
    }

    mutating func removeVertices(_ removed: Set<Int>) {
        let affected = faces.indices.filter { faces[$0].indices.contains { removed.contains($0) } }
        removeFaces(Set(affected))
    }

    private mutating func removeUnusedVertices() {
        var map = [Int](repeating: -1, count: vertices.count)
        var kept: [Vertex] = []
        for index in faces.indices {
            for corner in 0..<faces[index].count {
                let old = faces[index][corner]
                if map[old] < 0 {
                    map[old] = kept.count
                    kept.append(vertices[old])
                }
                faces[index][corner] = map[old]
            }
        }
        vertices = kept
        changed()
    }

    // MARK: Editing

    mutating func setPosition(_ position: SIMD3<Float>, of index: Int) {
        vertices[index].position = position
        changed()
    }

    mutating func updateVertices(_ indices: some Sequence<Int>, _ change: (Int, inout Vertex) -> Void) {
        for index in indices where vertices.indices.contains(index) { change(index, &vertices[index]) }
        changed()
    }

    mutating func append(_ other: Mesh) {
        let offset = Int32(vertices.count)
        vertices += other.vertices
        faces += other.faces.map { face in
            var face = face
            for corner in 0..<face.count { face.corners[corner] += offset }
            return face
        }
        changed()
    }

    /// Changes every face in one go.
    mutating func updateFaces(_ change: (Int, inout Face) -> Void) {
        for index in faces.indices { change(index, &faces[index]) }
        changed()
    }

    /// A copy of some faces with their own vertices.
    func extracting(_ selected: some Sequence<Int>) -> Mesh {
        var result = Mesh(vertices: vertices, faces: Set(selected).sorted().filter(faces.indices.contains).map { faces[$0] })
        result.removeUnusedVertices()
        return result
    }

    /// Merges vertices at the same place and drops faces that collapse. A quad that loses one side becomes a triangle.
    /// Returns where each old vertex ended up, and where each old face ended up.
    @discardableResult
    mutating func weld() -> (vertices: [Int], faces: [Int?]) {
        var target = Array(vertices.indices)
        var seen: [SIMD3<Int32>: Int] = [:]
        for index in vertices.indices {
            let key = SIMD3<Int32>((vertices[index].position / Self.weldDistance).rounded(.toNearestOrAwayFromZero))
            if let first = seen[key] { target[index] = first } else { seen[key] = index }
        }
        var faceMap = [Int?](repeating: nil, count: faces.count)
        var result: [Face] = []
        for (index, face) in faces.enumerated() {
            var corners: [(vertex: Int, uv: SIMD2<Float>, tint: RGBA)] = []
            for corner in 0..<face.count {
                let vertex = target[face[corner]]
                if corners.last?.vertex != vertex { corners.append((vertex, face.uv(at: corner), face.tint(at: corner))) }
            }
            if corners.count > 1, corners.first?.vertex == corners.last?.vertex { corners.removeLast() }
            guard isUsable(corners.map(\.vertex)) else { continue }
            var welded = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: face.sheet)
            for (slot, corner) in corners.enumerated() {
                welded[slot] = corner.vertex
                welded.setUV(corner.uv, at: slot)
                welded.setTint(corner.tint, at: slot)
            }
            welded.bone = face.bone
            faceMap[index] = result.count
            result.append(welded)
        }
        faces = result
        // Renumber the same way removeUnusedVertices does, and report the final places.
        var order = [Int](repeating: -1, count: vertices.count)
        var next = 0
        for face in faces {
            for vertex in face.indices where order[vertex] < 0 {
                order[vertex] = next
                next += 1
            }
        }
        removeUnusedVertices()
        return (target.map { order[$0] }, faceMap)
    }

    mutating func flip(_ selected: Set<Int>) {
        for index in selected where faces.indices.contains(index) { faces[index].reverse() }
        changed()
    }

    /// Pulls faces outward and builds the sides between the old and new place. Face numbers stay the same.
    mutating func extrude(_ selected: Set<Int>, by offset: SIMD3<Float>) {
        struct Directed: Hashable { let from: Int, to: Int }
        var directed: [Directed: Int] = [:]
        for index in selected {
            let face = faces[index]
            for corner in 0..<face.count {
                directed[Directed(from: face[corner], to: face[(corner + 1) % face.count])] = index
            }
        }
        var lifted: [Int: Int] = [:]
        for vertex in vertices(of: selected).sorted() {
            var copy = vertices[vertex]
            copy.position += offset
            lifted[vertex] = vertices.count
            vertices.append(copy)
        }
        for (edge, owner) in directed.sorted(by: { ($0.value, $0.key.from) < ($1.value, $1.key.from) })
        where directed[Directed(from: edge.to, to: edge.from)] == nil {
            let area = faces[owner].uvBounds
            faces.append(Face(
                corners: SIMD4(Int32(edge.from), Int32(edge.to), Int32(lifted[edge.to]!), Int32(lifted[edge.from]!)),
                uv: .zero, sheet: faces[owner].sheet))
            fitTexture(of: faces.count - 1, to: area)
        }
        for index in selected {
            for corner in 0..<faces[index].count { faces[index][corner] = lifted[faces[index][corner]]! }
        }
        // Weld keeps face order, but reused places could merge. Only tidy up unused points here.
        removeUnusedVertices()
    }

    /// Grows a new face from every edge, continuing the surface it belongs to. Returns the new outer edges.
    mutating func extrude(_ edges: Set<Edge>, by offset: SIMD3<Float>?) -> Set<Edge> {
        var lifted: [Int: Int] = [:]
        var added: [(Int, Int)] = []
        var offsets: [Int: SIMD3<Float>] = [:]
        var plans: [(from: Int, to: Int, owner: Int)] = []
        for edge in edges {
            guard let owner = faces.firstIndex(where: { $0.edges.contains(edge) }) else { continue }
            let face = faces[owner]
            guard let corner = (0..<face.count).first(where: { Edge(face[$0], face[($0 + 1) % face.count]) == edge }) else { continue }
            let from = face[corner], to = face[(corner + 1) % face.count]
            let along = (position(to) - position(from)).normalizedOrZero
            let outward = offset ?? cross(along, normal(of: owner)).normalizedOrZero
            for vertex in [from, to] where offsets[vertex] == nil || dot(offsets[vertex]!, outward) < 0.99 {
                offsets[vertex] = (offsets[vertex] ?? .zero) + outward
            }
            plans.append((from, to, owner))
        }
        for plan in plans {
            for vertex in [plan.from, plan.to] where lifted[vertex] == nil {
                var copy = vertices[vertex]
                copy.position += offsets[vertex]!
                lifted[vertex] = vertices.count
                vertices.append(copy)
            }
            let area = faces[plan.owner].uvBounds
            faces.append(Face(
                corners: SIMD4(Int32(plan.to), Int32(plan.from), Int32(lifted[plan.from]!), Int32(lifted[plan.to]!)),
                uv: .zero, sheet: faces[plan.owner].sheet))
            fitTexture(of: faces.count - 1, to: area)
            added.append((lifted[plan.from]!, lifted[plan.to]!))
        }
        changed()
        return Set(added.map { Edge($0.0, $0.1) })
    }

    // MARK: Texture

    /// The directions on a face that a viewer would call right and up.
    static func surfaceAxes(normal: SIMD3<Float>) -> (right: SIMD3<Float>, up: SIMD3<Float>) {
        let reference: SIMD3<Float> = abs(normal.y) > 0.9 ? SIMD3(0, 0, normal.y > 0 ? -1 : 1) : .up
        let right = cross(reference, normal).normalizedOrZero
        return (right, cross(normal, right))
    }

    /// Fits a sheet area onto a face so that it reads upright.
    mutating func setTexture(of index: Int, sheet: UUID, mapping: (SIMD2<Float>) -> SIMD2<Float>) {
        let axes = Self.surfaceAxes(normal: normal(of: index))
        let points = positions(of: index).map { SIMD2(dot($0, axes.right), dot($0, axes.up)) }
        let low = points.dropFirst().reduce(points[0], simd_min), high = points.dropFirst().reduce(points[0], simd_max)
        let size = simd_max(high - low, SIMD2(repeating: 1e-5))
        update(face: index) { face in
            face.sheet = sheet
            for corner in 0..<face.count { face.setUV(mapping((points[corner] - low) / size), at: corner) }
        }
    }

    private mutating func fitTexture(of index: Int, to area: (min: SIMD2<Float>, max: SIMD2<Float>)) {
        let size = area.max - area.min
        setTexture(of: index, sheet: faces[index].sheet) {
            SIMD2(area.min.x + $0.x * size.x, area.max.y - $0.y * size.y)
        }
    }

    /// Moves the texture one corner around, which turns it a quarter for quads.
    mutating func turnTexture(of selected: Set<Int>) {
        for index in selected where faces.indices.contains(index) {
            let old = faces[index]
            for corner in 0..<old.count { faces[index].setUV(old.uv(at: (corner + 1) % old.count), at: corner) }
        }
        changed()
    }
}

nonisolated enum BlockSide: CaseIterable, Sendable {
    case top, bottom, front, back, right, left

    /// Counterclockwise corners of a unit cube side, starting bottom left as seen from outside.
    var corners: [SIMD3<Float>] {
        switch self {
        case .top: [SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        case .bottom: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(0, 0, 1)]
        case .front: [SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)]
        case .back: [SIMD3(1, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)]
        case .right: [SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)]
        case .left: [SIMD3(0, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(0, 1, 0)]
        }
    }
}

// MARK: Storage

nonisolated extension Mesh: Codable {
    private enum CodingKeys: String, CodingKey { case positions, bones, weights, corners, faceBones, uvs, tints, sheets, sheetIndices }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let positions = [Float](bytes: try container.decode(Data.self, forKey: .positions))
        let bones = [SIMD4<Int32>](bytes: try container.decodeIfPresent(Data.self, forKey: .bones) ?? Data())
        let weights = [SIMD4<Float>](bytes: try container.decodeIfPresent(Data.self, forKey: .weights) ?? Data())
        let corners = [SIMD4<Int32>](bytes: try container.decode(Data.self, forKey: .corners))
        let uvs = [SIMD8<Float>](bytes: try container.decode(Data.self, forKey: .uvs))
        let tints = [SIMD16<UInt8>](bytes: try container.decodeIfPresent(Data.self, forKey: .tints) ?? Data())
        let faceBones = [Int32](bytes: try container.decodeIfPresent(Data.self, forKey: .faceBones) ?? Data())
        let sheets = try container.decode([UUID].self, forKey: .sheets)
        let sheetIndices = [Int32](bytes: try container.decode(Data.self, forKey: .sheetIndices))
        let count = positions.count / 3
        vertices = (0..<count).map { index in
            var vertex = Vertex(position: SIMD3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]))
            if bones.count == count, weights.count == count {
                vertex.bones = bones[index]
                vertex.weights = weights[index]
            }
            return vertex
        }
        guard uvs.count == corners.count, sheetIndices.count == corners.count else {
            throw DecodingError.dataCorruptedError(forKey: .corners, in: container, debugDescription: "Face data does not match")
        }
        faces = corners.indices.compactMap { index in
            var face = Face(corners: corners[index], uv: uvs[index], sheet: sheets[Int(sheetIndices[index])])
            if tints.count == corners.count { face.tints = tints[index] }
            if faceBones.count == corners.count { face.bone = faceBones[index] }
            return face.indices.allSatisfy { $0 >= 0 && $0 < count } ? face : nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(vertices.flatMap { [$0.position.x, $0.position.y, $0.position.z] }.bytes, forKey: .positions)
        if vertices.contains(where: \.isWeighted) {
            try container.encode(vertices.map(\.bones).bytes, forKey: .bones)
            try container.encode(vertices.map(\.weights).bytes, forKey: .weights)
        }
        try container.encode(faces.map(\.corners).bytes, forKey: .corners)
        try container.encode(faces.map(\.uv).bytes, forKey: .uvs)
        if faces.contains(where: \.isTinted) { try container.encode(faces.map(\.tints).bytes, forKey: .tints) }
        if faces.contains(where: { $0.bone >= 0 }) { try container.encode(faces.map(\.bone).bytes, forKey: .faceBones) }
        var sheets: [UUID] = []
        var lookup: [UUID: Int32] = [:]
        let indices = faces.map { face -> Int32 in
            if let known = lookup[face.sheet] { return known }
            let index = Int32(sheets.count)
            sheets.append(face.sheet)
            lookup[face.sheet] = index
            return index
        }
        try container.encode(sheets, forKey: .sheets)
        try container.encode(indices.bytes, forKey: .sheetIndices)
    }
}
