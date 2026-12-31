import Foundation
import simd

/// Everything that happens on both sides of a mirror at once.
nonisolated extension Mesh {
    // MARK: Tiles on the other side

    /// The same tiles on another side of a mirror. Bones trade places with the ones in `bones`.
    func reflected(_ reflection: Reflection, bones: [Int32: Int32] = [:]) -> Mesh {
        var result = self
        result.edit { vertices, faces in
            for index in vertices.indices { vertices[index] = vertices[index].reflected(reflection, bones: bones) }
            for index in faces.indices { faces[index].reflect(reflection, bones: bones) }
        }
        return result
    }

    /// What is missing on the other sides of a mirror until these tiles are everywhere.
    func missing(across mirror: Mirror, bones: (Reflection) -> [Int32: Int32] = { _ in [:] }) -> Mesh {
        var builder = MeshBuilder(self)
        for reflection in mirror.reflections {
            let other = reflected(reflection, bones: bones(reflection))
            for var face in other.faces where builder.face(at: face.indices.map { other.position($0) }) == nil {
                for corner in 0..<face.count { face[corner] = builder.add(other.vertices[face[corner]]) }
                builder.add(face)
            }
        }
        return builder.mesh.extracting(faces.count..<builder.faces.count)
    }

    /// Shows on the twins of some tiles what these show, the way a mirror would. Twins that are among them stay as they are.
    mutating func reflectTextures(of shown: Set<Int>, across mirror: Mirror, _ known: Twins? = nil) {
        let mesh = self, twins = known ?? Twins(self, mirror)
        // Each twin takes the picture that has the simplest way to it.
        var done = shown
        edit { _, faces in
            for reflection in mirror.reflections {
                for index in shown {
                    guard let twin = twins.face(index, reflection), done.insert(twin).inserted else { continue }
                    faces[twin].takeTexture(of: mesh.faces[index], at: mesh.positions(of: index).map { reflection($0) }, onto: mesh.positions(of: twin))
                }
            }
        }
    }

    /// Adds tiles that were just made to the other sides, where their corners meet the same points. Tells for each side
    /// whether that worked.
    mutating func addTwins(of made: Set<Int>, across mirror: Mirror, bones: (Reflection) -> [Int32: Int32]) -> [Bool] {
        let part = extracting(made), old = Set(vertices(of: faces.indices.filter { !made.contains($0) }))
        // Points that only belong to the new tiles are new on the other sides too.
        let ends = made.flatMap { faces[$0].indices }.filter(old.contains).map { position($0) }
        return mirror.reflections.map { reflection in
            var builder = MeshBuilder(self)
            guard ends.allSatisfy({ builder.vertex(at: reflection($0)) != nil }) else { return false }
            let other = part.reflected(reflection, bones: bones(reflection))
            for var face in other.faces where builder.face(at: face.indices.map { other.position($0) }) == nil {
                for corner in 0..<face.count { face[corner] = builder.add(other.vertices[face[corner]]) }
                builder.add(face)
            }
            self = builder.mesh
            return true
        }
    }

    // MARK: Cutting

    /// Where a cut begins: at a point on a side of some tile.
    struct CutStart: Sendable, Equatable {
        var point: SIMD3<Float>
        /// The middle of the tile and the way it faces.
        var center: SIMD3<Float>
        var normal: SIMD3<Float>
        var isLoop: Bool

        func reflected(_ reflection: Reflection) -> CutStart {
            CutStart(point: reflection(point), center: reflection(center), normal: reflection.direction(normal), isLoop: isLoop)
        }
    }

    /// The cut that begins at a place, or nil when there is no tile or when it was cut there before.
    func cut(from start: CutStart, edges: EdgeTable) -> Cut? {
        var best: (face: Int, corner: Int, share: Float, gap: Float)?
        for (index, face) in faces.enumerated() where dot(normal(of: index), start.normal) > 0.99 {
            for corner in 0..<face.count {
                let a = position(face[corner]), way = position(face[(corner + 1) % face.count]) - a
                let share = dot(start.point - a, way) / max(dot(way, way), 1e-9)
                guard share > 0.001, share < 0.999, simd_distance(a + way * share, start.point) < Mirror.reach else { continue }
                let gap = simd_distance(center(of: index), start.center)
                if gap < best?.gap ?? .infinity { best = (index, corner, share, gap) }
            }
        }
        return best.map { cut(face: $0.face, corner: $0.corner, at: $0.share, isLoop: start.isLoop, edges: edges) }
    }

    /// Makes the cut that begins at a place, and the same one on the other sides of a mirror. They follow one after the
    /// other, because a tile in the middle gets both. `edges` tells which edges of a mesh they can go through.
    mutating func cut(from start: CutStart, across mirror: Mirror?, edges: (Mesh) -> EdgeTable = { EdgeTable($0) }) {
        for start in [start] + (mirror?.reflections ?? []).map(start.reflected) {
            if let cut = cut(from: start, edges: edges(self)) { apply(cut, mirror: mirror) }
        }
    }

    // MARK: Making both sides the same

    /// The model with everything on one side of a plane copied to the other one.
    ///
    /// Tiles that reach across are cut at the plane. Those with the same shape on both sides stay whole.
    func symmetric(across axis: Int, at place: SIMD3<Float>, keepsUpper: Bool, bones: [Int32: Int32] = [:]) -> Mesh {
        let mirror = Mirror(axes: [axis], place: place), reflection = mirror.reflections[0], twins = Twins(self, mirror), table = EdgeTable(self)
        /// How far a point is on the side that stays. On the plane it is exactly zero.
        let sides = vertices.map { vertex -> Float in
            let side = (vertex.position[axis] - place[axis]) * (keepsUpper ? 1 : -1)
            return abs(side) < Mirror.reach ? 0 : side
        }
        func reaches(_ face: Int) -> (low: Float, high: Float) {
            let corners = faces[face].indices.map { sides[$0] }
            return (corners.min()!, corners.max()!)
        }
        let crossing = faces.indices.filter { reaches($0).low < 0 && reaches($0).high > 0 }
        var whole = Set(crossing.filter { twins.face($0, reflection) == $0 })
        // Next to a tile that is cut, a whole one would leave a gap.
        var cut = crossing.filter { !whole.contains($0) }
        while let face = cut.popLast() {
            for edge in faces[face].edges where sides[edge.a] * sides[edge.b] < 0 {
                for use in table.uses(of: edge) where whole.remove(use.face) != nil { cut.append(use.face) }
            }
        }

        // Walls on the plane that close one half would be hidden inside of the whole. A tile that just stands there stays.
        var walls = Set(faces.indices.filter { reaches($0) == (0, 0) })
        while true {
            let loose = walls.filter { wall in
                faces[wall].edges.contains { edge in !table.uses(of: edge).contains { $0.face != wall && (walls.contains($0.face) || reaches($0.face).high > 0) } }
            }
            if loose.isEmpty { break }
            walls.subtract(loose)
        }

        var points = vertices, middles: [Edge: Int] = [:]
        for index in points.indices where sides[index] == 0 { points[index].position[axis] = place[axis] }
        var kept: [Face] = [], copied: [Face] = []
        for (index, face) in faces.enumerated() {
            let (low, high) = reaches(index)
            if whole.contains(index) || (low, high) == (0, 0) {
                if !walls.contains(index) { kept.append(face) }
            } else if low >= 0 {
                copied.append(face)
            } else if high > 0 {
                var outline: [FaceCorner] = []
                for corner in 0..<face.count {
                    let next = (corner + 1) % face.count, a = sides[face[corner]], b = sides[face[next]]
                    if a >= 0 { outline.append(face.corner(corner)) }
                    guard a * b < 0 else { continue }
                    let share = a / (a - b), edge = Edge(face[corner], face[next])
                    var middle = FaceCorner.mix(face.corner(corner), face.corner(next), share)
                    if middles[edge] == nil {
                        middles[edge] = points.count
                        points.append(.mix(vertices[face[corner]], vertices[face[next]], share))
                        points[points.count - 1].position[axis] = place[axis]
                    }
                    middle.vertex = middles[edge]!
                    outline.append(middle)
                }
                if outline.count >= 3 { copied += Self.pieces(of: outline, from: face) { points[$0].position } }
            }
        }

        // Points of the side that is gone must not lend their bones to the new ones.
        var half = Mesh(vertices: points, faces: kept + copied)
        half.removeUnusedVertices()
        var builder = MeshBuilder(half)
        for var face in half.faces[kept.count...] {
            for corner in 0..<face.count { face[corner] = builder.add(half.vertices[face[corner]].reflected(reflection, bones: bones)) }
            face.reflect(reflection, bones: bones)
            builder.add(face)
        }
        return builder.mesh
    }

    /// The line along which a plane cuts through the tiles.
    func section(across axis: Int, at place: Float) -> [(SIMD3<Float>, SIMD3<Float>)] {
        var lines: [(SIMD3<Float>, SIMD3<Float>)] = [], known: Set<Edge> = []
        for face in faces {
            // Most tiles are far away, so this has to be quick.
            let c = face.corners, a = vertices[Int(c.x)].position[axis], b = vertices[Int(c.y)].position[axis], d = vertices[Int(c.z)].position[axis]
            let e = c.w < 0 ? d : vertices[Int(c.w)].position[axis]
            guard min(min(a, b), min(d, e)) < place + Mirror.reach, max(max(a, b), max(d, e)) > place - Mirror.reach else { continue }
            for triangle in face.triangles {
                let corners = [face[triangle.0], face[triangle.1], face[triangle.2]], points = corners.map { position($0) }
                let sides = points.map { abs($0[axis] - place) < Mirror.reach ? 0 : $0[axis] - place }
                let onPlane = (0..<3).filter { sides[$0] == 0 }
                // Two tiles share an edge that lies on the plane, and one line is enough.
                if onPlane.count == 2 { if known.insert(Edge(corners[onPlane[0]], corners[onPlane[1]])).inserted { lines.append((points[onPlane[0]], points[onPlane[1]])) } }
                guard onPlane.count < 2 else { continue }
                var ends = onPlane.map { points[$0] }
                for (a, b) in [(0, 1), (1, 2), (2, 0)] where sides[a] * sides[b] < 0 {
                    ends.append(simd_mix(points[a], points[b], SIMD3(repeating: sides[a] / (sides[a] - sides[b]))))
                }
                if ends.count == 2 { lines.append((ends[0], ends[1])) }
            }
        }
        return lines
    }
}

private nonisolated extension Vertex {
    func reflected(_ reflection: Reflection, bones: [Int32: Int32]) -> Vertex {
        var result = self
        result.position = reflection(position)
        for slot in 0..<4 { result.bones[slot] = bones[self.bones[slot]] ?? self.bones[slot] }
        return result
    }
}

private nonisolated extension Face {
    mutating func reflect(_ reflection: Reflection, bones: [Int32: Int32]) {
        if reflection.reverses { reverse() }
        bone = bones[bone] ?? bone
    }

    /// Shows what another tile shows whose corners are at the same places, in any order.
    mutating func takeTexture(of other: Face, at places: [SIMD3<Float>], onto corners: [SIMD3<Float>]) {
        sheet = other.sheet
        for (corner, place) in corners.enumerated() {
            let match = places.indices.min { distance_squared(places[$0], place) < distance_squared(places[$1], place) }!
            setUV(other.uv(at: match), at: corner)
        }
    }
}

/// Moves points together with the ones that mirror them.
nonisolated struct PointMove: Sendable {
    let mesh: Mesh
    /// The points that show the way.
    let points: [Int]
    private let mirror: Mirror?
    private let followers: [(point: Int, leader: Int, reflection: Reflection)]
    /// Tiles that change their shape on the way.
    private let faces: [Int]
    /// Every tile with a point that moves, and the size of the tiles on their sheets, when their pictures are cut off instead of stretched.
    private let clipped: (faces: [Int], tileSizes: [UUID: Float])?

    /// `keepsShape` tells that tiles which move as a whole look the same afterwards. With the tile sizes of the sheets, tiles that change show
    /// more or less of their picture instead of stretching it.
    init(_ mesh: Mesh, _ points: Set<Int>, keepsShape: Bool, mirror: Mirror?, clipping tileSizes: [UUID: Float]? = nil) {
        // Whoever moves everything moves the mirror as well.
        let mirror = points.count < mesh.vertices.count ? mirror : nil
        var groups = [points], leading = points
        var followers: [(point: Int, leader: Int, reflection: Reflection)] = []
        if let mirror {
            let twins = Twins(mesh, mirror)
            leading = twins.leading(points, twins.point) { mesh.position($0) }
            for reflection in mirror.reflections {
                let pairs = leading.sorted().compactMap { leader in
                    twins.point(leader, reflection).flatMap { $0 == leader ? nil : (point: $0, leader: leader, reflection: reflection) }
                }
                followers += pairs
                groups.append(Set(pairs.map(\.point)))
            }
            // What touches the mirror is bent, because its points stay there.
            let isLoose = { (point: Int) in mirror.axes.allSatisfy { abs(mesh.position(point)[$0] - mirror.place[$0]) > Mirror.reach } }
            groups = groups.map { $0.filter(isLoose) }
        }
        let moved = groups.reduce(leading) { $0.union($1) }
        clipped = tileSizes.map { (Array(mesh.faces(using: moved)), $0) }
        faces = mesh.faces(using: moved).filter { face in
            !keepsShape || !groups.contains { group in mesh.faces[face].indices.allSatisfy(group.contains) }
        }
        (self.mesh, self.points, self.mirror, self.followers) = (mesh, leading.sorted(), mirror, followers)
    }

    /// The mesh after every point went to another place.
    func moved(_ change: (SIMD3<Float>) -> SIMD3<Float>) -> Mesh {
        var result = mesh
        result.edit { vertices, _ in
            for point in points {
                let old = mesh.position(point), new = change(old)
                vertices[point].position = mirror?.held(new, from: old) ?? new
            }
            for follower in followers { vertices[follower.point].position = follower.reflection(vertices[follower.leader].position) }
        }
        if let clipped { result.clipTextures(of: clipped.faces, since: mesh, tileSizes: clipped.tileSizes) }
        result.chooseDiagonals(of: faces)
        return result
    }
}

/// A pull on every side of a mirror.
///
/// Sides that go the same way grow as one thing, so that no walls are left between them. The others follow one by one and
/// find their parts again by the place of their corners.
nonisolated struct MirroredPull: Sendable {
    /// The faces or edges of a mesh after a pull, and those that mirror them.
    typealias Result = (mesh: Mesh, faces: Set<Int>, edges: Set<Edge>, otherFaces: Set<Int>, otherEdges: Set<Edge>)
    private typealias Part = [SIMD3<Float>]

    private struct Follower {
        var reflection: Reflection
        var part: Part
    }

    private let pull: MeshPull
    let direction: SIMD3<Float>
    private let tile: Float
    private let mirror: Mirror?
    /// Whether tiles move along, instead of new ones hanging on edges that stay.
    let pullsFaces: Bool
    /// Whether all of it was cut out of pictures.
    private let isCutout: Bool
    private let leaders: [Part]
    /// Everything on the other sides, sorted by where it goes. The first group goes with the finger.
    private let followers: [[Follower]]

    /// `cutouts` are pieces of pictures that were cut out, see `MeshPull`.
    init(_ mesh: Mesh, faces: Set<Int>, edges: Set<Edge>, along direction: SIMD3<Float>, tile: Float, mirror: Mirror?, cutouts: Set<Int> = []) {
        (self.direction, self.tile, self.mirror, pullsFaces, isCutout) = (direction, tile, mirror, !faces.isEmpty, faces.isSubset(of: cutouts))
        guard let mirror else {
            pull = faces.isEmpty ? MeshPull(mesh, edges: edges, along: direction, tile: tile) : MeshPull(mesh, faces: faces, tile: tile, cutouts: cutouts)
            (leaders, followers) = ([], [])
            return
        }
        let twins = Twins(mesh, mirror)
        func ends(_ edge: Edge) -> Part { [mesh.position(edge.a), mesh.position(edge.b)] }
        var groups: [[Follower]] = [[]], faceSides: [Int: Reflection] = [:], edgeSides: [Edge: Reflection] = [:]
        for reflection in mirror.reflections {
            let otherFaces = Set(faces.compactMap { twins.face($0, reflection) }).subtracting(faces).subtracting(faceSides.keys).sorted()
            let otherEdges = Set(edges.compactMap { twins.edge($0, reflection) }).subtracting(edges).subtracting(edgeSides.keys).sorted { ($0.a, $0.b) < ($1.a, $1.b) }
            let found = (otherFaces.map(mesh.positions) + otherEdges.map(ends)).map { Follower(reflection: reflection, part: $0) }
            guard !found.isEmpty else { continue }
            for face in otherFaces { faceSides[face] = reflection }
            for edge in otherEdges { edgeSides[edge] = reflection }
            let way = reflection.direction(direction)
            if simd_distance(way, direction) < 1e-3 {
                groups[0] += found
            } else if let known = groups.indices.dropFirst().first(where: { simd_distance(groups[$0][0].reflection.direction(direction), way) < 1e-3 }) {
                groups[known] += found
            } else {
                groups.append(found)
            }
        }
        // The first pull only takes what goes with the finger.
        faceSides = faceSides.filter { simd_distance($0.value.direction(direction), direction) < 1e-3 }
        edgeSides = edgeSides.filter { simd_distance($0.value.direction(direction), direction) < 1e-3 }
        pull = faces.isEmpty
            ? MeshPull(mesh, edges: edges.union(edgeSides.keys), along: direction, tile: tile, sides: edgeSides) : MeshPull(mesh, faces: faces.union(faceSides.keys), tile: tile, sides: faceSides, cutouts: isCutout ? cutouts.union(faceSides.keys) : cutouts)
        leaders = faces.sorted().map(mesh.positions) + edges.sorted { ($0.a, $0.b) < ($1.a, $1.b) }.map(ends)
        followers = groups
    }

    /// Stops a pull where it meets the mirror.
    func held(_ offset: SIMD3<Float>) -> SIMD3<Float> { offset * (mirror?.share(of: offset, from: leaders.joined()) ?? 1) }

    func moved(by offset: SIMD3<Float>) -> Result {
        let first = pull.moved(by: offset)
        guard mirror != nil else { return (first.mesh, first.faces, first.edges, [], []) }
        var mesh = first.mesh
        for group in followers.dropFirst() {
            let places = MeshBuilder(mesh), next: MeshPull
            if pullsFaces {
                let sides = Dictionary(group.compactMap { follower in places.face(at: follower.part).map { ($0, follower.reflection) } }) { first, _ in first }
                next = MeshPull(mesh, faces: Set(sides.keys), tile: tile, sides: sides, cutouts: isCutout ? Set(sides.keys) : [])
            } else {
                let sides = Dictionary(group.compactMap { follower in edge(at: follower.part, in: places).map { ($0, follower.reflection) } }) { first, _ in first }
                next = MeshPull(mesh, edges: Set(sides.keys), along: group[0].reflection.direction(direction), tile: tile, sides: sides)
            }
            mesh = next.moved(by: group[0].reflection.direction(offset)).mesh
        }
        let places = MeshBuilder(mesh), ends = leaders.map { $0.map { $0 + offset } }
        let others = followers.joined().map { follower in follower.part.map { $0 + follower.reflection.direction(offset) } }
        return pullsFaces
            ? (mesh, faces(at: ends, in: places), [], faces(at: others, in: places), [])
            : (mesh, [], Set(ends.compactMap { edge(at: $0, in: places) }), [], Set(others.compactMap { edge(at: $0, in: places) }))
    }

    private func faces(at parts: [Part], in places: MeshBuilder) -> Set<Int> { Set(parts.compactMap { places.face(at: $0) }) }

    private func edge(at part: Part, in places: MeshBuilder) -> Edge? {
        guard let a = places.vertex(at: part[0]), let b = places.vertex(at: part[1]), a != b else { return nil }
        return Edge(a, b)
    }
}
