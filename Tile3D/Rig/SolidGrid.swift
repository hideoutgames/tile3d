import simd

/// A model as solid cells, which tells what is inside of it and how much holds two places together.
///
/// The lines of the grid lie where tiles end. A tile is never divided, so everything right behind one is a single block.
nonisolated struct SolidGrid: Sendable {
    /// A place that a piece of the model fills. Pieces that overlap fill the same place more than once.
    struct Cell: Sendable {
        var place: Int32
        var piece: Int32
        var block: Int32
        var center: SIMD3<Float>
        var volume: Float
        /// For each axis a bit that tells whether the next cell belongs to the same piece, with no tile in between.
        var ties: UInt8 = 0
    }

    /// What holds two blocks together: how large the surface is where they meet.
    struct Link: Sendable {
        var a: Int32
        var b: Int32
        var area: Float
        /// Whether it leads through the plane between left and right.
        var isAcross = false
        /// Where it is on average.
        var center: SIMD3<Float> = .zero
    }

    /// Where cells begin and end along each axis. The first and the last one are always empty.
    private(set) var lines: [[Float]] = []
    private(set) var count: SIMD3<Int> = .zero
    private(set) var cells: [Cell] = []
    private(set) var blockCount = 0
    private(set) var links: [Link] = []
    /// The block behind each tile of each mesh.
    private(set) var blockOfFace: [[Int32]] = []
    /// Pieces are counted through all meshes.
    private(set) var pieceCount = 0
    /// The first cell at each place, or -1, and for each cell the next one at the same place.
    private var firstCell: [Int32] = []
    private var nextCell: [Int32] = []

    /// How much work a model may be.
    private static let limit = 200_000

    /// Things that only touch hold together less than things that are one.
    static let touch: Float = 0.05
    /// How much every line counts that would be cut into a flat side, as a share of the size of the model. People see the end of a part where it turns.
    static let flat: Float = 0.15

    /// The meshes are turned first, so that their walls run along the axes. Finding out what holds blocks together takes a while, so that is only
    /// done for `isLinked`. The plane between left and right is at `middle`.
    init(_ meshes: [Mesh], turnedBy turn: simd_quatf, isLinked: Bool = true, middle: Float = 0) {
        let places = meshes.map { mesh in mesh.vertices.map { turn.act($0.position) } }, pieces = meshes.map(\.pieces)
        // Hundreds of large pieces inside of each other would take forever, unless the cells are larger.
        for detail in [64, 24, 8] {
            lines = Self.lines(places, detail: detail)
            count = SIMD3(lines[0].count - 1, lines[1].count - 1, lines[2].count - 1)
            firstCell = [Int32](repeating: -1, count: count.x * count.y * count.z)
            (blockOfFace, pieceCount) = ([], 0)
            var builder = PieceBuilder(lines: lines, count: count, isLinked: isLinked)
            for (index, mesh) in meshes.enumerated() {
                var blocks = [Int32](repeating: -1, count: mesh.faces.count)
                for piece in pieces[index] where detail == 8 || builder.effort < Self.limit {
                    builder.add(piece, of: mesh, places[index], number: Int32(pieceCount), blocks: &blocks)
                    pieceCount += 1
                }
                blockOfFace.append(blocks)
            }
            guard detail == 8 || builder.effort < Self.limit else { continue }
            finish(&builder)
            if isLinked { link(builder.links, middle) }
            return
        }
    }

    // MARK: Lines

    /// Lines where many corners lie come first, because that is where parts end. Between lines that are far apart there are more.
    private static func lines(_ places: [[SIMD3<Float>]], detail: Int) -> [[Float]] {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for place in places.joined() { (low, high) = (simd_min(low, place), simd_max(high, place)) }
        guard low.x <= high.x else { return Array(repeating: [0, 1], count: 3) }
        let size = max((high - low).max(), 1e-3), gap = size / Float(detail), coarse = size / Float(min(detail, 24))
        return (0..<3).map { axis in
            var stops: [(value: Float, weight: Int)] = []
            for value in places.joined().map({ $0[axis] }).sorted() {
                if let last = stops.last, value - last.value < 1e-3 { stops[stops.count - 1].weight += 1 } else { stops.append((value, 1)) }
            }
            // Few lines may all stay, however close they are.
            if stops.count > detail || zip(stops, stops.dropFirst()).contains(where: { $1.value - $0.value < size / 256 }) {
                let least = stops.count > detail ? gap : size / 256
                var kept = [stops[0].value]
                if stops.last!.value - stops[0].value >= least { kept.append(stops.last!.value) }
                for stop in stops.sorted(by: { ($0.weight, $1.value) > ($1.weight, $0.value) }) where !kept.contains(where: { abs($0 - stop.value) < least }) { kept.append(stop.value) }
                stops = kept.sorted().map { ($0, 1) }
            }
            var result = [stops[0].value - 2 * gap, stops[0].value - gap, stops[0].value]
            for (from, to) in zip(stops, stops.dropFirst()) {
                // Parts of the same length are divided alike, also after a model was turned and its corners are off by a tiny bit.
                let steps = max(Int(((to.value - from.value) / coarse - 1e-3).rounded(.up)), 1)
                for step in 1...steps { result.append(from.value + (to.value - from.value) * Float(step) / Float(steps)) }
            }
            return result + [stops.last!.value + gap, stops.last!.value + 2 * gap]
        }
    }

    // MARK: Reading

    /// The number of the place that a point lies in. Nil outside of the grid.
    func place(at point: SIMD3<Float>) -> Int? {
        guard let x = Self.index(point.x, lines[0]), let y = Self.index(point.y, lines[1]), let z = Self.index(point.z, lines[2]) else { return nil }
        return (z * count.y + y) * count.x + x
    }

    /// Between which lines a value lies. Nil outside of all.
    static func index(_ value: Float, _ lines: [Float]) -> Int? {
        guard value >= lines[0], value < lines[lines.count - 1] else { return nil }
        var range = 0..<lines.count - 1
        while range.count > 1 {
            let middle = (range.lowerBound + range.upperBound) / 2
            range = lines[middle] <= value ? middle..<range.upperBound : range.lowerBound..<middle
        }
        return range.lowerBound
    }

    func size(of cell: Cell) -> SIMD3<Float> {
        let place = Int(cell.place), x = place % count.x, y = place / count.x % count.y, z = place / (count.x * count.y)
        return SIMD3(lines[0][x + 1] - lines[0][x], lines[1][y + 1] - lines[1][y], lines[2][z + 1] - lines[2][z])
    }

    func isSolid(_ place: Int) -> Bool { firstCell.indices.contains(place) && firstCell[place] >= 0 }

    /// All cells at a place.
    func cells(at place: Int) -> [Int] {
        guard firstCell.indices.contains(place) else { return [] }
        var result: [Int] = [], next = firstCell[place]
        while next >= 0 {
            result.append(Int(next))
            next = nextCell[Int(next)]
        }
        return result
    }

    /// Whether a piece goes on from one place to the next along an axis.
    func isTied(_ place: Int, _ axis: Int) -> Bool {
        guard firstCell.indices.contains(place) else { return false }
        var next = firstCell[place]
        while next >= 0 {
            if cells[Int(next)].ties & 1 << axis != 0 { return true }
            next = nextCell[Int(next)]
        }
        return false
    }

    func cell(at place: Int, of piece: Int32) -> Int? {
        guard firstCell.indices.contains(place) else { return nil }
        var next = firstCell[place]
        while next >= 0 {
            if cells[Int(next)].piece == piece { return Int(next) }
            next = nextCell[Int(next)]
        }
        return nil
    }

    /// How far a piece goes on along an axis, starting at a point in one of its cells.
    func room(from point: SIMD3<Float>, in cell: Int, along axis: Int, forward: Bool) -> Float {
        let step = strides[axis] * (forward ? 1 : -1), piece = cells[cell].piece
        var place = Int(cells[cell].place)
        while firstCell.indices.contains(place + step), self.cell(at: place + step, of: piece) != nil { place += step }
        let index = [place % count.x, place / count.x % count.y, place / (count.x * count.y)][axis]
        return max(forward ? lines[axis][index + 1] - point[axis] : point[axis] - lines[axis][index], 0)
    }

    /// The top of a wide and flat slab that everything else stands on, such as the base of a figure. Nil without one.
    func floorTop() -> Float? {
        var areas = [Float](repeating: 0, count: count.y), lows = [SIMD2<Float>](repeating: SIMD2(repeating: .infinity), count: count.y), highs = lows.map { -$0 }, seen = [Bool](repeating: false, count: firstCell.count)
        for cell in cells where !seen[Int(cell.place)] {
            seen[Int(cell.place)] = true
            let size = size(of: cell), y = Int(cell.place) / count.x % count.y, center = SIMD2(cell.center.x, cell.center.z), half = SIMD2(size.x, size.z) / 2
            areas[y] += size.x * size.z
            (lows[y], highs[y]) = (simd_min(lows[y], center - half), simd_max(highs[y], center + half))
        }
        guard let first = areas.firstIndex(where: { $0 > 0 }), let last = areas.lastIndex(where: { $0 > 0 }) else { return nil }
        let height = lines[1][last + 1] - lines[1][first]
        for y in first..<last where lines[1][y + 1] - lines[1][first] < height * 0.2 {
            guard areas[y] > 0, areas[y + 1] > 0, areas[y + 1] < areas[y] / 3 else { continue }
            // Shoes stand side by side, while a floor goes on between them and around them.
            let size = highs[y] - lows[y], middle = (lows[y] + highs[y]) / 2, margin = min((lows[y + 1] - lows[y]).min(), (highs[y] - highs[y + 1]).min())
            guard margin > height * 0.02, areas[y] > size.x * size.y * 0.7 else { continue }
            if [-1, 1].allSatisfy({ place(at: SIMD3(middle.x + size.x * 0.01 * $0, (lines[1][y] + lines[1][y + 1]) / 2, middle.y)).map(isSolid) ?? false }) { return lines[1][y + 1] }
        }
        return nil
    }

    /// The space around everything. Two lines at both ends lie outside of it.
    var box: ModelShape.Box? {
        guard !cells.isEmpty else { return nil }
        return ModelShape.Box([SIMD3(lines[0][2], lines[1][2], lines[2][2]), SIMD3(lines[0][count.x - 2], lines[1][count.y - 2], lines[2][count.z - 2])])
    }

    /// For every place along x the one that is as far away from a plane on the other side.
    func twins(across middle: Float) -> [Int?] { (0..<count.x).map { Self.index(2 * middle - (lines[0][$0] + lines[0][$0 + 1]) / 2, lines[0]) } }

    // MARK: Moving

    func moved(by way: SIMD3<Float>) -> SolidGrid {
        var result = self
        for axis in 0..<3 { result.lines[axis] = lines[axis].map { $0 + way[axis] } }
        for index in cells.indices { result.cells[index].center += way }
        return result
    }

    /// The same cells from the next side, a quarter turn further. Nothing is linked anymore.
    var turned: SolidGrid {
        var result = self
        result.lines = [lines[2].reversed().map { -$0 }, lines[1], lines[0]]
        result.count = SIMD3(count.z, count.y, count.x)
        result.links = []
        result.firstCell = [Int32](repeating: -1, count: firstCell.count)
        for (index, cell) in cells.enumerated() {
            let place = Int(cell.place), x = place % count.x, y = place / count.x % count.y, z = place / (count.x * count.y)
            let own = (x * count.y + y) * count.z + count.z - 1 - z
            result.cells[index].place = Int32(own)
            result.cells[index].center = SIMD3(-cell.center.z, cell.center.y, cell.center.x)
            // What came next along z is the one before now.
            let isTied = self.cell(at: place - strides[2], of: cell.piece).map { cells[$0].ties & 4 != 0 } ?? false
            result.cells[index].ties = (isTied ? 1 : 0) | cell.ties & 2 | (cell.ties & 1 != 0 ? 4 : 0)
            result.nextCell[index] = result.firstCell[own]
            result.firstCell[own] = Int32(index)
        }
        return result
    }

    // MARK: Building

    /// Gives every block its final number.
    private mutating func finish(_ builder: inout PieceBuilder) {
        cells = builder.cells
        nextCell = [Int32](repeating: -1, count: cells.count)
        var numbers = [Int32](repeating: -1, count: cells.count)
        for index in cells.indices {
            let root = Int(builder.root(Int32(index)))
            if numbers[root] < 0 {
                numbers[root] = Int32(blockCount)
                blockCount += 1
            }
            cells[index].block = numbers[root]
            nextCell[index] = firstCell[Int(cells[index].place)]
            firstCell[Int(cells[index].place)] = Int32(index)
        }
        for mesh in blockOfFace.indices { blockOfFace[mesh] = blockOfFace[mesh].map { $0 < 0 ? -1 : cells[Int($0)].block } }
    }

    /// Finds out what holds the blocks together, from what holds the cells of each piece together.
    private mutating func link(_ own: [Link], _ middle: Float) {
        var raw = own
        addTouches(&raw)
        // Adds up everything between the same two blocks.
        var sums: [(key: UInt64, area: Float, isAcross: Bool, center: SIMD3<Float>)] = raw.compactMap { link in
            let from = cells[Int(link.a)], to = cells[Int(link.b)]
            guard from.block != to.block else { return nil }
            return (UInt64(min(from.block, to.block)) << 32 | UInt64(max(from.block, to.block)), link.area, (from.center.x - middle) * (to.center.x - middle) < 0, (from.center + to.center) / 2)
        }
        sums.sort { ($0.key, $0.isAcross ? 1 : 0) < ($1.key, $1.isAcross ? 1 : 0) }
        for sum in sums {
            let a = Int32(sum.key >> 32), b = Int32(sum.key & 0xFFFF_FFFF)
            if let last = links.last, last.a == a, last.b == b, last.isAcross == sum.isAcross {
                links[links.count - 1].center += (sum.center - last.center) * (sum.area / (last.area + sum.area))
                links[links.count - 1].area += sum.area
            } else {
                links.append(Link(a: a, b: b, area: sum.area, isAcross: sum.isAcross, center: sum.center))
            }
        }
    }

    var strides: [Int] { [1, count.x, count.x * count.y] }

    /// The size of the side between a place and the next one along an axis.
    private func side(_ place: Int, _ axis: Int) -> Float {
        let index = [place % count.x, place / count.x % count.y, place / (count.x * count.y)]
        let u = (axis + 1) % 3, v = (axis + 2) % 3
        return (lines[u][index[u] + 1] - lines[u][index[u]]) * (lines[v][index[v] + 1] - lines[v][index[v]])
    }

    /// Pieces of their own that touch or overlap. Where many of them are in the same place, a few links hold them together as well.
    private func addTouches(_ links: inout [Link]) {
        guard pieceCount > 1 else { return }
        let strides = strides
        for index in cells.indices {
            let own = cells[index], place = Int(own.place)
            for axis in 0..<3 {
                let next = place + strides[axis]
                guard next < firstCell.count else { continue }
                var other = firstCell[next], tries = 0
                while other >= 0, tries < 8 {
                    let cell = cells[Int(other)]
                    tries += 1
                    if cell.piece != own.piece, self.cell(at: next, of: own.piece) == nil, self.cell(at: place, of: cell.piece) == nil {
                        links.append(Link(a: Int32(index), b: other, area: side(place, axis) * Self.touch))
                    }
                    other = nextCell[Int(other)]
                }
            }
            var other = nextCell[index], tries = 0
            while other >= 0, tries < 8 {
                let cell = cells[Int(other)]
                tries += 1
                // What both have in common is held together where it ends.
                var area: Float = 0
                for axis in 0..<3 {
                    for (next, face) in [(place + strides[axis], place), (place - strides[axis], place - strides[axis])] where firstCell.indices.contains(next) {
                        if self.cell(at: next, of: own.piece) == nil || self.cell(at: next, of: cell.piece) == nil { area += side(face, axis) }
                    }
                }
                if area > 0 { links.append(Link(a: Int32(index), b: other, area: area * Self.touch)) }
                other = nextCell[Int(other)]
            }
        }
    }
}
