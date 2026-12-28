import Foundation
import simd

/// Finds points by their place without looking at all of them.
nonisolated struct PointIndex {
    private let reach: Float
    private let cell: Float
    private var first: [SIMD3<Int32>: Int32] = [:]
    /// The next point in the same cell, by entry.
    private var entries: [(point: Int32, next: Int32, position: SIMD3<Float>)] = []

    /// Points that are closer than `reach` count as being in the same place.
    init(capacity: Int = 0, reach: Float = Mesh.weldDistance) {
        (self.reach, cell) = (reach, max(reach, 0.02))
        first.reserveCapacity(capacity)
        entries.reserveCapacity(capacity)
    }

    mutating func insert(_ point: Int, at position: SIMD3<Float>) {
        let key = SIMD3<Int32>((position / cell).rounded(.down))
        entries.append((Int32(point), first[key] ?? -1, position))
        first[key] = Int32(entries.count - 1)
    }

    /// Goes through all points in the same place until one of them is good enough. Looks across the borders of cells.
    @inline(__always)
    private func visit(_ position: SIMD3<Float>, _ isEnough: (_ entry: Int32, _ gap: Float) -> Bool) {
        let low = SIMD3<Int32>(((position - reach) / cell).rounded(.down)), high = SIMD3<Int32>(((position + reach) / cell).rounded(.down)), limit = reach * reach
        for x in low.x...high.x {
            for y in low.y...high.y {
                for z in low.z...high.z {
                    var entry = first[SIMD3(x, y, z)] ?? -1
                    while entry >= 0 {
                        let candidate = entries[Int(entry)], gap = distance_squared(candidate.position, position)
                        if gap < limit, isEnough(entry, gap) { return }
                        entry = candidate.next
                    }
                }
            }
        }
    }

    /// The point at a place, as exact as welding needs it.
    func find(_ position: SIMD3<Float>) -> Int? {
        var result: Int?
        visit(position) { entry, _ in
            result = Int(entries[Int(entry)].point)
            return true
        }
        return result
    }

    /// The closest of all points at a place that pass a test. Of several that are equally close it is the one that came first.
    func closest(to position: SIMD3<Float>, where condition: (Int) -> Bool) -> Int? {
        var best: (entry: Int32, gap: Float)?
        visit(position) { entry, gap in
            let isBetter = best.map { abs(gap - $0.gap) < 1e-6 ? entry < $0.entry : gap < $0.gap } ?? true
            if isBetter, condition(Int(entries[Int(entry)].point)) { best = (entry, gap) }
            return false
        }
        return best.map { Int(entries[Int($0.entry)].point) }
    }
}

/// Adds faces to a mesh. Shares corners with what is there and notices faces at the same place.
///
/// Getting ready takes a while in large models, so a drag prepares one builder and starts every step with a copy of it.
nonisolated struct MeshBuilder {
    private(set) var vertices: [Vertex]
    private(set) var faces: [Face]
    private var points: PointIndex
    private var places: [SIMD4<Int32>: Int32]
    /// Faces that are gone, but still have their number.
    private var dropped: Set<Int> = []
    /// Which faces nobody can see right now. New ones do not care about them, and only take their place. Empty when nothing is hidden.
    private var isHidden: [Bool]
    private var hiddenPlaces: [SIMD4<Int32>: Int32] = [:]

    init(_ mesh: Mesh = Mesh(), without excluded: Set<Int> = [], hiding isHidden: [Bool] = []) {
        vertices = mesh.vertices
        faces = excluded.isEmpty ? mesh.faces : mesh.faces.indices.filter { !excluded.contains($0) }.map { mesh.faces[$0] }
        points = PointIndex(capacity: vertices.count)
        places = Dictionary(minimumCapacity: faces.count)
        self.isHidden = isHidden
        for (index, vertex) in vertices.enumerated() { points.insert(index, at: vertex.position) }
        for (index, face) in faces.enumerated() {
            if hides(index) { hiddenPlaces[Self.place(of: face)] = Int32(index) } else { places[Self.place(of: face)] = Int32(index) }
        }
    }

    func hides(_ face: Int) -> Bool { !isHidden.isEmpty && isHidden[face] }

    /// The same for all faces with the same corners, no matter where they start or which way they turn.
    static func place(of face: Face) -> SIMD4<Int32> {
        var c = face.corners
        if c.x > c.y { (c.x, c.y) = (c.y, c.x) }
        if c.z > c.w { (c.z, c.w) = (c.w, c.z) }
        if c.x > c.z { (c.x, c.z) = (c.z, c.x) }
        if c.y > c.w { (c.y, c.w) = (c.w, c.y) }
        if c.y > c.z { (c.y, c.z) = (c.z, c.y) }
        return c
    }

    // MARK: Reading

    func vertex(at position: SIMD3<Float>) -> Int? { points.find(position) }

    /// The face with exactly these corners, in any order.
    func face(at corners: [SIMD3<Float>]) -> Int? {
        var place = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: Self.nowhere)
        for (slot, corner) in corners.enumerated() {
            guard let vertex = points.find(corner) else { return nil }
            place[slot] = vertex
        }
        return places[Self.place(of: place)].map(Int.init)
    }

    private static let nowhere = UUID()

    func normal(of face: Face) -> SIMD3<Float> {
        let a = vertices[face[0]].position, b = vertices[face[1]].position, c = vertices[face[2]].position
        return (face.count == 4 ? cross(c - a, vertices[face[3]].position - b) : cross(b - a, c - a)).normalizedOrZero
    }

    // MARK: Adding

    enum Meeting {
        /// The new face takes the place of the old one.
        case replace
        /// Faces that look at each other vanish, because they would be hidden inside.
        case join
    }

    /// The number of a vertex at the same place, or of a new one.
    mutating func add(_ vertex: Vertex) -> Int {
        if let known = points.find(vertex.position) { return known }
        vertices.append(vertex)
        points.insert(vertices.count - 1, at: vertex.position)
        return vertices.count - 1
    }

    /// Adds a face whose corners are already vertices here. Returns its number, or nil if nothing is left of it.
    @discardableResult
    mutating func add(_ face: Face, meeting: Meeting = .replace) -> Int? {
        let c = face.corners
        guard c.x != c.y, c.y != c.z, c.z != c.x, c.w < 0 || c.w != c.x && c.w != c.y && c.w != c.z else { return nil }
        let place = Self.place(of: face)
        if let known = places[place].map(Int.init) {
            if meeting == .join, dot(normal(of: faces[known]), normal(of: face)) < 0 {
                drop(known)
                return nil
            }
            // A new picture on an old tile leaves it with its bone, and as smooth as it was.
            var face = face
            if face.bone < 0 { face.bone = faces[known].bone }
            if faces[known].isSmooth { face.isSmooth = true }
            faces[known] = face
            return known
        }
        if let hidden = hiddenPlaces[place].map(Int.init), meeting == .replace || dot(normal(of: faces[hidden]), normal(of: face)) > 0 {
            var face = face
            if face.bone < 0 { face.bone = faces[hidden].bone }
            if faces[hidden].isSmooth { face.isSmooth = true }
            (faces[hidden], isHidden[hidden], hiddenPlaces[place], places[place]) = (face, false, nil, Int32(hidden))
            return hidden
        }
        faces.append(face)
        if !isHidden.isEmpty { isHidden.append(false) }
        places[place] = Int32(faces.count - 1)
        return faces.count - 1
    }

    @discardableResult
    mutating func add(_ corners: [SIMD3<Float>], uv: [SIMD2<Float>], sheet: UUID, meeting: Meeting = .replace) -> Int? {
        var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: sheet)
        for (slot, corner) in corners.enumerated() {
            face[slot] = add(Vertex(position: corner))
            face.setUV(uv[slot], at: slot)
        }
        return add(face, meeting: meeting)
    }

    /// Adds another mesh the way a block is added.
    mutating func join(_ other: Mesh) {
        let map = other.vertices.map { add($0) }
        for var face in other.faces {
            for corner in 0..<face.count { face[corner] = map[face[corner]] }
            add(face, meeting: .join)
        }
    }

    /// Adds another mesh that shares nothing with what is there, even where both touch.
    mutating func place(_ other: Mesh) {
        let first = vertices.count
        vertices += other.vertices
        faces += other.faces.map { face in
            var face = face
            for corner in 0..<face.count { face[corner] += first }
            return face
        }
        if !isHidden.isEmpty { isHidden += repeatElement(false, count: other.faces.count) }
    }

    mutating func drop(_ face: Int) {
        guard dropped.insert(face).inserted else { return }
        let place = Self.place(of: faces[face])
        if places[place] == Int32(face) { places[place] = nil }
    }

    // MARK: Result

    /// The numbers that some faces have in the finished mesh. Faces that are gone have none.
    func numbers(of selected: some Sequence<Int>) -> Set<Int> {
        let gone = dropped.sorted()
        return Set(selected.compactMap { face in
            guard !dropped.contains(face) else { return nil }
            return face - gone.partitioningIndex { $0 >= face }
        })
    }

    /// Which faces of the finished mesh are still hidden.
    var hiddenFaces: [Bool] { dropped.isEmpty || isHidden.isEmpty ? isHidden : isHidden.indices.filter { !dropped.contains($0) }.map { isHidden[$0] } }

    var mesh: Mesh {
        guard !dropped.isEmpty else { return Mesh(vertices: vertices, faces: faces) }
        var result = Mesh(vertices: vertices, faces: faces.indices.filter { !dropped.contains($0) }.map { faces[$0] })
        result.removeUnusedVertices()
        return result
    }
}

private nonisolated extension Array {
    /// The first place where a condition holds that is false before and true after it.
    func partitioningIndex(where condition: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if condition(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
