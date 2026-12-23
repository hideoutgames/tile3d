import simd

/// Follows a model with as few convex shapes as it takes: one for a barrel, one for each wall of a room, two for a tree.
///
/// A coarse grid knows where the model is solid. As long as the convex shape around a part would be too hollow, the part is cut in two, at the
/// place where that helps most.
nonisolated struct ConvexParts {
    struct Tile: Sendable {
        var points: [SIMD3<Float>]
        var normal: SIMD3<Float>
    }

    private struct Part {
        var tiles: [Tile]
        /// The solid cells of the grid that belong to it.
        var cells: [SIMD3<Int32>]
        /// How many cells the convex shape around it takes up, and how many of those are empty.
        var space = 0
        var hollow = 0
        var isDone = false
    }

    /// The points that each shape has to go around.
    let points: [[SIMD3<Float>]]

    /// How much empty space one more shape has to get rid of, as a share of the whole. So bushes, which are full of gaps, stay in one piece, and
    /// stairs become a ramp.
    private static let price = 0.044

    init(_ tiles: [Tile], limit: Int = 10) {
        guard let grid = Grid(tiles) else {
            points = tiles.isEmpty ? [] : [tiles.flatMap(\.points)]
            return
        }
        let whole = grid.measured(Part(tiles: tiles, cells: grid.solidCells))
        // Cuts along large surfaces look most natural, such as one below the top of a table. Sometimes others follow the model a lot better.
        let natural = Self.divided(whole, grid, limit: limit, surfaces: 2), close = Self.divided(whole, grid, limit: limit, surfaces: 0.2)
        points = (close.cost < natural.cost - 0.03 ? close : natural).parts.map { part in
            part.tiles.isEmpty ? part.cells.flatMap(grid.corners) : part.tiles.flatMap(\.points)
        }
    }

    private static func divided(_ whole: Part, _ grid: Grid, limit: Int, surfaces: Double) -> (parts: [Part], cost: Double) {
        let space = Double(max(whole.space, 1))
        func cost(_ parts: [Part]) -> Double { Double(parts.reduce(0) { $0 + $1.hollow }) / space + price * Double(parts.count) }
        var parts = [whole], best = (parts: parts, cost: cost(parts))
        while parts.count < limit {
            guard let index = parts.indices.filter({ !parts[$0].isDone && Double(parts[$0].hollow) > max(space * 0.01, 3) }).max(by: { parts[$0].hollow < parts[$1].hollow }) else { break }
            guard let (one, other) = grid.divided(parts[index], surfaces: surfaces) else {
                parts[index].isDone = true
                continue
            }
            parts[index] = one
            parts.append(other)
            // Some cuts only help together with the next one, so all of them are made before the best number is chosen.
            if case let now = cost(parts), now < best.cost { best = (parts, now) }
        }
        parts = best.parts
        // Some cuts were only needed for others that came later.
        while let pair = cheapestPair(of: parts, grid, below: price * space) {
            parts[pair.index] = pair.part
            parts.remove(at: pair.other)
        }
        return (parts, cost(parts))
    }

    /// Two parts that are as good as one.
    private static func cheapestPair(of parts: [Part], _ grid: Grid, below limit: Double) -> (index: Int, other: Int, part: Part)? {
        var best: (index: Int, other: Int, part: Part, loss: Int)?
        for index in parts.indices {
            for other in parts.indices.dropFirst(index + 1) {
                let part = grid.measured(Part(tiles: parts[index].tiles + parts[other].tiles, cells: parts[index].cells + parts[other].cells))
                let loss = part.hollow - parts[index].hollow - parts[other].hollow
                if Double(loss) < limit, loss < best?.loss ?? .max { best = (index, other, part, loss) }
            }
        }
        return best.map { ($0.index, $0.other, $0.part) }
    }

    // MARK: Grid

    private struct Grid {
        private var low = SIMD3<Float>.zero
        private var cell: Float = 1
        private var count = SIMD3<Int>.zero
        private var isSolid: [Bool] = []
        /// How many cells before each one in its row are empty.
        private var gaps: [Int32] = []

        /// Nil when there is nothing with a body.
        init?(_ tiles: [Tile]) {
            guard let first = tiles.first?.points.first else { return nil }
            let points = tiles.lazy.flatMap(\.points), bottom = points.reduce(first, simd_min), top = points.reduce(first, simd_max), size = top - bottom
            guard size.max() > 1e-4, size.min() > size.max() * 1e-3 else { return nil }
            // Halves of tiles, quarters and so on, so that straight walls end where cells end.
            cell = exp2((log2(size.max() / 32)).rounded(.up))
            low = (bottom / cell + 1e-3).rounded(.down) * cell
            // Around the model there is one more cell on each side, and above it.
            let inner = pointwiseMax(SIMD3<Int>(((top - low) / cell - 1e-3).rounded(.up)), .one)
            low.x -= cell
            low.z -= cell
            count = inner &+ SIMD3(2, 1, 2)
            isSolid = [Bool](repeating: false, count: count.x * count.y * count.z)
            for tile in tiles { mark(tile) }
            fill()
            gaps = [Int32](repeating: 0, count: (count.x + 1) * count.y * count.z)
            for z in 0..<count.z {
                for y in 0..<count.y {
                    let row = (count.x + 1) * (y + count.y * z)
                    for x in 0..<count.x { gaps[row + x + 1] = gaps[row + x] + (isSolid[index(x, y, z)] ? 0 : 1) }
                }
            }
        }

        private func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + count.x * (y + count.y * z) }

        /// Marks the cells right behind a tile.
        private mutating func mark(_ tile: Tile) {
            let inward = tile.normal * cell * -0.25
            for corner in 1..<tile.points.count - 1 {
                let a = tile.points[0] + inward, b = tile.points[corner] + inward, c = tile.points[corner + 1] + inward
                let steps = max(Int((max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a)) / cell * 2).rounded(.up)), 1)
                for i in 0...steps {
                    for j in 0...(steps - i) {
                        // Slightly inside, because a tile that ends where a cell ends has nothing to do with the next one.
                        let u = 0.002 + Float(i) / Float(steps) * 0.994, v = 0.002 + Float(j) / Float(steps) * 0.994
                        let place = SIMD3<Int>(((a + (b - a) * u + (c - a) * v - low) / cell).rounded(.down))
                        if all(place .>= 0), all(place .< count) { isSolid[index(place.x, place.y, place.z)] = true }
                    }
                }
            }
        }

        /// Everything that cannot be reached from outside is solid. Nobody climbs into a model from below, and many have no bottom.
        private mutating func fill() {
            var isOpen = [Bool](repeating: false, count: isSolid.count), queue: [SIMD3<Int>] = []
            func visit(_ x: Int, _ y: Int, _ z: Int, _ isOpen: inout [Bool], _ queue: inout [SIMD3<Int>]) {
                guard x >= 0, y >= 0, z >= 0, x < count.x, y < count.y, z < count.z else { return }
                let place = index(x, y, z)
                if !isSolid[place], !isOpen[place] {
                    isOpen[place] = true
                    queue.append(SIMD3(x, y, z))
                }
            }
            for z in 0..<count.z {
                for y in 0..<count.y {
                    for x in 0..<count.x where x == 0 || z == 0 || x == count.x - 1 || z == count.z - 1 || y == count.y - 1 { visit(x, y, z, &isOpen, &queue) }
                }
            }
            while let place = queue.popLast() {
                visit(place.x - 1, place.y, place.z, &isOpen, &queue)
                visit(place.x + 1, place.y, place.z, &isOpen, &queue)
                visit(place.x, place.y, place.z - 1, &isOpen, &queue)
                visit(place.x, place.y, place.z + 1, &isOpen, &queue)
                visit(place.x, place.y - 1, place.z, &isOpen, &queue)
            }
            isSolid = isOpen.map { !$0 }
        }

        var solidCells: [SIMD3<Int32>] {
            (0..<count.z).flatMap { z in (0..<count.y).flatMap { y in (0..<count.x).compactMap { x in isSolid[index(x, y, z)] ? SIMD3(Int32(x), Int32(y), Int32(z)) : nil } } }
        }

        func corners(of cell: SIMD3<Int32>) -> [SIMD3<Float>] {
            [0, 1].flatMap { x in [0, 1].flatMap { y in [0, 1].map { z in low + (SIMD3<Float>(cell) + SIMD3(x, y, z)) * self.cell } } }
        }

        /// Counts the cells in the convex shape around a part.
        func measured(_ part: Part) -> Part {
            var part = part, rows: [SIMD2<Int32>: SIMD2<Int32>] = [:]
            for cell in part.cells {
                let row = SIMD2(cell.y, cell.z)
                rows[row] = rows[row].map { SIMD2(min($0.x, cell.x), max($0.y, cell.x)) } ?? SIMD2(cell.x, cell.x)
            }
            var corners: Set<SIMD3<Int32>> = []
            for (row, ends) in rows {
                for (y, z) in [(0, 0), (0, 1), (1, 0), (1, 1)] as [(Int32, Int32)] {
                    corners.insert(SIMD3(ends.x, row.x + y, row.y + z))
                    corners.insert(SIMD3(ends.y + 1, row.x + y, row.y + z))
                }
            }
            (part.space, part.hollow) = (0, 0)
            guard let hull = Hull(corners.map(SIMD3<Double>.init)), let first = corners.first else { return part }
            let bottom = corners.reduce(first, pointwiseMin), top = corners.reduce(first, pointwiseMax), planes = hull.sides.map(hull.plane)
            for z in Int(bottom.z)..<Int(top.z) {
                for y in Int(bottom.y)..<Int(top.y) {
                    // The stretch of the row whose middles are inside.
                    var from = Double(bottom.x), to = Double(top.x)
                    for side in planes {
                        let rest = side.reach - 1e-6 - side.normal.y * (Double(y) + 0.5) - side.normal.z * (Double(z) + 0.5)
                        if side.normal.x > 1e-9 { to = min(to, rest / side.normal.x) } else if side.normal.x < -1e-9 { from = max(from, rest / side.normal.x) } else if rest < 0 { to = from }
                    }
                    let start = max(Int((from - 0.5).rounded(.up)), 0), end = min(Int((to - 0.5).rounded(.down)) + 1, count.x)
                    guard end > start else { continue }
                    let row = (count.x + 1) * (y + count.y * z)
                    part.space += end - start
                    part.hollow += Int(gaps[row + end] - gaps[row + start])
                }
            }
            return part
        }

        // MARK: Cutting

        /// Cuts a part in two, or returns nil when that leaves no less empty space.
        func divided(_ part: Part, surfaces: Double) -> (Part, Part)? {
            guard let first = part.cells.first else { return nil }
            let bottom = part.cells.reduce(first, pointwiseMin), top = part.cells.reduce(first, pointwiseMax)
            let size = SIMD3<Float>(top &- bottom &+ 1) * cell
            var best: (axis: Int, place: Float, score: Double)?
            for axis in 0..<3 {
                let across = size[(axis + 1) % 3] * size[(axis + 2) % 3]
                for (place, area) in places(along: axis, in: part, from: Int(bottom[axis]), to: Int(top[axis]) + 1) {
                    let border = (place - low[axis]) / cell, below = part.cells.filter { Float($0[axis]) + 0.5 < border }
                    guard !below.isEmpty, below.count < part.cells.count else { continue }
                    let above = part.cells.filter { Float($0[axis]) + 0.5 >= border }
                    let hollow = measured(Part(tiles: [], cells: below)).hollow + measured(Part(tiles: [], cells: above)).hollow
                    guard Double(hollow) < Double(part.hollow) * 1.04 else { continue }
                    // Of two cuts that are as good, the one along a large surface, such as the bottom of a table, or else the one closer to the middle.
                    let isUneven = abs(Double(below.count - above.count)) / Double(part.cells.count), surface = Double(min(area / across, 1))
                    let score = Double(hollow) + Double(part.hollow) * (0.05 * isUneven - surfaces * surface)
                    if score < best?.score ?? .infinity { best = (axis, place, score) }
                }
            }
            guard let best else { return nil }
            let border = (best.place - low[best.axis]) / cell, slack = cell * 0.01
            var one = Part(tiles: [], cells: part.cells.filter { Float($0[best.axis]) + 0.5 < border })
            var other = Part(tiles: [], cells: part.cells.filter { Float($0[best.axis]) + 0.5 >= border })
            for tile in part.tiles {
                let (below, above) = tile.divided(axis: best.axis, at: best.place, slack: slack)
                if let below { one.tiles.append(below) }
                if let above { other.tiles.append(above) }
            }
            return (measured(one), measured(other))
        }

        /// Where a cut could be: along the largest flat areas, and in between when there are none. Comes with the size of the area.
        private func places(along axis: Int, in part: Part, from: Int, to: Int) -> [(place: Float, area: Float)] {
            var areas: [Int: Float] = [:]
            for tile in part.tiles where abs(tile.normal[axis]) > 0.999 { areas[Int((tile.points[0][axis] * 64).rounded()), default: 0] += tile.area }
            let edges = (low[axis] + (Float(from) + 0.4) * cell)...(low[axis] + max(Float(to) - 0.4, Float(from) + 0.4) * cell)
            var result = areas.filter { edges.contains(Float($0.key) / 64) }.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(6).map { (place: Float($0.key) / 64, area: $0.value) }
            for quarter in 1...3 {
                let place = low[axis] + (Float(from) + (Float(to - from) * Float(quarter) / 4).rounded()) * cell
                if edges.contains(place), result.allSatisfy({ abs($0.place - place) > cell * 0.6 }) { result.append((place, 0)) }
            }
            return result
        }
    }
}

private nonisolated extension ConvexParts.Tile {
    var area: Float { (1..<points.count - 1).reduce(0) { $0 + simd_length(cross(points[$1] - points[0], points[$1 + 1] - points[0])) / 2 } }

    /// What lies on either side of a plane. A tile in the plane belongs to whatever it is the surface of.
    func divided(axis: Int, at place: Float, slack: Float) -> (below: Self?, above: Self?) {
        let low = points.map { $0[axis] }.min()!, high = points.map { $0[axis] }.max()!
        if low > place - slack, high < place + slack { return normal[axis] > 0 ? (self, nil) : (nil, self) }
        if high < place + slack { return (self, nil) }
        if low > place - slack { return (nil, self) }
        var below = self, above = self
        (below.points, above.points) = ([], [])
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count]
            if a[axis] <= place { below.points.append(a) }
            if a[axis] >= place { above.points.append(a) }
            if a[axis] < place && b[axis] > place || a[axis] > place && b[axis] < place {
                var point = simd_mix(a, b, SIMD3(repeating: (place - a[axis]) / (b[axis] - a[axis])))
                point[axis] = place
                below.points.append(point)
                above.points.append(point)
            }
        }
        return (below.points.count > 2 ? below : nil, above.points.count > 2 ? above : nil)
    }
}
