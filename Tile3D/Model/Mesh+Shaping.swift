import Foundation
import simd

nonisolated extension Mesh {
    // MARK: Closing gaps

    /// Fills the space between two lines of edges with rows of tiles. Returns the new faces. They look the same way as the tiles at the edges. Where
    /// several meet there, it goes by the preferred ones.
    @discardableResult
    mutating func bridge(_ edges: Set<Edge>, tile: Float, preferring preferred: Set<Int> = []) -> Set<Int> {
        let lines = lines(of: edges)
        guard lines.count == 2, var first = lines.first, var second = lines.last else { return [] }
        let table = EdgeTable(self)
        let areClosed = first.first == first.last && second.first == second.last
        func gap(_ a: [Int], _ b: [Int]) -> Float {
            (0..<min(a.count, b.count)).reduce(0) { $0 + simd_distance(position(a[$1]), position(b[$1 * (b.count - 1) / max(a.count - 1, 1)])) }
        }
        if first.count > second.count { swap(&first, &second) }
        var candidates = [second, Array(second.reversed())]
        if areClosed {
            candidates = candidates.flatMap { line in
                (0..<line.count - 1).map { start in
                    let turned = Array(line[start..<line.count - 1] + line[..<start])
                    return turned + [turned[0]]
                }
            }
        }
        second = candidates.min { gap(first, $0) < gap(first, $1) }!

        let uses = table.uses(of: Edge(first[0], first[1]))
        guard let use = uses.first(where: { preferred.contains($0.face) }) ?? uses.first else { return [] }
        let owner = faces[use.face]
        // The new surface runs against the edges of the old one, so both look the same way.
        let turns = owner[use.corner] == first[0]
        let start = faces.count
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> SIMD4<Int32> {
            turns ? SIMD4(Int32(b), Int32(a), Int32(d), Int32(c)) : SIMD4(Int32(a), Int32(b), Int32(c), Int32(d))
        }
        var plans: [SIMD4<Int32>] = [], points = vertices
        if first.count == second.count {
            let length = gap(first, second) / Float(first.count)
            let rows = max(Int((length / max(tile, 1e-3)).rounded()), 1)
            var last = first
            for row in 1...rows {
                var next = second
                if row < rows {
                    next = zip(first, second).map { a, b in
                        points.append(.mix(vertices[a], vertices[b], Float(row) / Float(rows)))
                        return points.count - 1
                    }
                    if areClosed { next[next.count - 1] = next[0] }
                }
                for index in 1..<first.count { plans.append(quad(last[index - 1], last[index], next[index], next[index - 1])) }
                last = next
            }
        } else {
            // Take the shorter diagonal each time.
            var a = 0, b = 0
            while a < first.count - 1 || b < second.count - 1 {
                let isLongWay = a == first.count - 1 || b < second.count - 1
                    && simd_distance(position(first[a]), position(second[b + 1])) < simd_distance(position(first[a + 1]), position(second[b]))
                var corners = isLongWay ? [first[a], second[b + 1], second[b]] : [first[a], first[a + 1], second[b]]
                if turns { corners.reverse() }
                plans.append(SIMD4(Int32(corners[0]), Int32(corners[1]), Int32(corners[2]), -1))
                if isLongWay { b += 1 } else { a += 1 }
            }
        }
        edit { vertices, faces in
            vertices = points
            faces += plans.map { Face(corners: $0, bone: owner.bone, isSmooth: owner.isSmooth, uv: .zero, sheet: owner.sheet) }
        }
        for face in start..<faces.count { fitTexture(of: face, to: owner.uvBounds) }
        weld()
        return Set(start..<faces.count)
    }

    /// Edges sorted into lines of points that hang together. A closed line ends where it starts.
    func lines(of edges: Set<Edge>) -> [[Int]] {
        var neighbors: [Int: [Int]] = [:]
        for edge in edges.sorted(by: { ($0.a, $0.b) < ($1.a, $1.b) }) {
            neighbors[edge.a, default: []].append(edge.b)
            neighbors[edge.b, default: []].append(edge.a)
        }
        var open = edges
        var result: [[Int]] = []
        let ends = neighbors.keys.sorted { (neighbors[$0]!.count == 2 ? 1 : 0, $0) < (neighbors[$1]!.count == 2 ? 1 : 0, $1) }
        for end in ends {
            var line = [end]
            while let next = neighbors[line.last!]!.first(where: { open.contains(Edge(line.last!, $0)) }) {
                open.remove(Edge(line.last!, next))
                line.append(next)
            }
            if line.count > 1 { result.append(line) }
        }
        return result
    }

    /// The points around the hole that an outer edge belongs to, in the order of a face that would close it.
    func hole(at edge: Edge) -> [Int]? {
        let table = EdgeTable(self)
        guard table.uses(of: edge).count == 1, let use = table.uses(of: edge).first else { return nil }
        var before: [Int: [Int]] = [:]
        for border in table.borders {
            let use = table.uses(of: border)[0], face = faces[use.face]
            before[face[(use.corner + 1) % face.count], default: []].append(face[use.corner])
        }
        let face = faces[use.face]
        var result = [face[(use.corner + 1) % face.count]]
        while let next = before[result.last!]?.popLast() {
            if next == result[0] { return result.count > 2 ? result : nil }
            result.append(next)
        }
        return nil
    }

    /// Closes a hole. Holes made of whole tiles are filled with whole tiles. They look like the tile beside the hole, or like another one. Returns the
    /// new faces.
    @discardableResult
    mutating func fill(_ hole: [Int], tile: Float, like other: Face? = nil) -> Set<Int> {
        guard hole.count > 2, let owner = other ?? EdgeTable(self).uses(of: Edge(hole[0], hole[1])).first.map({ faces[$0.face] }) else { return [] }
        let start = faces.count
        let points = hole.map { position($0) }
        let normal = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1], points[($1 + 1) % points.count]) }.normalizedOrZero
        guard normal != .zero else { return [] }
        let axes = Self.surfaceAxes(normal: normal)
        let flat = points.map { SIMD2(dot($0 - points[0], axes.right), dot($0 - points[0], axes.up)) }
        let isFlat = points.allSatisfy { abs(dot($0 - points[0], normal)) < 0.01 * tile }
        let isTiled = isFlat && points.indices.allSatisfy { index in
            let cell = flat[index] / tile
            return simd_distance(cell, cell.rounded(.toNearestOrAwayFromZero)) < 0.02
                && abs(simd_distance(points[index], points[(index + 1) % points.count]) - tile) < 0.02 * tile
        }
        if isTiled {
            let low = (flat.dropFirst().reduce(flat[0], simd_min) / tile).rounded(.toNearestOrAwayFromZero)
            let high = (flat.dropFirst().reduce(flat[0], simd_max) / tile).rounded(.toNearestOrAwayFromZero)
            for y in Int(low.y)..<Int(high.y) {
                for x in Int(low.x)..<Int(high.x) where Self.contains(SIMD2(Float(x) + 0.5, Float(y) + 0.5) * tile, in: flat) {
                    let corners = [SIMD2(x, y), SIMD2(x + 1, y), SIMD2(x + 1, y + 1), SIMD2(x, y + 1)].map {
                        points[0] + (axes.right * Float($0.x) + axes.up * Float($0.y)) * tile
                    }
                    guard let face = setFace(corners, uv: [.zero, .zero, .zero, .zero], sheet: owner.sheet) else { continue }
                    fitTexture(of: face, to: owner.uvBounds)
                    update(face: face) { ($0.bone, $0.isSmooth) = (owner.bone, owner.isSmooth) }
                }
            }
        } else if hole.count <= 4 {
            var face = Face(corners: SIMD4(repeating: -1), bone: owner.bone, isSmooth: owner.isSmooth, uv: .zero, sheet: owner.sheet)
            for (slot, vertex) in hole.enumerated() { face[slot] = vertex }
            edit { $1.append(face) }
            fitTexture(of: start, to: owner.uvBounds)
        } else {
            // One tile is laid over the whole hole.
            let low = flat.dropFirst().reduce(flat[0], simd_min), high = flat.dropFirst().reduce(flat[0], simd_max)
            let size = simd_max(high - low, SIMD2(repeating: 1e-5)), area = owner.uvBounds
            let corners = hole.indices.map { index in
                let place = (flat[index] - low) / size
                return FaceCorner(vertex: hole[index], uv: SIMD2(simd_mix(area.min.x, area.max.x, place.x), simd_mix(area.max.y, area.min.y, place.y)), tint: .white)
            }
            let pieces = Self.pieces(of: corners, from: owner) { position($0) }
            edit { $1 += pieces }
        }
        return Set(start..<faces.count)
    }

    // MARK: Beveling

    /// Replaces edges with slanted strips. Returns the new faces.
    @discardableResult
    mutating func bevel(_ selected: Set<Edge>, by amount: Float, mirror: Mirror? = nil) -> Set<Int> {
        guard let result = beveled(selected, by: amount, mirror: mirror) else { return [] }
        self = result.mesh
        // Somebody who bevels an edge by hand goes on with all of these tiles.
        edit { for index in $1.indices { $1[index].innerSides = 0 } }
        return Set(result.firstNew..<faces.count)
    }

    /// The same as a new mesh. With several segments, a bevel goes around the edge in an arc, and corners become a part of a ball. New
    /// tiles start at `firstNew`. Nil when there is nothing to do.
    func beveled(_ selected: Set<Edge>, by amount: Float, segments: Int = 1, mirror: Mirror? = nil) -> (mesh: Mesh, firstNew: Int)? {
        let table = EdgeTable(self)
        let sharp = selected.filter { table.uses(of: $0).count == 2 }
        guard !sharp.isEmpty, amount > 0 else { return nil }
        let ends = Set(sharp.flatMap { [$0.a, $0.b] }), segments = max(segments, 1)
        var vertices = vertices, points: [SIMD2<Int>: Int] = [:], result: [Face] = []
        /// Where a moved corner looks, which is how its tile did.
        var ways: [Int: SIMD3<Float>] = [:]
        var strips: [Edge: [(start: FaceCorner, end: FaceCorner, outer: (FaceCorner, FaceCorner), face: Int, from: Int, rank: SIMD3<Float>)]] = [:]
        /// Sides of the small openings that are left where strips meet, by the vertex that was there.
        var openings: [Int: [SIMD2<Int>]] = [:]
        var origins: [Int: (face: Int, corner: Int, rank: SIMD3<Float>)] = [:]

        func share(_ from: Int, _ to: Int) -> Float { min(amount / max(simd_distance(position(from), position(to)), 1e-5), 0.45) }
        /// A corner that moved along a side of its face.
        func along(_ index: Int, _ corner: Int, toward other: Int) -> FaceCorner {
            let face = faces[index], from = face[corner], to = face[other], share = share(from, to), key = SIMD2(from, to)
            var moved = FaceCorner.mix(face.corner(corner), face.corner(other), share)
            if points[key] == nil {
                points[key] = vertices.count
                ways[vertices.count] = normal(of: index)
                vertices.append(.mix(self.vertices[from], self.vertices[to], share))
            }
            moved.vertex = points[key]!
            return moved
        }

        for (index, face) in faces.enumerated() {
            let count = face.count
            guard face.indices.contains(where: ends.contains) else {
                result += [face]
                continue
            }
            let rank = mirror?.rank(center(of: index)) ?? .zero
            var emitted: [[FaceCorner]] = []
            for corner in 0..<count {
                let vertex = face[corner], before = (corner + count - 1) % count, after = (corner + 1) % count
                guard ends.contains(vertex) else {
                    emitted.append([face.corner(corner)])
                    continue
                }
                if origins[vertex].map({ Mirror.precedes(rank, $0.rank) }) ?? true { origins[vertex] = (index, corner, rank) }
                switch (sharp.contains(Edge(face[before], vertex)), sharp.contains(Edge(vertex, face[after]))) {
                case (false, false):
                    let a = along(index, corner, toward: before), b = along(index, corner, toward: after)
                    emitted.append([a, b])
                    openings[vertex, default: []].append(SIMD2(b.vertex, a.vertex))
                case (true, false): emitted.append([along(index, corner, toward: after)])
                case (false, true): emitted.append([along(index, corner, toward: before)])
                case (true, true):
                    // Both sides move in, so the corner moves along both.
                    let a = share(vertex, face[before]), b = share(vertex, face[after])
                    let here = face.corner(corner), first = face.corner(before), second = face.corner(after)
                    var moved = here
                    moved.uv += (first.uv - here.uv) * a + (second.uv - here.uv) * b
                    var copy = self.vertices[vertex]
                    copy.position += (position(first.vertex) - copy.position) * a + (position(second.vertex) - copy.position) * b
                    moved.vertex = vertices.count
                    ways[vertices.count] = normal(of: index)
                    vertices.append(copy)
                    emitted.append([moved])
                }
            }
            for corner in 0..<count {
                let after = (corner + 1) % count, edge = Edge(face[corner], face[after])
                guard sharp.contains(edge) else { continue }
                strips[edge, default: []].append((emitted[corner].last!, emitted[after].first!, (face.corner(corner), face.corner(after)), index, face[corner], rank))
            }
            let outline = emitted.flatMap(\.self)
            result += Self.pieces(of: outline, from: face, mirror: mirror) { vertices[$0].position }.map { $0.hidingSides(within: outline.map(\.vertex)) }
        }

        /// The points on the way from one moved corner to another one. Two strips that go on from each other share them.
        var arcs: [SIMD2<Int>: [Int]] = [:]
        func arc(_ from: Int, _ to: Int) -> [Int] {
            guard segments > 1, from != to else { return [] }
            let key = SIMD2(min(from, to), max(from, to))
            if arcs[key] == nil {
                let a = vertices[key.x], b = vertices[key.y], ball = Ball(around: [a.position, b.position], looking: [ways[key.x] ?? .up, ways[key.y] ?? .up])
                arcs[key] = (1..<segments).map { step in
                    let share = Float(step) / Float(segments)
                    var point = Vertex.mix(a, b, share)
                    point.position = ball.between(0, 1, share)
                    ways[vertices.count] = ball.way(0, 1, share)
                    vertices.append(point)
                    return vertices.count - 1
                }
            }
            return from == key.x ? arcs[key]! : arcs[key]!.reversed()
        }

        let firstNew = result.count
        for (edge, sides) in strips.sorted(by: { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }) where sides.count == 2 {
            let (near, far) = Mirror.precedes(sides[1].rank, sides[0].rank) ? (sides[1], sides[0]) : (sides[0], sides[1])
            let start = [near.start.vertex] + arc(near.start.vertex, far.end.vertex) + [far.end.vertex], end = [near.end.vertex] + arc(near.end.vertex, far.start.vertex) + [far.start.vertex]
            /// The strips show the band that was cut off the first face.
            func corner(_ inner: FaceCorner, _ outer: FaceCorner, _ vertices: [Int], _ step: Int) -> FaceCorner {
                var corner = step == 0 ? inner : step == segments ? outer : FaceCorner.mix(inner, outer, Float(step) / Float(segments))
                corner.vertex = vertices[step]
                return corner
            }
            for step in 0..<segments {
                var strip = Face([
                    corner(near.end, near.outer.1, end, step), corner(near.start, near.outer.0, start, step),
                    corner(near.start, near.outer.0, start, step + 1), corner(near.end, near.outer.1, end, step + 1)
                ], from: faces[near.face])
                strip.innerSides = (step > 0 ? 0b0001 : 0) | (step < segments - 1 ? 0b0100 : 0)
                result += [strip]
            }
            for step in 0..<segments {
                openings[near.from, default: []].append(SIMD2(start[step + 1], start[step]))
                openings[near.from == edge.a ? edge.b : edge.a, default: []].append(SIMD2(end[step], end[step + 1]))
            }
        }
        for (vertex, sides) in openings.sorted(by: { $0.key < $1.key }) {
            guard let origin = origins[vertex] else { continue }
            // Where a bevel just goes on, its two strips meet, and nothing is open.
            let all = Set(sides)
            var next = Dictionary(sides.filter { !all.contains(SIMD2($0.y, $0.x)) }.map { ($0.x, $0.y) }) { first, _ in first }
            for first in sides.map(\.x) where next[first] != nil {
                var ring = [first]
                while let following = next.removeValue(forKey: ring.last!), following != first { ring.append(following) }
                guard ring.count > 2 else { continue }
                result += cap(ring, segments: segments, ways: ways, origin: (origin.face, origin.corner), mirror: mirror, &vertices)
            }
        }
        var mesh = Mesh(vertices: vertices, faces: result)
        mesh.removeUnusedVertices()
        return (mesh, firstNew)
    }

    /// Closes the opening where the strips of several edges meet. It shows what the tile there shows close to its corner.
    private func cap(_ ring: [Int], segments: Int, ways: [Int: SIMD3<Float>], origin: (face: Int, corner: Int), mirror: Mirror?, _ vertices: inout [Vertex]) -> [Face] {
        let face = faces[origin.face], tip = face.corner(origin.corner), middle = (face.uvBounds.min + face.uvBounds.max) / 2
        let length = simd_distance(position(face[origin.corner]), position(face[(origin.corner + 1) % face.count]))
        let start = vertices[ring[0]].position, reach = min(simd_distance(start, position(face[origin.corner])) / max(length, 1e-5), 0.45)
        /// A place on the ring, or closer to the middle of the cap.
        func corner(_ vertex: Int, _ index: Int, depth: Float) -> FaceCorner {
            let turn = Float(index) / Float(ring.count) * 2 * .pi
            var corner = tip
            corner.uv = tip.uv + (middle - tip.uv) * reach * (1 + 0.8 * (1 - depth) * SIMD2(cos(turn), sin(turn)))
            corner.vertex = vertex
            return corner
        }
        let rim = ring.enumerated().map { corner($1, $0, depth: 0) }
        guard segments > 1 else {
            return Self.pieces(of: rim, from: face, mirror: mirror) { vertices[$0].position }.map { $0.hidingSides(within: ring) }
        }

        // A part of a ball, in rings around its middle.
        let ball = Ball(around: ring.map { vertices[$0].position }, looking: ring.map { ways[$0] ?? .up }), depth = (segments + 1) / 2
        var result: [Face] = [], outer = rim
        for step in 1..<depth {
            let share = Float(step) / Float(depth)
            let inner = ring.indices.map { index -> FaceCorner in
                var point = vertices[ring[index]]
                point.position = ball.towardMiddle(index, share)
                vertices.append(point)
                return corner(vertices.count - 1, index, depth: share)
            }
            for index in ring.indices {
                let next = (index + 1) % ring.count
                var piece = Face([outer[index], outer[next], inner[next], inner[index]], from: face)
                piece.innerSides = step == 1 ? 0b1110 : 0b1111
                result.append(piece)
            }
            outer = inner
        }
        var top = vertices[ring[0]]
        top.position = ball.middle
        vertices.append(top)
        let tipCorner = corner(vertices.count - 1, 0, depth: 1), rimBit: UInt8 = depth == 1 ? 0 : 1
        // Two sides at a time make a tile with four corners. The strips begin at every second one then. It starts between both sides, because tiles
        // are divided there, and the other way would leave a sliver.
        let isEven = ring.count % 2 == 0 && segments % 2 == 0
        for index in stride(from: 0, to: ring.count, by: isEven ? 2 : 1) {
            let first = outer[index], second = outer[(index + 1) % ring.count]
            var piece = Face(isEven ? [first, second, tipCorner, outer[(index + ring.count - 1) % ring.count]] : [first, second, tipCorner], from: face)
            piece.innerSides = isEven ? 0b0110 | rimBit | rimBit << 3 : 0b0110 | rimBit
            result.append(piece)
        }
        return result
    }

    /// The ball that fits some points best, when it is known where the surface looks at each of them.
    private struct Ball {
        private let points: [SIMD3<Float>]
        private let ways: [SIMD3<Float>]
        private let center: SIMD3<Float>
        /// Below zero when the surface looks to the inside, such as in a corner of a room.
        private let radius: Float
        private let up: SIMD3<Float>

        init(around points: [SIMD3<Float>], looking ways: [SIMD3<Float>]) {
            let count = Float(points.count), middle = points.reduce(.zero, +) / count, way = ways.reduce(.zero, +) / count
            let spread = ways.reduce(Float(0)) { $0 + simd_length_squared($1 - way) }
            let slope = zip(points, ways).reduce(Float(0)) { $0 + dot($1.0 - middle, $1.1 - way) }
            // Something nearly flat would need a huge ball, which gets nowhere closer to the points.
            let reach = points.map { simd_distance($0, middle) }.max() ?? 0, fits = spread > 1e-4 ? slope / spread : 0
            (self.points, self.ways, radius, up) = (points, ways, abs(fits) < reach * 20 ? fits : 0, way.normalizedOrZero)
            center = middle - way * radius
        }

        private static func turn(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ share: Float) -> SIMD3<Float> {
            let angle = acos(min(max(dot(a, b), -1), 1))
            guard angle > 1e-3, angle < .pi - 1e-3 else { return simd_mix(a, b, SIMD3(repeating: share)) }
            return (a * sin((1 - share) * angle) + b * sin(share * angle)) / sin(angle)
        }

        func way(_ a: Int, _ b: Int, _ share: Float) -> SIMD3<Float> { Self.turn(ways[a], ways[b], share).normalizedOrZero }

        /// How far a point is from where the ball has it.
        private func rest(_ index: Int) -> SIMD3<Float> { points[index] - center - ways[index] * radius }

        func between(_ a: Int, _ b: Int, _ share: Float) -> SIMD3<Float> {
            center + Self.turn(ways[a], ways[b], share) * radius + simd_mix(rest(a), rest(b), SIMD3(repeating: share))
        }

        func towardMiddle(_ index: Int, _ share: Float) -> SIMD3<Float> { center + Self.turn(ways[index], up, share) * radius + rest(index) * (1 - share) }

        var middle: SIMD3<Float> { center + up * radius }
    }
}

private nonisolated extension Face {
    /// Marks sides that are no part of the outline that the tile was divided from.
    func hidingSides(within outline: [Int]) -> Face {
        var result = self
        for side in 0..<count {
            guard let place = outline.firstIndex(of: self[side]) else { continue }
            let next = self[(side + 1) % count]
            if outline[(place + 1) % outline.count] != next { result.innerSides |= 1 << side }
        }
        return result
    }
}
