import Foundation
import simd

/// What can be seen of a mesh while some of its tiles are hidden.
///
/// Tools look for things in here as if nothing else was there. They ask with the numbers of the whole mesh and get those back, because the
/// whole mesh is what they change.
nonisolated struct SeenMesh: Sendable {
    /// Only the tiles that can be seen, or the whole mesh when nothing is hidden.
    let mesh: Mesh
    private let numbers: Numbers?

    private struct Numbers: Sendable {
        /// The numbers in the whole mesh, in order.
        var faces: [Int32] = []
        var points: [Int32] = []
        /// The way back. Whatever is hidden has -1.
        var seenFaces: [Int32]
        var seenPoints: [Int32]
    }

    init(_ mesh: Mesh) { (self.mesh, numbers) = (mesh, nil) }

    init(_ whole: Mesh, hiding isHidden: [Bool]) {
        guard isHidden.contains(true) else {
            (mesh, numbers) = (whole, nil)
            return
        }
        var numbers = Numbers(seenFaces: [Int32](repeating: -1, count: whole.faces.count), seenPoints: [Int32](repeating: -1, count: whole.vertices.count))
        var vertices: [Vertex] = [], faces: [Face] = []
        whole.faces.withUnsafeBufferPointer { all in
            for index in all.indices where !isHidden[index] {
                numbers.seenFaces[index] = Int32(numbers.faces.count)
                numbers.faces.append(Int32(index))
                for corner in 0..<all[index].count { numbers.seenPoints[all[index][corner]] = 0 }
            }
            for index in whole.vertices.indices where numbers.seenPoints[index] == 0 {
                numbers.seenPoints[index] = Int32(vertices.count)
                numbers.points.append(Int32(index))
                vertices.append(whole.vertices[index])
            }
            faces.reserveCapacity(numbers.faces.count)
            for index in numbers.faces {
                var face = all[Int(index)]
                for corner in 0..<face.count { face.corners[corner] = numbers.seenPoints[face[corner]] }
                faces.append(face)
            }
        }
        (mesh, self.numbers) = (Mesh(vertices: vertices, faces: faces), numbers)
    }

    // MARK: Numbers

    /// Whether some tiles are hidden.
    var isPart: Bool { numbers != nil }

    func contains(face: Int) -> Bool { seen(face) != nil }
    func contains(point: Int) -> Bool { numbers.map { $0.seenPoints.indices.contains(point) && $0.seenPoints[point] >= 0 } ?? mesh.vertices.indices.contains(point) }

    private func seen(_ face: Int) -> Int? {
        guard let numbers else { return mesh.faces.indices.contains(face) ? face : nil }
        guard numbers.seenFaces.indices.contains(face), numbers.seenFaces[face] >= 0 else { return nil }
        return Int(numbers.seenFaces[face])
    }

    private func whole(_ face: Int) -> Int { numbers.map { Int($0.faces[face]) } ?? face }
    private func whole(_ edge: Edge) -> Edge { numbers.map { Edge(Int($0.points[edge.a]), Int($0.points[edge.b])) } ?? edge }

    /// Tells which tiles of the whole mesh some of these are.
    func whole(_ faces: Set<Int>) -> Set<Int> { numbers == nil ? faces : Set(faces.map(whole)) }

    var faces: Set<Int> { numbers.map { Set($0.faces.map(Int.init)) } ?? Set(mesh.faces.indices) }
    var points: Set<Int> { numbers.map { Set($0.points.map(Int.init)) } ?? Set(mesh.vertices.indices) }
    /// Points that only belong to hidden tiles.
    var hiddenPoints: Set<Int> { numbers.map { numbers in Set(numbers.seenPoints.indices.filter { numbers.seenPoints[$0] < 0 }) } ?? [] }
    /// Every edge of a tile that can be seen.
    var edges: [Edge] { numbers == nil ? mesh.uniqueEdges : mesh.uniqueEdges.map(whole) }

    // MARK: Finding

    func hit(_ ray: Ray) -> TileHit? {
        var hit = mesh.hit(ray)
        if let face = hit?.face { hit?.face = whole(face) }
        return hit
    }

    private func find(from face: Int, _ body: (Int) -> Set<Int>) -> Set<Int> { seen(face).map { whole(body($0)) } ?? [] }

    func connected(to start: Set<Int>) -> Set<Int> { whole(mesh.connected(to: Set(start.compactMap(seen)))) }
    func connected(to start: Int) -> Set<Int> { connected(to: [start]) }
    func flatArea(around start: Int) -> Set<Int> { find(from: start) { mesh.flatArea(around: $0) } }
    func sameTile(as start: Int) -> Set<Int> { find(from: start) { mesh.sameTile(as: $0) } }
    func sameFacing(as start: Int) -> Set<Int> { find(from: start) { mesh.sameFacing(as: $0) } }
    func faceLoop(through start: Int, corner: Int) -> Set<Int> { find(from: start) { mesh.faceLoop(through: $0, corner: corner) } }

    func edgeLoop(through start: Edge) -> Set<Edge> {
        guard let numbers else { return mesh.edgeLoop(through: start) }
        guard contains(point: start.a), contains(point: start.b) else { return [start] }
        return Set(mesh.edgeLoop(through: Edge(Int(numbers.seenPoints[start.a]), Int(numbers.seenPoints[start.b]))).map(whole))
    }

    /// Tiles that hang together, see `Mesh.pieces`.
    var pieces: [[Int]] { mesh.pieces.map { $0.map(whole) } }
}

/// The hidden tiles of one version of a mesh, which can be found again in another one.
nonisolated final class HiddenTiles {
    let mesh: Mesh
    /// For every tile of the mesh.
    let isHidden: [Bool]
    private(set) lazy var seen = SeenMesh(mesh, hiding: isHidden)
    private lazy var places = TilePlaces(mesh)

    init(_ mesh: Mesh, _ isHidden: [Bool]) { (self.mesh, self.isHidden) = (mesh, isHidden) }

    /// Finds the same tiles after a change, and tells how many hidden ones are gone without a trace.
    ///
    /// Tiles are the same when their corners are at the same places. When points have moved and nothing else has happened, their corners still have
    /// the same numbers. A hidden tile that was cut goes on in its pieces, and pieces that are one tile again were hidden before. Everything else is
    /// new, so it can be seen.
    func following(_ next: Mesh) -> (tiles: HiddenTiles, missing: Int) {
        let keys = TilePlaces.keys(of: next), known = places.keys
        var result = [Bool](repeating: false, count: keys.count), isTaken = [Bool](repeating: false, count: known.count), open: [Int] = []
        for index in keys.indices {
            if index < known.count, keys[index] == known[index] { (result[index], isTaken[index]) = (isHidden[index], true) } else { open.append(index) }
        }
        /// Goes through all tiles that nobody knows yet, and takes those that turn out to be an old one.
        func take(_ find: (Int) -> Int?) {
            open = open.filter { index in
                guard let old = find(index) else { return true }
                (result[index], isTaken[old]) = (isHidden[old], true)
                return false
            }
        }
        if !open.isEmpty { take { places.first(keys[$0]) { !isTaken[$0] } } }
        if !open.isEmpty, hasSameCorners(as: next) { take { isTaken[$0] ? nil : $0 } }

        var gone = isHidden.indices.filter { isHidden[$0] && !isTaken[$0] }
        // Where nearly everything is another tile, there is nothing to find, and looking for it would take long.
        guard !gone.isEmpty, !open.isEmpty, gone.count * open.count < 4_000_000 else { return (HiddenTiles(next, result), gone.count) }
        let old = gone.map { TileOutline(mesh, $0) }, new = open.map { TileOutline(next, $0) }
        var isFound = [Bool](repeating: false, count: gone.count)
        for (index, piece) in zip(open, new) {
            if let whole = old.firstIndex(where: { $0.holds(piece) }) { (result[index], isFound[whole]) = (true, true) }
        }
        guard isFound.contains(false) else { return (HiddenTiles(next, result), 0) }
        for (index, whole) in zip(open, new) where !result[index] {
            let pieces = old.indices.filter { !isFound[$0] && whole.holds(old[$0]) }
            // Whoever could see one of the pieces wants to see all of it.
            guard !pieces.isEmpty, !isHidden.indices.contains(where: { !isHidden[$0] && !isTaken[$0] && whole.holds(TileOutline(mesh, $0)) }) else { continue }
            result[index] = true
            for piece in pieces { isFound[piece] = true }
        }
        gone = zip(gone, isFound).filter { !$0.1 }.map(\.0)
        return (HiddenTiles(next, result), gone.count)
    }

    private func hasSameCorners(as next: Mesh) -> Bool {
        mesh.faces.count == next.faces.count && zip(mesh.faces, next.faces).allSatisfy { $0.corners == $1.corners || MeshBuilder.place(of: $0) == MeshBuilder.place(of: $1) }
    }
}

/// Where a tile is, for finding out whether another one is a piece of it.
private nonisolated struct TileOutline {
    private let corners: [SIMD3<Float>]
    private let normal: SIMD3<Float>
    private let triangles: [(corner: SIMD3<Float>, sides: (SIMD3<Float>, SIMD3<Float>), across: SIMD3<Float>)]
    private let low: SIMD3<Float>
    private let high: SIMD3<Float>
    private let slack: Float

    init(_ mesh: Mesh, _ face: Int) {
        let points = mesh.positions(of: face), first = points[0]
        (corners, normal) = (points, mesh.normal(of: face))
        triangles = mesh.faces[face].triangles.compactMap { triangle in
            let corner = points[triangle.0], sides = (points[triangle.1] - corner, points[triangle.2] - corner), across = cross(sides.0, sides.1)
            return simd_length_squared(across) > 1e-12 ? (corner, sides, across) : nil
        }
        let bounds = points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        // Bent tiles do not lie in one plane, and corners may have moved a little to meet others.
        slack = max(simd_length(bounds.1 - bounds.0) * 0.02, Mesh.weldDistance * 2)
        (low, high) = (bounds.0 - slack, bounds.1 + slack)
    }

    /// Whether another tile lies on this one and looks the same way.
    func holds(_ other: TileOutline) -> Bool {
        guard all(other.low .>= low - slack), all(other.high .<= high + slack), dot(other.normal, normal) > 0 else { return false }
        return other.corners.allSatisfy { point in
            triangles.contains { corner, sides, across in
                let way = point - corner, size = simd_length_squared(across)
                guard abs(dot(way, across)) < slack * size.squareRoot() else { return false }
                let u = dot(cross(way, sides.1), across) / size, v = dot(cross(sides.0, way), across) / size
                return u > -0.02 && v > -0.02 && u + v < 1.02
            }
        }
    }
}

/// Finds tiles by the places of their corners.
private nonisolated struct TilePlaces {
    /// For every tile a number that stands for its place and the way it looks.
    let keys: [UInt64]
    private var first: [UInt64: Int32]
    /// The next tile with the same key, or -1.
    private var next: [Int32]

    init(_ mesh: Mesh) {
        keys = Self.keys(of: mesh)
        first = Dictionary(minimumCapacity: keys.count)
        next = [Int32](repeating: -1, count: keys.count)
        for index in keys.indices.reversed() { next[index] = first.updateValue(Int32(index), forKey: keys[index]) ?? -1 }
    }

    func first(_ key: UInt64, where condition: (Int) -> Bool) -> Int? {
        var index = first[key] ?? -1
        while index >= 0 {
            if condition(Int(index)) { return Int(index) }
            index = next[Int(index)]
        }
        return nil
    }

    /// Two tiles have the same key when they go around the same corners in the same direction, wherever they start.
    static func keys(of mesh: Mesh) -> [UInt64] {
        let corners = mesh.vertices.withUnsafeBufferPointer { vertices in
            vertices.map { vertex in
                // Zero has two forms, and both are the same place.
                let place = vertex.position + SIMD3<Float>.zero
                return mixed(mixed(UInt64(place.x.bitPattern) << 32 | UInt64(place.y.bitPattern)) ^ UInt64(place.z.bitPattern))
            }
        }
        func side(_ from: Int32, _ to: Int32) -> UInt64 { mixed(corners[Int(from)] &* 0x9E37_79B9_7F4A_7C15 ^ corners[Int(to)]) }
        return mesh.faces.withUnsafeBufferPointer { faces in
            faces.map { face in
                let c = face.corners
                return side(c.x, c.y) &+ side(c.y, c.z) &+ (c.w < 0 ? side(c.z, c.x) : side(c.z, c.w) &+ side(c.w, c.x))
            }
        }
    }

    /// Spreads the bits of a number evenly.
    private static func mixed(_ value: UInt64) -> UInt64 {
        var value = value
        value = (value ^ value >> 30) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ value >> 27) &* 0x94D0_49BB_1331_11EB
        return value ^ value >> 31
    }
}
