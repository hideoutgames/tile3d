import Foundation
import simd

/// Finds points by their place without looking at all of them.
nonisolated struct PointIndex {
    private static let cell: Float = 0.02
    private var first: [SIMD3<Int32>: Int32] = [:]
    /// The next point in the same cell, by entry.
    private var entries: [(point: Int32, next: Int32, position: SIMD3<Float>)] = []

    init(capacity: Int = 0) {
        first.reserveCapacity(capacity)
        entries.reserveCapacity(capacity)
    }

    mutating func insert(_ point: Int, at position: SIMD3<Float>) {
        let key = SIMD3<Int32>((position / Self.cell).rounded(.down))
        entries.append((Int32(point), first[key] ?? -1, position))
        first[key] = Int32(entries.count - 1)
    }

    /// The point at a place, as exact as welding needs it. Looks across the borders of cells.
    func find(_ position: SIMD3<Float>) -> Int? {
        let reach = SIMD3<Float>(repeating: Mesh.weldDistance)
        let low = SIMD3<Int32>(((position - reach) / Self.cell).rounded(.down))
        let high = SIMD3<Int32>(((position + reach) / Self.cell).rounded(.down))
        let limit = Mesh.weldDistance * Mesh.weldDistance
        for x in low.x...high.x {
            for y in low.y...high.y {
                for z in low.z...high.z {
                    var entry = first[SIMD3(x, y, z)] ?? -1
                    while entry >= 0 {
                        let candidate = entries[Int(entry)]
                        if distance_squared(candidate.position, position) < limit { return Int(candidate.point) }
                        entry = candidate.next
                    }
                }
            }
        }
        return nil
    }
}

/// Adds many faces to a mesh at once. Shares corners with what is there and notices faces at the same place.
nonisolated struct MeshBuilder {
    private(set) var vertices: [Vertex]
    private(set) var faces: [Face]
    private var points: PointIndex
    private var places: [SIMD4<Int32>: Int32]
    private var isDropped: [Bool]

    init(_ mesh: Mesh = Mesh()) {
        vertices = mesh.vertices
        faces = mesh.faces
        isDropped = [Bool](repeating: false, count: faces.count)
        points = PointIndex(capacity: vertices.count)
        places = Dictionary(minimumCapacity: faces.count)
        for (index, vertex) in vertices.enumerated() { points.insert(index, at: vertex.position) }
        for (index, face) in faces.enumerated() { places[Self.place(of: face)] = Int32(index) }
    }

    /// The same for all faces with the same corners, no matter where they start or which way they turn.
    private static func place(of face: Face) -> SIMD4<Int32> {
        var c = face.corners
        if c.x > c.y { (c.x, c.y) = (c.y, c.x) }
        if c.z > c.w { (c.z, c.w) = (c.w, c.z) }
        if c.x > c.z { (c.x, c.z) = (c.z, c.x) }
        if c.y > c.w { (c.y, c.w) = (c.w, c.y) }
        if c.y > c.z { (c.y, c.z) = (c.z, c.y) }
        return c
    }

    func vertex(at position: SIMD3<Float>) -> Int? { points.find(position) }

    mutating func vertex(_ new: Vertex) -> Int {
        if let known = points.find(new.position) { return known }
        vertices.append(new)
        points.insert(vertices.count - 1, at: new.position)
        return vertices.count - 1
    }

    /// The face with exactly these corners, in any order.
    func face(at corners: [SIMD3<Float>]) -> Int? {
        var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: Self.nowhere)
        for (slot, corner) in corners.enumerated() {
            guard let vertex = points.find(corner) else { return nil }
            face[slot] = vertex
        }
        return places[Self.place(of: face)].map(Int.init)
    }

    private static let nowhere = UUID()

    func normal(of face: Face) -> SIMD3<Float> {
        let a = vertices[face[0]].position, b = vertices[face[1]].position, c = vertices[face[2]].position
        return (face.count == 4 ? cross(c - a, vertices[face[3]].position - b) : cross(b - a, c - a)).normalizedOrZero
    }

    enum Meeting {
        /// The new face takes the place of the old one.
        case replace
        /// Faces that look at each other vanish, because they would be hidden inside.
        case join
    }

    /// Adds a face whose corners are already vertices here. Returns its number, or nil if nothing is left of it.
    @discardableResult
    mutating func add(_ face: Face, meeting: Meeting = .replace) -> Int? {
        guard Set(face.indices).count == face.count else { return nil }
        let place = Self.place(of: face)
        if let known = places[place].map(Int.init) {
            if meeting == .join, dot(normal(of: faces[known]), normal(of: face)) < 0 {
                drop(known)
                return nil
            }
            faces[known] = face
            return known
        }
        faces.append(face)
        isDropped.append(false)
        places[place] = Int32(faces.count - 1)
        return faces.count - 1
    }

    @discardableResult
    mutating func add(_ corners: [SIMD3<Float>], uv: [SIMD2<Float>], sheet: UUID, meeting: Meeting = .replace) -> Int? {
        var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: sheet)
        for (slot, corner) in corners.enumerated() {
            face[slot] = vertex(Vertex(position: corner))
            face.setUV(uv[slot], at: slot)
        }
        return add(face, meeting: meeting)
    }

    /// Adds another mesh the way a block is added.
    mutating func join(_ other: Mesh) {
        let map = other.vertices.map { vertex($0) }
        for var face in other.faces {
            for corner in 0..<face.count { face[corner] = map[face[corner]] }
            add(face, meeting: .join)
        }
    }

    mutating func drop(_ face: Int) {
        guard !isDropped[face] else { return }
        isDropped[face] = true
        let place = Self.place(of: faces[face])
        if places[place] == Int32(face) { places[place] = nil }
    }

    /// The new number of each face that is left.
    var faceMap: [Int?] {
        var next = 0
        return isDropped.map { dropped in
            guard !dropped else { return nil }
            next += 1
            return next - 1
        }
    }

    var mesh: Mesh {
        var result = Mesh(vertices: vertices, faces: isDropped.contains(true) ? faces.indices.filter { !isDropped[$0] }.map { faces[$0] } : faces)
        result.removeUnusedVertices()
        return result
    }
}
