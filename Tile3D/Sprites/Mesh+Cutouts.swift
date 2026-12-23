import Foundation
import simd

/// Cutting pictures out of the tiles that show them.
nonisolated extension Mesh {
    /// Puts pieces in the place of tiles that have clear pixels, and leaves those pixels out. Everything looks the same as before. Tiles beside them
    /// get a corner wherever a piece has one on their edge. Tells what has become of some of the tiles.
    @discardableResult
    mutating func trim(_ tiles: Set<Int>, on sheets: [Sheet], following some: Set<Int> = []) -> Set<Int> { cut(tiles, on: sheets, least: 1, following: some) }

    /// Gives tiles some thickness. Their back stays where they were, and what they show moves to the front. The result is a part of its own.
    /// Tells where the front of some of the tiles is.
    @discardableResult
    mutating func makeSolid(_ tiles: Set<Int>, depth: Float, on sheets: [Sheet], following some: Set<Int> = []) -> Set<Int> {
        var flat = extracting(tiles)
        let sorted = tiles.sorted(), followed = Set(sorted.indices.filter { some.contains(sorted[$0]) })
        // Everything becomes as large as possible, also what has no clear pixel.
        let front = flat.cut(Set(flat.faces.indices), on: sheets, least: nil, following: followed), body = flat.thickened(Array(flat.faces.indices)) { $0 * depth }
        removeFaces(tiles)
        append(body)
        return Set(front.map { faces.count - body.faces.count + $0 })
    }

    /// `least` is how much of a pixel has to be there at least. Without it, half of one is enough, and all of the tiles are divided anew.
    private mutating func cut(_ tiles: Set<Int>, on sheets: [Sheet], least: UInt8?, following some: Set<Int>) -> Set<Int> {
        let table = EdgeTable(self), found = patches(among: tiles, on: sheets, table, least: least).filter { least == nil || $0.hasClearPixels }
        guard !found.isEmpty else { return some }
        let marks = marks(of: found, table), isCut = Set(found.flatMap(\.faces))
        let held = found.reduce(into: Set(faces.indices.lazy.filter { !isCut.contains($0) }.flatMap { [faces] in faces[$0].indices })) { $0.formUnion($1.points) }
        // Whatever is next to them only gets new corners. Nothing of it is clear then.
        let neighbors = marks.isEmpty ? [] : faces.indices.filter { index in !isCut.contains(index) && faces[index].edges.contains { marks[$0] != nil } }
        let patches = found.map { stopping($0, at: marks, held, on: sheets, least: least) } + neighbors.compactMap { index in
            patch([index], on: sheets, least: 0).map { stopping($0, at: marks, [], on: sheets, least: 0) }
        }

        var points = vertices, onEdges: [Edge: [(share: Float, vertex: Int)]] = [:], pieces: [Int: [Face]] = [:], isFollowed = some
        for patch in patches {
            func vertex(at place: SIMD2<Float>) -> Int {
                if let corner = patch.corners[place] { return corner }
                func add() -> Int {
                    points.append(sample(patch, at: place).vertex)
                    return points.count - 1
                }
                for border in patch.borders where marks[border.edge] != nil {
                    guard let share = TilePatch.share(of: place, from: border.from, to: border.to) else { continue }
                    if let known = onEdges[border.edge]?.first(where: { abs($0.share - share) < 1e-3 }) { return known.vertex }
                    let new = add()
                    onEdges[border.edge, default: []].append((share, new))
                    return new
                }
                return add()
            }
            let numbers = patch.shape.points.map(vertex), first = patch.faces[0], isMirrored = dot(patch.plane.normal, normal(of: first)) < 0
            pieces[first] = patch.shape.pieces.map { piece in
                var face = Face(piece.map { FaceCorner(vertex: numbers[$0], uv: patch.shape.points[$0], tint: sample(patch, at: patch.shape.points[$0]).tint) }, from: faces[first])
                if isMirrored { face.reverse() }
                return face
            }
            for face in patch.faces.dropFirst() { pieces[face] = [] }
            if patch.faces.contains(where: some.contains) { isFollowed.insert(first) }
        }

        // Whatever comes later is on top, so everything keeps its turn.
        var result: [Face] = [], numbers: Set<Int> = []
        for (index, face) in faces.enumerated() {
            let own = pieces[index] ?? divided(face, at: onEdges, points)
            if isFollowed.contains(index) { numbers.formUnion(result.count..<result.count + own.count) }
            result += own
        }
        edit { ($0, $1) = (points, result) }
        removeUnusedVertices()
        return numbers
    }

    // MARK: Patches

    /// Leaves out tiles that do not follow the lines between pixels.
    private func patches(among selected: Set<Int>, on sheets: [Sheet], _ table: EdgeTable, least: UInt8?) -> [TilePatch] {
        continuousTiles(among: selected.filter(faces.indices.contains).sorted(), table).flatMap { group in
            patch(group, on: sheets, least: least).map { [$0] } ?? group.compactMap { patch([$0], on: sheets, least: least) }
        }
    }

    private func patch(_ tiles: [Int], on sheets: [Sheet], least: UInt8?, stops: [SIMD2<Float>] = []) -> TilePatch? {
        sheets.first { $0.id == faces[tiles[0]].sheet }.flatMap { TilePatch(tiles, of: self, on: $0, least: least, stops: stops) }
    }

    /// The points that patches have on the edges around them, as shares of the way along each edge.
    private func marks(of patches: [TilePatch], _ table: EdgeTable) -> [Edge: [Float]] {
        var result: [Edge: [Float]] = [:]
        for patch in patches {
            for border in patch.borders where table.uses(of: border.edge).count > 1 {
                for point in patch.shape.points {
                    guard let share = TilePatch.share(of: point, from: border.from, to: border.to), result[border.edge]?.contains(where: { abs($0 - share) < 1e-3 }) != true else { continue }
                    result[border.edge, default: []].append(share)
                }
            }
        }
        return result
    }

    /// The same patch with a point wherever something beside it has one: on a common edge, or right at a corner of a tile.
    private func stopping(_ patch: TilePatch, at marks: [Edge: [Float]], _ held: Set<Int>, on sheets: [Sheet], least: UInt8?) -> TilePatch {
        let corners = patch.corners.filter { held.contains($0.value) }.map(\.key)
        let stops = (corners + patch.borders.flatMap { border in
            (marks[border.edge] ?? []).map { TilePatch.settled(simd_mix(border.from, border.to, SIMD2(repeating: $0))) }
        }).filter { stop in !patch.shape.points.contains { simd_distance($0, stop) < 0.05 } }
        return stops.isEmpty ? patch : self.patch(patch.faces, on: sheets, least: least, stops: stops) ?? patch
    }

    /// What there is at a place of a picture, between the corners of the tile that shows it.
    private func sample(_ patch: TilePatch, at place: SIMD2<Float>) -> (vertex: Vertex, tint: RGBA) {
        let plain = Vertex(position: patch.plane(place))
        for index in patch.isPlain ? [] : patch.faces {
            let face = faces[index]
            for (a, b, c) in face.triangles {
                let start = face.uv(at: a), first = face.uv(at: b) - start, second = face.uv(at: c) - start, area = cross(first, second).z
                let v = cross(place - start, second).z / area, w = cross(first, place - start).z / area
                guard min(v, w, 1 - v - w) > -1e-3 else { continue }
                let share = w < 1 ? v / (1 - w) : 0
                var vertex = Vertex.mix(.mix(vertices[face[a]], vertices[face[b]], share), vertices[face[c]], w)
                vertex.position = plain.position
                return (vertex, face.tint(at: a).mixed(with: face.tint(at: b), share).mixed(with: face.tint(at: c), w))
            }
        }
        return (plain, .white)
    }

    /// A tile with corners at the points that others have on its edges.
    private func divided(_ face: Face, at onEdges: [Edge: [(share: Float, vertex: Int)]], _ points: [Vertex]) -> [Face] {
        guard !onEdges.isEmpty, face.edges.contains(where: { onEdges[$0] != nil }) else { return [face] }
        var outline: [FaceCorner] = []
        for corner in 0..<face.count {
            let next = (corner + 1) % face.count, edge = Edge(face[corner], face[next]), isForward = edge.a == face[corner]
            outline.append(face.corner(corner))
            let own = (onEdges[edge] ?? []).map { (share: isForward ? $0.share : 1 - $0.share, vertex: $0.vertex) }.sorted { $0.share < $1.share }
            for point in own {
                var middle = FaceCorner.mix(face.corner(corner), face.corner(next), point.share)
                middle.vertex = point.vertex
                outline.append(middle)
            }
        }
        return Self.pieces(of: outline, from: face) { points[$0].position }
    }
}
