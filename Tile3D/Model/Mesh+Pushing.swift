import Foundation
import simd

/// Pulls faces out of a surface, or pushes them into it, and grows outer edges.
///
/// New sides are built in rows of whole tiles that continue the walls next to them. Walls that are in the way get
/// shorter. Faces that end up back to back vanish, so pushing through a wall leaves a hole.
///
/// A drag makes one of these when it starts and asks it for every step, because most of the work is always the same.
nonisolated struct MeshPull {
    let mesh: Mesh
    private let edges: EdgeTable
    private let tile: Float
    private let faces: Set<Int>
    private let selectedEdges: Set<Edge>
    /// Sides that have to follow when the selection moves.
    private let rim: [Rim]
    /// Everything that stays where it is, and the numbers its faces had before.
    private let still: MeshBuilder
    private let cutouts: Set<Int>
    /// Set when the selection is a picture that was cut out.
    private let picture: CutoutPull?

    /// `sides` tells for each face that only follows a mirror which way leads to it. `cutouts` are pieces of pictures that were cut out. Walls
    /// beside those show the pixels at their edge, and not a whole tile.
    init(_ mesh: Mesh, faces: Set<Int>, tile: Float, sides: [Int: Reflection] = [:], cutouts: Set<Int> = []) {
        let faces = faces.filter(mesh.faces.indices.contains), edges = EdgeTable(mesh)
        var rim: [Rim] = []
        for index in faces.sorted() {
            let face = mesh.faces[index]
            for corner in 0..<face.count {
                let from = face[corner], to = face[(corner + 1) % face.count]
                let isShared = edges.uses(of: Edge(from, to)).contains { $0.face != index && faces.contains($0.face) }
                if !isShared { rim.append(Rim(from: from, to: to, owner: index, side: sides[index])) }
            }
        }
        // The same pixels go all the way, so there is no need for rows.
        (self.mesh, self.edges, self.tile, self.faces, self.rim) = (mesh, edges, faces.isSubset(of: cutouts) ? 0 : tile, faces, rim)
        (selectedEdges, self.cutouts, picture) = ([], cutouts, CutoutPull(mesh, faces: faces, cutouts: cutouts, edges))
        still = MeshBuilder(mesh)
    }

    /// Where several tiles meet at an edge, new ones go on with the one that comes closest to the direction.
    init(_ mesh: Mesh, edges selected: Set<Edge>, along direction: SIMD3<Float>? = nil, tile: Float, sides: [Edge: Reflection] = [:]) {
        let edges = EdgeTable(mesh)
        let sorted = selected.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
        rim = sorted.compactMap { edge in
            let uses = edges.uses(of: edge)
            guard let use = direction.flatMap({ way in uses.count > 1 ? uses.max { dot(mesh.outward(of: $0), way) < dot(mesh.outward(of: $1), way) } : nil }) ?? uses.first else { return nil }
            let face = mesh.faces[use.face]
            return Rim(from: face[use.corner], to: face[(use.corner + 1) % face.count], owner: use.face, side: sides[edge])
        }
        (self.mesh, self.edges, self.tile) = (mesh, edges, tile)
        faces = []
        (selectedEdges, cutouts, picture) = (selected, [], nil)
        still = MeshBuilder(mesh)
    }

    /// The mesh after a pull, and where the selection went.
    func moved(by offset: SIMD3<Float>) -> (mesh: Mesh, faces: Set<Int>, edges: Set<Edge>) {
        guard simd_length(offset) > Mesh.weldDistance, !rim.isEmpty || !faces.isEmpty else { return (mesh, faces, selectedEdges) }
        if let pulled = picture?.moved(by: offset) { return (pulled.mesh, pulled.faces, []) }
        var pull = Pull(mesh: mesh, edges: edges, offset: offset, tile: tile, cutouts: cutouts, builder: still)
        if faces.isEmpty {
            for edge in rim { pull.build(edge, continues: true) }
            return pull.finish(edges: rim)
        }
        for edge in rim { pull.trim(edge, avoiding: faces) }
        for edge in rim { pull.build(edge, continues: false) }
        return pull.finish(faces: faces)
    }
}

nonisolated extension Mesh {
    /// Pulls faces and returns their new numbers.
    @discardableResult
    mutating func push(_ selected: Set<Int>, by offset: SIMD3<Float>, tile: Float) -> Set<Int> {
        let result = MeshPull(self, faces: selected, tile: tile).moved(by: offset)
        self = result.mesh
        return result.faces
    }

    /// Grows new faces from the outer edges of a surface. Returns the new outer edges.
    @discardableResult
    mutating func extend(_ selected: Set<Edge>, by offset: SIMD3<Float>, tile: Float) -> Set<Edge> {
        let result = MeshPull(self, edges: selected, tile: tile).moved(by: offset)
        self = result.mesh
        return result.edges
    }

    /// The direction that continues the surface past an outer edge.
    func outward(of edge: Edge, in edges: EdgeTable) -> SIMD3<Float> {
        edges.uses(of: edge).first.map { outward(of: $0) } ?? .zero
    }
}

/// A side of a face that has to follow when the face moves.
private nonisolated struct Rim {
    var from: Int
    var to: Int
    var owner: Int
    /// The way here from the side of the mirror that is being pulled.
    var side: Reflection?
}

/// One step of a pull.
private nonisolated struct Pull {
    let mesh: Mesh
    let edges: EdgeTable
    let offset: SIMD3<Float>
    let distance: Float
    let tile: Float
    let direction: SIMD3<Float>
    let cutouts: Set<Int>
    /// Starts with the whole mesh. Its vertices and faces keep their numbers until the end.
    private var builder: MeshBuilder
    /// Copies of a corner on its way, by row. The last row is where the corner ends up.
    private var copies: [SIMD2<Int>: Int] = [:]
    private var removed: Set<Int> = []
    /// How much of the way was covered by walls that are now shorter, by edge.
    private var covered: [SIMD2<Int>: Float] = [:]
    private var walls: [Face] = []

    init(mesh: Mesh, edges: EdgeTable, offset: SIMD3<Float>, tile: Float, cutouts: Set<Int>, builder: MeshBuilder) {
        (self.mesh, self.edges, self.offset, self.cutouts, self.builder) = (mesh, edges, offset, cutouts, builder)
        distance = simd_length(offset)
        self.tile = tile > 0 ? tile : distance
        direction = offset / distance
    }

    private var rows: Int { Int(min(max((distance / tile - 1e-3).rounded(.up), 1), 512)) }

    /// The copy of a corner at the end of a row. Row 0 is the corner itself.
    private mutating func copy(_ vertex: Int, row: Int) -> Int {
        guard row > 0 else { return vertex }
        let key = SIMD2(vertex, row)
        if let known = copies[key] { return known }
        var copy = mesh.vertices[vertex]
        copy.position += row == rows ? offset : direction * (Float(row) * tile)
        copies[key] = builder.add(copy)
        return copies[key]!
    }

    private mutating func moved(_ vertex: Int) -> Int { copy(vertex, row: rows) }

    /// The wall that starts at an edge and runs along the way: its face, the corner where the edge starts, and its length.
    private func wall(from edge: Rim, along way: SIMD3<Float>, avoiding: Set<Int>) -> (face: Int, corner: Int, length: Float)? {
        for use in edges.uses(of: Edge(edge.from, edge.to)) where !avoiding.contains(use.face) && !removed.contains(use.face) {
            let face = mesh.faces[use.face]
            guard face.count == 4, face[use.corner] == edge.to else { continue }
            // The wall runs from `to` to `from` here, then on to the far end below `from`, and below `to`.
            let near = mesh.position(edge.from), far = mesh.position(face[(use.corner + 2) % 4])
            let length = dot(far - near, way)
            let other = mesh.position(face[(use.corner + 3) % 4]) - mesh.position(edge.to)
            guard length > Mesh.weldDistance, simd_distance(far - near, way * length) < Mesh.weldDistance * 2,
                  simd_distance(other, way * length) < Mesh.weldDistance * 2 else { continue }
            return (use.face, use.corner, length)
        }
        return nil
    }

    /// Shortens or removes the walls that the edge slides along.
    mutating func trim(_ edge: Rim, avoiding: Set<Int>) {
        var current = edge, left = distance
        while left > Mesh.weldDistance, let wall = wall(from: current, along: direction, avoiding: avoiding) {
            let face = mesh.faces[wall.face]
            if left >= wall.length - Mesh.weldDistance {
                removed.insert(wall.face)
                current = Rim(from: face[(wall.corner + 2) % 4], to: face[(wall.corner + 3) % 4], owner: edge.owner, side: edge.side)
                left -= wall.length
            } else {
                let share = left / wall.length
                var shorter = face
                shorter.set(FaceCorner.mix(face.corner(wall.corner), face.corner((wall.corner + 3) % 4), share), at: wall.corner)
                shorter.set(FaceCorner.mix(face.corner((wall.corner + 1) % 4), face.corner((wall.corner + 2) % 4), share), at: (wall.corner + 1) % 4)
                shorter[wall.corner] = moved(edge.to)
                shorter[(wall.corner + 1) % 4] = moved(edge.from)
                removed.insert(wall.face)
                walls.append(shorter)
                left = 0
            }
        }
        covered[SIMD2(edge.from, edge.to)] = distance - max(left, 0)
    }

    /// Builds a wall from an edge to where it ends up, one row of tiles after the other.
    mutating func build(_ edge: Rim, continues: Bool) {
        let done = covered[SIMD2(edge.from, edge.to)] ?? 0
        guard done < distance - Mesh.weldDistance else { return }
        let pattern = pattern(for: edge, continues: continues)
        for row in 0..<rows {
            let start = Float(row) * tile, end = min(start + tile, distance)
            // Rows count from the edge, so a wall that was shortened first ends on a row unless tiles have odd sizes.
            guard end > done + Mesh.weldDistance else { continue }
            let share = (end - start) / tile
            var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: pattern.source.sheet)
            face.bone = pattern.source.bone
            let corners = [
                (copy(edge.from, row: row), pattern.start.from), (copy(edge.to, row: row), pattern.start.to),
                (copy(edge.to, row: row + 1), simd_mix(pattern.start.to, pattern.end.to, SIMD2(repeating: share))),
                (copy(edge.from, row: row + 1), simd_mix(pattern.start.from, pattern.end.from, SIMD2(repeating: share)))
            ]
            for (slot, corner) in (continues ? [corners[1], corners[0], corners[3], corners[2]] : corners).enumerated() {
                face[slot] = corner.0
                face.setUV(corner.1, at: slot)
            }
            walls.append(face)
        }
    }

    private typealias Side = (from: SIMD2<Float>, to: SIMD2<Float>)

    /// What one full row shows: the tile of the wall behind the edge, or else the tile of the face that moves.
    private func pattern(for edge: Rim, continues: Bool) -> (source: Face, start: Side, end: Side) {
        if cutouts.contains(edge.owner), let corner = mesh.faces[edge.owner].indices.firstIndex(of: edge.from) {
            let face = mesh.faces[edge.owner], inward = face.pixel(besideSideAt: corner), from = face.uv(at: corner), to = face.uv(at: (corner + 1) % face.count)
            return (face, (from + inward, to + inward), (from, to))
        }
        let source = continues ? sourceBehind(edge) : wall(from: edge, along: -direction, avoiding: [edge.owner])
            .map { (face: $0.face, from: ($0.corner + 1) % 4, to: $0.corner, farFrom: ($0.corner + 2) % 4, farTo: ($0.corner + 3) % 4) }
        if let source {
            let face = mesh.faces[source.face]
            return (face, (face.uv(at: source.farFrom), face.uv(at: source.farTo)), (face.uv(at: source.from), face.uv(at: source.to)))
        }
        // Lay the tile onto a wall of full height so that it reads upright. On another side of a mirror, it lies there the way
        // it looks from the side that is being pulled.
        let owner = mesh.faces[edge.owner], area = owner.uvBounds
        let a = mesh.position(edge.from), b = mesh.position(edge.to), up = direction * tile
        var wall = Mesh(
            vertices: [a, b, b + up, a + up].map { Vertex(position: edge.side?($0) ?? $0) },
            faces: [Face(corners: continues ? SIMD4(1, 0, 3, 2) : SIMD4(0, 1, 2, 3), uv: .zero, sheet: owner.sheet)])
        if edge.side?.reverses == true { wall.flip([0]) }
        wall.fitTexture(of: 0, to: area)
        let uv = (0..<4).map { vertex in wall.faces[0].uv(at: wall.faces[0].indices.firstIndex(of: vertex)!) }
        return (owner, (uv[0], uv[1]), (uv[3], uv[2]))
    }

    /// The face that an edge belongs to, when it runs straight on in the direction of the pull.
    private func sourceBehind(_ edge: Rim) -> (face: Int, from: Int, to: Int, farFrom: Int, farTo: Int)? {
        let face = mesh.faces[edge.owner]
        guard face.count == 4, let corner = (0..<4).first(where: { face[$0] == edge.from && face[($0 + 1) % 4] == edge.to }) else { return nil }
        let farTo = (corner + 2) % 4, farFrom = (corner + 3) % 4
        let a = (mesh.position(edge.from) - mesh.position(face[farFrom])).normalizedOrZero
        let b = (mesh.position(edge.to) - mesh.position(face[farTo])).normalizedOrZero
        guard dot(a, direction) > 0.99, dot(b, direction) > 0.99 else { return nil }
        return (edge.owner, corner, (corner + 1) % 4, farFrom, farTo)
    }

    // MARK: Putting it together

    mutating func finish(faces selected: Set<Int>) -> (mesh: Mesh, faces: Set<Int>, edges: Set<Edge>) {
        // What moves has to be out of the way first, or it would meet itself.
        for face in removed.union(selected) { builder.drop(face) }
        for wall in walls { builder.add(wall, meeting: .join) }
        var numbers: [Int] = []
        for index in selected.sorted() {
            var face = mesh.faces[index]
            for corner in 0..<face.count { face[corner] = moved(face[corner]) }
            if let number = builder.add(face, meeting: .join) { numbers.append(number) }
        }
        return (builder.mesh, builder.numbers(of: numbers), [])
    }

    mutating func finish(edges rim: [Rim]) -> (mesh: Mesh, faces: Set<Int>, edges: Set<Edge>) {
        for wall in walls { builder.add(wall, meeting: .join) }
        let ends = rim.map { (builder.vertices[moved($0.from)].position, builder.vertices[moved($0.to)].position) }
        let mesh = builder.mesh
        // Numbers may have changed at the end, but places have not.
        let points = MeshBuilder(Mesh(vertices: mesh.vertices, faces: []))
        return (mesh, [], Set(ends.compactMap { a, b in
            guard let a = points.vertex(at: a), let b = points.vertex(at: b), a != b else { return nil }
            return Edge(a, b)
        }))
    }
}
