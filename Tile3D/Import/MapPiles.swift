import simd

/// The tiles of one layer of a map, sorted into grids. Where some lie on each other, there is more than one.
nonisolated struct MapPiles {
    /// A tile that no grid has a place for, or a part of it: one between the cells, such as a shadow that a rule has moved by some pixels, or one that
    /// lies on that. They are above all grids of their layer.
    nonisolated struct Stray: Sendable {
        var paint: LevelPaint
        /// The upper left corner of the whole tile in pixels, counted like those of the map.
        var corner: SIMD2<Int>
        /// What there is of it, from its upper left corner to its lower right one.
        var low: SIMD2<Int>
        var high: SIMD2<Int>
        /// Its number among those that lie on each other.
        var order: Int
    }

    /// The part of a tile that is in one cell.
    private struct Part {
        var tile: Int
        var order: Int
    }

    /// The numbers of the paints, row by row.
    private(set) var floors: [[UInt16]] = []
    private(set) var pictures: [[UInt16]] = []
    private var tiles: [(paint: LevelPaint, corner: SIMD2<Int>)] = []
    /// By cell, so that what lies on each other in one of them has nothing to do with the others.
    private var parts: [Int: [Part]] = [:]

    /// The first cell, and how many there are in both directions.
    let low: SIMD2<Int>
    let size: SIMD2<Int>
    /// In pixels, like how far the whole grid lies beside the cells of the map.
    let cell: Int
    let shift: SIMD2<Int>
    /// How many tiles may lie on each other in one cell. More than that nobody could tell apart.
    let most: Int

    init(from low: SIMD2<Int>, size: SIMD2<Int>, cell: Int, shift: SIMD2<Int>, most: Int) { (self.low, self.size, self.cell, self.shift, self.most) = (low, size, cell, shift, most) }

    private func index(of place: SIMD2<Int>) -> Int { (place.y - low.y) * size.x + place.x - low.x }

    /// Puts a tile on everything that is in its cell. One without holes hides all of that.
    mutating func lay(_ number: UInt16, _ paint: LevelPaint, at place: SIMD2<Int>, hides: Bool) {
        let index = index(of: place)
        if hides {
            for level in floors.indices { floors[level][index] = 0 }
            if !parts.isEmpty { parts[index] = nil }
        } else if !parts.isEmpty, parts[index] != nil {
            return lay(paint, beside: place &* cell &+ shift)
        }
        let level = min((floors.indices.last { floors[$0][index] != 0 } ?? -1) + 1, most - 1)
        if level == floors.count { floors.append([UInt16](repeating: 0, count: size.x * size.y)) }
        floors[level][index] = number
    }

    /// Lets a picture stand in a cell, together with those that already do.
    mutating func stand(_ number: UInt16, at place: SIMD2<Int>) {
        let index = index(of: place), level = min((pictures.indices.last { pictures[$0][index] != 0 } ?? -1) + 1, most - 1)
        if level == pictures.count { pictures.append([UInt16](repeating: 0, count: size.x * size.y)) }
        pictures[level][index] = number
    }

    // MARK: Between the cells

    /// The cells that a tile touches, each with what is in it.
    private func cells(from corner: SIMD2<Int>) -> [(index: Int, low: SIMD2<Int>, high: SIMD2<Int>)] {
        let start = corner &- shift, first = pointwiseMax(start.divided(by: cell), low), last = pointwiseMin((start &+ (cell - 1)).divided(by: cell), low &+ size &- 1)
        guard all(first .<= last) else { return [] }
        return (first.y...last.y).flatMap { y in
            (first.x...last.x).map { x in
                let place = SIMD2(x, y) &* cell &+ shift
                return (index(of: SIMD2(x, y)), pointwiseMax(place, corner), pointwiseMin(place, corner) &+ cell)
            }
        }
    }

    /// Puts a tile between the cells, on everything that it touches.
    mutating func lay(_ paint: LevelPaint, beside corner: SIMD2<Int>) {
        for (index, low, high) in cells(from: corner) {
            let others = parts[index] ?? []
            guard others.count < most * 4 else { continue }
            let below = others.filter { all(tiles[$0.tile].corner .< high) && all(low .< tiles[$0.tile].corner &+ cell) }
            parts[index, default: []].append(Part(tile: tiles.count, order: (below.map(\.order).max() ?? 0) + 1))
        }
        tiles.append((paint, corner))
    }

    /// All tiles without a grid. One that is above something in one cell and below something in another one comes in parts.
    var strays: [Stray] {
        var own = [[(index: Int, part: Part)]](repeating: [], count: tiles.count)
        for (index, parts) in parts { for part in parts { own[part.tile].append((index, part)) } }
        return zip(tiles, own).flatMap { tile, own -> [Stray] in
            guard let first = own.first?.part else { return [] }
            let cells = cells(from: tile.corner)
            func stray(_ part: Part, _ low: SIMD2<Int>, _ high: SIMD2<Int>) -> Stray { Stray(paint: tile.paint, corner: tile.corner, low: low, high: high, order: part.order) }
            if own.count == cells.count, own.allSatisfy({ $0.part.order == first.order }) { return [stray(first, cells[0].low, cells[cells.count - 1].high)] }
            return cells.compactMap { cell in own.first { $0.index == cell.index }.map { stray($0.part, cell.low, cell.high) } }
        }
    }

    /// Forgets the uppermost grids when everything on them was hidden later.
    mutating func tidy() {
        while floors.last?.allSatisfy({ $0 == 0 }) == true { floors.removeLast() }
        while pictures.last?.allSatisfy({ $0 == 0 }) == true { pictures.removeLast() }
    }
}

nonisolated extension SIMD2 where Scalar == Int {
    /// Rounds down, also below zero.
    func divided(by length: Int) -> SIMD2<Int> {
        func part(_ value: Int) -> Int { value >= 0 ? value / length : -((length - 1 - value) / length) }
        return SIMD2(part(x), part(y))
    }
}
