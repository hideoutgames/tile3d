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
    /// Whether it goes over into the smooth tiles around it, instead of having edges that catch the light.
    var isSmooth = false
    /// Sides that only divide a tile for its modifiers, one bit for each. The canvas draws no line there. Tiles that are saved have none.
    var innerSides: UInt8 = 0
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

    /// How many pixels it shows.
    var shownArea: Float { abs((0..<count).reduce(0) { $0 + cross(uv(at: $1), uv(at: ($1 + 1) % count)).z }) / 2 }

    /// Turns the face over. The first corner stays, so that uneven quads keep the line between their two triangles.
    mutating func reverse() {
        let old = self, count = count
        for corner in 1..<count {
            self[corner] = old[count - corner]
            setUV(old.uv(at: count - corner), at: corner)
            setTint(old.tint(at: count - corner), at: corner)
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

    /// An earlier state, together with the number that everything prepared for it is filed under.
    init(vertices: [Vertex], faces: [Face], revision: Revision) {
        (self.vertices, self.faces, self.revision) = (vertices, faces, revision)
    }

    /// Direct access for operations that change a lot at once.
    mutating func edit(_ body: (inout [Vertex], inout [Face]) -> Void) {
        body(&vertices, &faces)
        changed()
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

    /// Where the smooth tiles around every point look together. Empty without any smooth tiles.
    ///
    /// The shorter the sides of a tile are, the more it counts. When all points lie on a ball, this finds the way to its middle exactly, however
    /// large or small the tiles between them are.
    var smoothNormals: [SIMD3<Float>] {
        guard faces.contains(where: \.isSmooth) else { return [] }
        var result = [SIMD3<Float>](repeating: .zero, count: vertices.count)
        for face in faces where face.isSmooth {
            let count = face.count
            for corner in 0..<count {
                let place = vertices[face[corner]].position, next = vertices[face[(corner + 1) % count]].position - place, last = vertices[face[(corner + count - 1) % count]].position - place
                let size = simd_length_squared(next) * simd_length_squared(last)
                if size > 0 { result[face[corner]] += cross(next, last) / size }
            }
        }
        return result.map(\.normalizedOrZero)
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

    func bounds(of points: some Sequence<Int>) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var result: (min: SIMD3<Float>, max: SIMD3<Float>)?
        for point in points {
            let place = vertices[point].position
            result = (simd_min(result?.min ?? place, place), simd_max(result?.max ?? place, place))
        }
        return result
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

    /// The closest face that a ray hits, or the one that shows where several are in the same place. Looks at every face, which takes less time than
    /// keeping a search tree up to date.
    func hit(_ ray: Ray) -> TileHit? {
        var best: TileHit?
        vertices.withUnsafeBufferPointer { vertices in
            faces.withUnsafeBufferPointer { faces in
                for index in faces.indices {
                    let corners = faces[index].corners
                    let hit = ray.hit(
                        index, vertices[Int(corners.x)].position, vertices[Int(corners.y)].position, vertices[Int(corners.z)].position,
                        corners.w < 0 ? nil : vertices[Int(corners.w)].position)
                    if let hit, hit.shows(over: best) { best = hit }
                }
            }
        }
        return best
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
            (face.bone, face.isSmooth) = (faces[existing].bone, faces[existing].isSmooth)
            faces[existing] = face
            return existing
        }
        faces.append(face)
        return faces.count - 1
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

    /// Tells where each vertex has gone, or -1 for those that nobody uses.
    @discardableResult
    mutating func removeUnusedVertices() -> [Int] {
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
        return map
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
    ///
    /// Parts that stay apart do not become one when they only touch each other. With some points given, everything at their places is joined,
    /// and all others stay the way they are. `excluded` never take part.
    @discardableResult
    mutating func weld(keepsPartsApart: Bool = false, only touched: Set<Int>? = nil, without excluded: Set<Int> = []) -> (vertices: [Int], faces: [Int?]) {
        var target = Array(vertices.indices)
        let parts = keepsPartsApart ? partNumbers : []
        let places = touched.map { touched in
            var places = PointIndex(capacity: touched.count)
            for index in touched where vertices.indices.contains(index) { places.insert(index, at: vertices[index].position) }
            return places
        }
        var seen: [Int: PointIndex] = keepsPartsApart ? [:] : [0: PointIndex(capacity: vertices.count)]
        for index in vertices.indices where excluded.isEmpty || !excluded.contains(index) {
            let part = keepsPartsApart ? parts[index] : 0
            if let first = seen[part]?.find(vertices[index].position), places.map({ $0.find(vertices[index].position) != nil }) ?? true {
                target[index] = first
            } else {
                seen[part, default: PointIndex()].insert(index, at: vertices[index].position)
            }
        }
        return join(target)
    }

    /// Lets every vertex give way to another one or to itself, and drops faces that collapse. Returns the same as `weld`.
    mutating func join(_ target: [Int]) -> (vertices: [Int], faces: [Int?]) {
        var faceMap = [Int?](repeating: nil, count: faces.count)
        var result: [Face] = []
        for (index, face) in faces.enumerated() {
            var corners: [FaceCorner] = []
            /// What the picture could show at a corner that two others came together in.
            var other: (slot: Int, corner: FaceCorner)?
            for corner in 0..<face.count {
                var next = face.corner(corner)
                next.vertex = target[next.vertex]
                if corners.last?.vertex != next.vertex { corners.append(next) } else { other = (corners.count - 1, next) }
            }
            if corners.count > 1, corners.first?.vertex == corners.last?.vertex { other = (0, corners.removeLast()) }
            guard isUsable(corners.map(\.vertex)) else { continue }
            if corners.count == 3, let other {
                func strain(_ corner: FaceCorner) -> Float {
                    var corners = corners
                    corners[other.slot] = corner
                    return Self.strain(corners.map { vertices[$0.vertex].position }, corners.map(\.uv))
                }
                // The one that bends the picture less, or the middle when both are as good.
                let first = strain(corners[other.slot]), second = strain(other.corner)
                if abs(first - second) < max(first, second) * 0.001 {
                    corners[other.slot] = .mix(corners[other.slot], other.corner, 0.5)
                } else if second < first {
                    corners[other.slot] = other.corner
                }
            }
            var welded = Face(corners, sheet: face.sheet)
            (welded.bone, welded.isSmooth) = (face.bone, face.isSmooth)
            faceMap[index] = result.count
            result.append(welded)
        }
        faces = result
        let places = removeUnusedVertices()
        return (target.map { places[$0] }, faceMap)
    }

    mutating func flip(_ selected: Set<Int>) {
        for index in selected where faces.indices.contains(index) { faces[index].reverse() }
        changed()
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

    mutating func fitTexture(of index: Int, to area: (min: SIMD2<Float>, max: SIMD2<Float>)) {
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

// MARK: Storage

nonisolated extension Mesh: Codable {
    init(from decoder: Decoder) throws {
        vertices = try StoredVertices(from: decoder).vertices
        let count = vertices.count
        faces = try StoredFaces(from: decoder).faces.filter { $0.indices.allSatisfy { $0 >= 0 && $0 < count } }
    }

    func encode(to encoder: Encoder) throws {
        // Both write into the same place.
        try StoredVertices(vertices).encode(to: encoder)
        try StoredFaces(faces).encode(to: encoder)
    }

    /// Whether every corner belongs to a point that is there.
    var isSound: Bool {
        let count = Int32(vertices.count)
        return faces.withUnsafeBufferPointer { faces in
            faces.allSatisfy { face in
                let corners = face.corners
                return corners.x >= 0 && corners.y >= 0 && corners.z >= 0 && corners.x < count && corners.y < count && corners.z < count && corners.w < count
            }
        }
    }
}

/// Points as plain numbers, the way they are saved.
nonisolated struct StoredVertices: Codable, Sendable {
    private var positions: Data
    private var bones: Data?
    private var weights: Data?

    init(_ vertices: [Vertex]) {
        positions = vertices.flatMap { [$0.position.x, $0.position.y, $0.position.z] }.bytes
        guard vertices.contains(where: \.isWeighted) else { return }
        (bones, weights) = (vertices.map(\.bones).bytes, vertices.map(\.weights).bytes)
    }

    var vertices: [Vertex] {
        let places = [Float](bytes: positions), count = places.count / 3
        let bones = [SIMD4<Int32>](bytes: bones ?? Data()), weights = [SIMD4<Float>](bytes: weights ?? Data())
        return (0..<count).map { index in
            var vertex = Vertex(position: SIMD3(places[index * 3], places[index * 3 + 1], places[index * 3 + 2]))
            if bones.count == count, weights.count == count { (vertex.bones, vertex.weights) = (bones[index], weights[index]) }
            return vertex
        }
    }
}

/// Faces as plain numbers, the way they are saved.
nonisolated struct StoredFaces: Codable, Sendable {
    private var corners: Data
    private var uvs: Data
    private var tints: Data?
    private var faceBones: Data?
    /// A 1 for every smooth face, and a 0 for the others.
    private var smooth: Data?
    /// Every sheet once, and which of them each face shows.
    private var sheets: [UUID]
    private var sheetIndices: Data

    init(_ faces: [Face]) {
        (corners, uvs) = (faces.map(\.corners).bytes, faces.map(\.uv).bytes)
        if faces.contains(where: \.isTinted) { tints = faces.map(\.tints).bytes }
        if faces.contains(where: { $0.bone >= 0 }) { faceBones = faces.map(\.bone).bytes }
        if faces.contains(where: \.isSmooth) { smooth = Data(faces.map { $0.isSmooth ? 1 : 0 }) }
        var sheets: [UUID] = [], lookup: [UUID: Int32] = [:]
        sheetIndices = faces.map { face -> Int32 in
            if let known = lookup[face.sheet] { return known }
            let index = Int32(sheets.count)
            sheets.append(face.sheet)
            lookup[face.sheet] = index
            return index
        }.bytes
        self.sheets = sheets
    }

    var faces: [Face] {
        get throws {
            let corners = [SIMD4<Int32>](bytes: corners), uvs = [SIMD8<Float>](bytes: uvs), indices = [Int32](bytes: sheetIndices)
            let tints = [SIMD16<UInt8>](bytes: tints ?? Data()), bones = [Int32](bytes: faceBones ?? Data()), smooth = [UInt8](smooth ?? Data())
            guard uvs.count == corners.count, indices.count == corners.count, indices.allSatisfy({ sheets.indices.contains(Int($0)) }) else { throw CocoaError(.fileReadCorruptFile) }
            return corners.indices.map { index in
                var face = Face(corners: corners[index], uv: uvs[index], sheet: sheets[Int(indices[index])])
                if tints.count == corners.count { face.tints = tints[index] }
                if bones.count == corners.count { face.bone = bones[index] }
                if smooth.count == corners.count { face.isSmooth = smooth[index] != 0 }
                return face
            }
        }
    }
}
