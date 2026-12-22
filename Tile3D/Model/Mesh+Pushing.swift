import Foundation
import simd

nonisolated extension Mesh {
    /// Pulls faces out of the surface, or pushes them into it, and returns their new numbers.
    ///
    /// New sides are built in rows of whole tiles that continue the walls next to them. Walls that are in the way get
    /// shorter. Faces that end up back to back vanish, so pushing through a wall leaves a hole.
    @discardableResult
    mutating func push(_ selected: Set<Int>, by offset: SIMD3<Float>, tile: Float) -> Set<Int> {
        let selected = selected.filter(faces.indices.contains)
        let distance = simd_length(offset)
        guard distance > Self.weldDistance, !selected.isEmpty else { return selected }
        let edges = EdgeTable(self)
        var rim: [Rim] = []
        for index in selected.sorted() {
            let face = faces[index]
            for corner in 0..<face.count {
                let from = face[corner], to = face[(corner + 1) % face.count]
                let isShared = edges.uses(of: Edge(from, to)).contains { $0.face != index && selected.contains($0.face) }
                if !isShared { rim.append(Rim(from: from, to: to, owner: index)) }
            }
        }
        var pull = Pull(mesh: self, edges: edges, offset: offset, distance: distance, tile: tile)
        for edge in rim { pull.trim(edge, avoiding: selected) }
        for edge in rim { pull.build(edge, continues: false) }
        return pull.finish(moving: selected, into: &self)
    }

    /// Grows new faces from the outer edges of a surface. Returns the new outer edges.
    mutating func extend(_ selected: Set<Edge>, by offset: SIMD3<Float>, tile: Float) -> Set<Edge> {
        let distance = simd_length(offset)
        guard distance > Self.weldDistance else { return selected }
        let edges = EdgeTable(self)
        var pull = Pull(mesh: self, edges: edges, offset: offset, distance: distance, tile: tile)
        var result: Set<Edge> = []
        for edge in selected.sorted(by: { ($0.a, $0.b) < ($1.a, $1.b) }) {
            guard let use = edges.uses(of: edge).first else { continue }
            let face = faces[use.face]
            let from = face[use.corner], to = face[(use.corner + 1) % face.count]
            pull.build(Rim(from: from, to: to, owner: use.face), continues: true)
            result.insert(Edge(pull.moved(from), pull.moved(to)))
        }
        return pull.finish(edges: result, into: &self)
    }

    /// The direction that continues the surface past an outer edge.
    func outward(of edge: Edge, in edges: EdgeTable) -> SIMD3<Float> {
        guard let use = edges.uses(of: edge).first else { return .zero }
        let face = faces[use.face]
        let along = position(face[(use.corner + 1) % face.count]) - position(face[use.corner])
        return cross(along, normal(of: use.face)).normalizedOrZero
    }
}

/// A side of a face that has to follow when the face moves.
private nonisolated struct Rim {
    var from: Int
    var to: Int
    var owner: Int
}

private nonisolated struct Pull {
    let mesh: Mesh
    let edges: EdgeTable
    let offset: SIMD3<Float>
    let distance: Float
    let tile: Float
    let direction: SIMD3<Float>
    private var vertices: [Vertex]
    private var added: [Face] = []
    private var removed: Set<Int> = []
    private var changed: [Int: Face] = [:]
    /// Copies of a corner on its way, by row. The last row is where the corner ends up.
    private var copies: [SIMD2<Int>: Int] = [:]
    /// How much of the way was covered by walls that are now shorter, by edge.
    private var covered: [SIMD2<Int>: Float] = [:]

    init(mesh: Mesh, edges: EdgeTable, offset: SIMD3<Float>, distance: Float, tile: Float) {
        (self.mesh, self.edges, self.offset, self.distance) = (mesh, edges, offset, distance)
        self.tile = tile > 0 ? tile : distance
        direction = offset / distance
        vertices = mesh.vertices
    }

    private var rows: Int { min(max(Int((distance / tile - 1e-3).rounded(.up)), 1), 512) }

    /// The copy of a corner at the end of a row. Row 0 is the corner itself.
    private mutating func copy(_ vertex: Int, row: Int) -> Int {
        guard row > 0 else { return vertex }
        let key = SIMD2(vertex, row)
        if let known = copies[key] { return known }
        var copy = mesh.vertices[vertex]
        copy.position += row == rows ? offset : direction * (Float(row) * tile)
        vertices.append(copy)
        copies[key] = vertices.count - 1
        return vertices.count - 1
    }

    mutating func moved(_ vertex: Int) -> Int { copy(vertex, row: rows) }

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
                current = Rim(from: face[(wall.corner + 2) % 4], to: face[(wall.corner + 3) % 4], owner: edge.owner)
                left -= wall.length
            } else {
                let share = left / wall.length
                var shorter = face
                shorter.set(FaceCorner.mix(face.corner(wall.corner), face.corner((wall.corner + 3) % 4), share), at: wall.corner)
                shorter.set(FaceCorner.mix(face.corner((wall.corner + 1) % 4), face.corner((wall.corner + 2) % 4), share), at: (wall.corner + 1) % 4)
                shorter[wall.corner] = moved(edge.to)
                shorter[(wall.corner + 1) % 4] = moved(edge.from)
                changed[wall.face] = shorter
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
            var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: pattern.sheet)
            let corners = [
                (copy(edge.from, row: row), pattern.start.from), (copy(edge.to, row: row), pattern.start.to),
                (copy(edge.to, row: row + 1), simd_mix(pattern.start.to, pattern.end.to, SIMD2(repeating: share))),
                (copy(edge.from, row: row + 1), simd_mix(pattern.start.from, pattern.end.from, SIMD2(repeating: share)))
            ]
            for (slot, corner) in (continues ? [corners[1], corners[0], corners[3], corners[2]] : corners).enumerated() {
                face[slot] = corner.0
                face.setUV(corner.1, at: slot)
            }
            added.append(face)
        }
    }

    private typealias Side = (from: SIMD2<Float>, to: SIMD2<Float>)

    /// What one full row shows: the tile of the wall behind the edge, or else the tile of the face that moves.
    private func pattern(for edge: Rim, continues: Bool) -> (sheet: UUID, start: Side, end: Side) {
        let source = continues ? sourceBehind(edge) : wall(from: edge, along: -direction, avoiding: [edge.owner])
            .map { (face: $0.face, from: ($0.corner + 1) % 4, to: $0.corner, farFrom: ($0.corner + 2) % 4, farTo: ($0.corner + 3) % 4) }
        if let source {
            let face = mesh.faces[source.face]
            return (face.sheet, (face.uv(at: source.farFrom), face.uv(at: source.farTo)), (face.uv(at: source.from), face.uv(at: source.to)))
        }
        // Lay the tile onto a wall of full height so that it reads upright.
        let owner = mesh.faces[edge.owner], area = owner.uvBounds
        let a = mesh.position(edge.from), b = mesh.position(edge.to), up = direction * tile
        var wall = Mesh(
            vertices: [a, b, b + up, a + up].map { Vertex(position: $0) },
            faces: [Face(corners: continues ? SIMD4(1, 0, 3, 2) : SIMD4(0, 1, 2, 3), uv: .zero, sheet: owner.sheet)])
        wall.fitTexture(of: 0, to: area)
        let uv = (0..<4).map { vertex in wall.faces[0].uv(at: wall.faces[0].indices.firstIndex(of: vertex)!) }
        return (owner.sheet, (uv[0], uv[1]), (uv[3], uv[2]))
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

    private mutating func assemble(moving selected: Set<Int>, into mesh: inout Mesh) -> (faces: [Int?], vertices: [Int]) {
        var kept: [Face] = [], oldFaces: [Int] = []
        for (index, face) in self.mesh.faces.enumerated() where !removed.contains(index) && !selected.contains(index) {
            kept.append(changed[index] ?? face)
            oldFaces.append(index)
        }
        var builder = MeshBuilder(Mesh(vertices: self.mesh.vertices, faces: kept))
        var map: [Int] = []
        for (index, vertex) in vertices.enumerated() {
            // Corners that were there before keep their number, even when two of them share a place.
            map.append(index < self.mesh.vertices.count ? index : builder.vertex(vertex))
        }
        func placed(_ face: Face) -> Face {
            var face = face
            for corner in 0..<face.count { face[corner] = map[face[corner]] }
            return face
        }
        // Walls that were shortened still point at copies.
        for (slot, index) in oldFaces.enumerated() where changed[index] != nil {
            builder.drop(slot)
        }
        var numbers = [Int?](repeating: nil, count: self.mesh.faces.count)
        for (slot, index) in oldFaces.enumerated() where changed[index] == nil { numbers[index] = slot }
        for (index, face) in changed.sorted(by: { $0.key < $1.key }) where !removed.contains(index) { numbers[index] = builder.add(placed(face), meeting: .join) }
        for face in added { builder.add(placed(face), meeting: .join) }
        for index in selected.sorted() {
            var face = self.mesh.faces[index]
            for corner in 0..<face.count { face[corner] = moved(face[corner]) }
            // Corners inside the selection were not copied yet.
            while map.count < vertices.count { map.append(builder.vertex(vertices[map.count])) }
            numbers[index] = builder.add(placed(face), meeting: .join)
        }
        let final = builder.faceMap
        mesh = builder.mesh
        return (numbers.map { $0.flatMap { final[$0] } }, map)
    }

    mutating func finish(moving selected: Set<Int>, into mesh: inout Mesh) -> Set<Int> {
        let map = assemble(moving: selected, into: &mesh).faces
        return Set(selected.compactMap { map[$0] })
    }

    mutating func finish(edges: Set<Edge>, into mesh: inout Mesh) -> Set<Edge> {
        let places = edges.map { (vertices[$0.a].position, vertices[$0.b].position) }
        _ = assemble(moving: [], into: &mesh)
        var points = PointIndex(capacity: mesh.vertices.count)
        for (index, vertex) in mesh.vertices.enumerated() { points.insert(index, at: vertex.position) }
        return Set(places.compactMap { a, b in
            guard let a = points.find(a), let b = points.find(b), a != b else { return nil }
            return Edge(a, b)
        })
    }
}
