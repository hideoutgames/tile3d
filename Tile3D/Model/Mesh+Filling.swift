import simd

/// Closing what is open between some tiles, or between some points.
nonisolated extension Mesh {
    // MARK: Between tiles

    /// Fills what is empty between some tiles, and returns the new ones. In a plane, that is everything that is missing in the rectangle around them.
    /// Otherwise it is the holes that they are around, or else the gaps between groups of them.
    @discardableResult
    mutating func fill(between selected: Set<Int>, tile: Float) -> Set<Int> {
        let selected = selected.filter(faces.indices.contains)
        guard let first = selected.min() else { return [] }
        var made = fillPlane(of: selected, like: first)
        if made.isEmpty { made = fillHoles(around: selected, tile: tile) }
        return made.isEmpty ? connect(groups(of: selected), tile: tile) : made
    }

    /// Tiles of the same size in one plane make a grid. Whatever is missing between them shows the picture of the closest one.
    private mutating func fillPlane(of selected: Set<Int>, like first: Int) -> Set<Int> {
        let corners = positions(of: first), normal = normal(of: first)
        guard corners.count == 4 else { return [] }
        let start = corners[0], right = corners[1] - start, up = corners[3] - start, width = simd_length_squared(right), height = simd_length_squared(up)
        let least = min(width, height).squareRoot()
        guard least > Self.weldDistance * 4, abs(dot(right, up)) < 0.01 * least * least, simd_distance(corners[2], corners[1] + up) < Self.weldDistance * 4 else { return [] }
        /// A place in the plane, counted in tiles.
        func place(_ point: SIMD3<Float>) -> SIMD2<Float> { SIMD2(dot(point - start, right) / width, dot(point - start, up) / height) }
        func isInPlane(_ face: Int) -> Bool { dot(self.normal(of: face), normal) > 0.999 && positions(of: face).allSatisfy { abs(dot($0 - start, normal)) < 0.01 * least } }
        func cell(_ face: Int) -> SIMD2<Int>? {
            guard faces[face].count == 4 else { return nil }
            let places = positions(of: face).map(place), low = places.reduce(places[0], simd_min), cell = low.rounded(.toNearestOrAwayFromZero)
            let isWhole = places.allSatisfy { point in simd_distance(point, simd_clamp(point.rounded(.toNearestOrAwayFromZero), cell, cell + 1)) < 0.02 } && Set(places.map { SIMD2<Int>($0.rounded(.toNearestOrAwayFromZero)) }).count == 4
            return isWhole ? SIMD2<Int>(cell) : nil
        }
        var known: [(cell: SIMD2<Int>, face: Int)] = []
        for face in selected.sorted() {
            guard isInPlane(face), let cell = cell(face) else { return [] }
            known.append((cell, face))
        }
        let low = known.reduce(known[0].cell) { pointwiseMin($0, $1.cell) }, high = known.reduce(known[0].cell) { pointwiseMax($0, $1.cell) }, size = high &- low &+ 1
        guard size.x * size.y > known.count, size.x <= 512, size.y <= 512, size.x * size.y <= 16_384 else { return [] }

        // Others may be there already, also larger or smaller ones.
        var taken = Set(known.map(\.cell)), others: [[SIMD2<Float>]] = []
        for face in faces.indices where !selected.contains(face) && isInPlane(face) { if let cell = cell(face) { taken.insert(cell) } else { others.append(positions(of: face).map(place)) } }
        var points = PointIndex(capacity: vertices.count), new = vertices, result = faces
        for (index, vertex) in vertices.enumerated() { points.insert(index, at: vertex.position) }
        for y in low.y...high.y {
            for x in low.x...high.x where !taken.contains(SIMD2(x, y)) {
                let middle = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                guard !others.contains(where: { Self.contains(middle, in: $0) }) else { continue }
                func gap(_ cell: SIMD2<Int>) -> Int { (cell.x - x) * (cell.x - x) + (cell.y - y) * (cell.y - y) }
                let closest = known.min { (gap($0.cell), $0.face) < (gap($1.cell), $1.face) }!, way = right * Float(x - closest.cell.x) + up * Float(y - closest.cell.y)
                var face = faces[closest.face]
                for corner in 0..<4 {
                    var vertex = vertices[face[corner]]
                    vertex.position = (vertex.position + way).settled
                    if let there = points.find(vertex.position) { face[corner] = there } else {
                        points.insert(new.count, at: vertex.position)
                        face[corner] = new.count
                        new.append(vertex)
                    }
                }
                result.append(face)
            }
        }
        let start0 = faces.count
        guard result.count > start0 else { return [] }
        edit { ($0, $1) = (new, result) }
        return Set(start0..<faces.count)
    }

    /// Closes every hole whose whole rim belongs to some tiles.
    private mutating func fillHoles(around selected: Set<Int>, tile: Float) -> Set<Int> {
        let edges = Set(selected.flatMap { faces[$0].edges }), table = EdgeTable(self)
        var open = edges.filter { table.uses(of: $0).count == 1 }, holes: [[Int]] = []
        while let edge = open.min(by: { ($0.a, $0.b) < ($1.a, $1.b) }), holes.count < 64 {
            open.remove(edge)
            guard let hole = hole(at: edge) else { continue }
            let rim = hole.indices.map { Edge(hole[$0], hole[($0 + 1) % hole.count]) }
            open.subtract(rim)
            if edges.isSuperset(of: rim), !isOutline(hole, table) { holes.append(hole) }
        }
        return holes.reduce(into: []) { $0.formUnion(fill($1, tile: tile)) }
    }

    /// The outline of a floor looks like a hole from below, but nothing is missing there.
    private func isOutline(_ hole: [Int], _ table: EdgeTable) -> Bool {
        let points = hole.map(position)
        let way = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1] - points[0], points[($1 + 1) % points.count] - points[0]) }.normalizedOrZero
        let around = hole.indices.reduce(SIMD3<Float>.zero) { sum, index in
            sum + (table.uses(of: Edge(hole[index], hole[(index + 1) % hole.count])).first.map { normal(of: $0.face) } ?? .zero)
        }.normalizedOrZero
        return way == .zero || dot(way, around) < -0.7
    }

    // MARK: Between groups

    /// Tiles that share a point with each other are one group. By the places of their corners, because numbers change on the way.
    private func groups(of selected: Set<Int>) -> [[[SIMD3<Float>]]] {
        var owner: [Int: Int] = [:], parents: [Int] = []
        func root(_ index: Int) -> Int {
            var index = index
            while parents[index] != index { index = parents[index] }
            return index
        }
        let sorted = selected.sorted()
        for (index, face) in sorted.enumerated() {
            parents.append(index)
            for point in faces[face].indices {
                if let other = owner[point] { parents[root(other)] = root(index) } else { owner[point] = index }
            }
        }
        var groups: [Int: [[SIMD3<Float>]]] = [:], order: [Int] = []
        for (index, face) in sorted.enumerated() {
            let root = root(index)
            if groups[root] == nil { order.append(root) }
            groups[root, default: []].append(positions(of: face))
        }
        return order.map { groups[$0]! }
    }

    /// Joins every group with the one that is closest, until all of them hang together.
    private mutating func connect(_ groups: [[[SIMD3<Float>]]], tile: Float) -> Set<Int> {
        guard 2...64 ~= groups.count else { return [] }
        let middles = groups.map { group in group.map { $0.reduce(.zero, +) / Float($0.count) } }
        func gap(_ a: Int, _ b: Int) -> Float { middles[a].reduce(.infinity) { least, point in min(least, middles[b].reduce(least) { min($0, simd_distance($1, point)) }) } }
        var joined = [0], left = Set(1..<groups.count), made: [[SIMD3<Float>]] = []
        while !left.isEmpty {
            var best = (from: 0, to: 0, gap: Float.infinity)
            for from in joined { for to in left.sorted() where gap(from, to) < best.gap { best = (from, to, gap(from, to)) } }
            let places = MeshBuilder(self), a = groups[best.from].compactMap(places.face(at:)), b = groups[best.to].compactMap(places.face(at:))
            made += connect(Set(a), Set(b), tile: tile)
            left.remove(best.to)
            joined.append(best.to)
        }
        let places = MeshBuilder(self)
        return Set(made.compactMap(places.face(at:)))
    }

    /// A side of a tile at the rim of a group.
    private struct Side {
        var edge: Edge
        var owner: Int
        var middle: SIMD3<Float>
        /// Away from the group, in the plane of the tile.
        var out: SIMD3<Float>
    }

    private func rim(of group: Set<Int>) -> [Side] {
        var uses: [Edge: [Int]] = [:]
        for face in group { for edge in faces[face].edges { uses[edge, default: []].append(face) } }
        return uses.filter { $0.value.count == 1 }.sorted { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }.map { edge, owners in
            let face = faces[owners[0]], corner = face.edges.firstIndex(of: edge)!, from = position(face[corner]), to = position(face[(corner + 1) % face.count])
            return Side(edge: edge, owner: owners[0], middle: (from + to) / 2, out: cross(to - from, normal(of: owners[0])).normalizedOrZero)
        }
    }

    /// Fills the space between two groups. Returns the new tiles by their corners.
    private mutating func connect(_ a: Set<Int>, _ b: Set<Int>, tile: Float) -> [[SIMD3<Float>]] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        func middle(_ group: Set<Int>) -> SIMD3<Float> { group.reduce(.zero) { $0 + center(of: $1) } / Float(group.count) }
        func normal(_ group: Set<Int>) -> SIMD3<Float> { group.reduce(.zero) { $0 + self.normal(of: $1) }.normalizedOrZero }
        let first = rim(of: a), second = rim(of: b), way = (middle(b) - middle(a)).normalizedOrZero
        var made: Set<Int> = []
        if dot(normal(a), way) > 0.5, dot(normal(b), way) < -0.5 {
            // They look at each other, so a tunnel goes from one to the other. Between two bodies that makes one out of them, and nobody would ever
            // see what is inside of it.
            let table = EdgeTable(self), isInside = (first + second).allSatisfy { table.uses(of: $0.edge).count > 1 }, ends = (first + second).map { (position($0.edge.a), position($0.edge.b)) }
            if isInside { removeFaces(a.union(b)) }
            let edges = Set(ends.compactMap { from, to in vertex(at: from).flatMap { from in vertex(at: to).map { Edge(from, $0) } } })
            made = bridge(edges, tile: tile, preferring: isInside ? [] : a)
        } else {
            var best: (first: Side, second: Side, cost: Float)?
            func looks(_ side: Side, at other: Side) -> Float { dot(side.out, (other.middle - side.middle).normalizedOrZero) }
            for one in first {
                for other in second {
                    let turn = min(looks(one, at: other), looks(other, at: one)), cost = simd_distance(one.middle, other.middle) * (2 - turn)
                    if turn > 0.3, cost < best?.cost ?? .infinity { best = (one, other, cost) }
                }
            }
            guard let best else { return [] }
            /// Everything beside a side that looks the same way.
            func line(_ start: Side, in rim: [Side], to others: [Side]) -> Set<Edge> {
                let open = rim.filter { side in dot(side.out, start.out) > 0.85 && others.contains { looks(side, at: $0) > 0.3 } }
                var line: Set<Edge> = [start.edge], points: Set = [start.edge.a, start.edge.b], count = 0
                while count != line.count {
                    count = line.count
                    for side in open where points.contains(side.edge.a) || points.contains(side.edge.b) {
                        line.insert(side.edge)
                        points.formUnion([side.edge.a, side.edge.b])
                    }
                }
                return line
            }
            made = bridge(line(best.first, in: first, to: second).union(line(best.second, in: second, to: first)), tile: tile, preferring: a.union(b))
        }
        return made.filter(faces.indices.contains).sorted().map(positions)
    }

    // MARK: Between points

    /// Makes a tile between some points, or several when there are more than four. When a hole is between them, that is closed. New tiles look the
    /// same way as those beside them, or else at the viewer.
    @discardableResult
    mutating func fill(points chosen: Set<Int>, tile: Float, toward viewer: SIMD3<Float>) -> Set<Int> {
        let chosen = chosen.filter(vertices.indices.contains), table = EdgeTable(self)
        guard chosen.count > 2 else { return [] }
        for edge in table.borders where chosen.contains(edge.a) && chosen.contains(edge.b) {
            if let hole = hole(at: edge), chosen.isSuperset(of: hole), !isOutline(hole, table) { return fill(hole, tile: tile) }
        }
        guard chosen.count <= 16 else { return [] }
        let points = chosen.sorted(), middle = points.reduce(.zero) { $0 + position($1) } / Float(points.count)
        var normal = SIMD3<Float>.zero
        for a in points {
            for b in points where b > a {
                let next = cross(position(a) - middle, position(b) - middle)
                normal += dot(next, normal) < 0 ? -next : next
            }
        }
        normal = normal.normalizedOrZero
        guard normal != .zero else { return [] }
        let axes = Self.surfaceAxes(normal: normal)
        func angle(_ point: Int) -> Float { atan2(dot(position(point) - middle, axes.up), dot(position(point) - middle, axes.right)) }
        var ring = points.map { ($0, angle($0)) }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
        // Two tiles that look the same way run along the side between them in opposite directions. Those in the same plane count the most.
        var votes: Float = 0
        for index in ring.indices {
            let from = ring[index], to = ring[(index + 1) % ring.count]
            for use in table.uses(of: Edge(from, to)) { votes += abs(dot(self.normal(of: use.face), normal)) * (faces[use.face][use.corner] == from ? 1 : -1) }
        }
        if votes > 0.1 || abs(votes) <= 0.1 && dot(normal, viewer) < 0 { ring.reverse() }
        guard face(using: Set(ring)) == nil, let owner = faces.first(where: { $0.indices.contains(where: chosen.contains) }) else { return [] }
        return fill(ring, tile: tile, like: owner)
    }
}
