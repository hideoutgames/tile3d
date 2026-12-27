import Foundation
import simd

/// Some cells that were taken out of a level, to be put down somewhere else. What they cover comes back when they move on.
nonisolated struct LevelLift: Sendable {
    /// The level without them, or with them when they are copies.
    private var rest: LevelMap
    /// By the place where they were taken.
    private var cells: [SIMD2<Int>: LevelCell] = [:]
    private var painted: [(place: SIMD2<Int>, side: LevelSide, step: Int, paint: UInt16)] = []
    /// How far they have been moved, and how much higher they are.
    var way = SIMD2<Int>.zero
    /// In parts of a step.
    var rise = 0
    /// Whether the ground beside them slopes up to them. Otherwise they get walls.
    var slopes = false
    /// What a wall shows that has just been raised.
    var wall: LevelPaint?

    init(_ places: Set<SIMD2<Int>>, of map: LevelMap, isCopy: Bool = false) {
        rest = map
        for place in places where !map[place].isEmpty {
            var cell = map[place]
            // The ground stays below a wall that goes away, so the wall has to remember what its upper side looked like.
            if cell.solid != 0, cell.top == 0 { cell.top = cell.floor }
            cells[place] = cell
        }
        map.forEachPaintedSide { if places.contains($0) { painted.append(($0, $1, $2, $3)) } }
        guard !isCopy else { return }
        rest.update(cells.keys) { _, cell in
            var ground = LevelCell()
            if cell.solid != 0 { ground.floor = cell.floor }
            cell = ground
        }
    }

    /// Cells of another level that come into this one. Their tiles get the numbers that they have here.
    init(_ copied: LevelMap, into map: LevelMap) {
        var ground = map, known: [UInt16: UInt16] = [0: 0], taken: [SIMD2<Int>: LevelCell] = [:]
        func number(_ old: UInt16) -> UInt16 {
            if let next = known[old] { return next }
            let next = copied.paint(old).map { ground.number(of: $0) } ?? 0
            known[old] = next
            return next
        }
        copied.forEachCell { place, cell in
            var cell = cell
            (cell.floor, cell.top, cell.side, cell.picture) = (number(cell.floor), number(cell.top), number(cell.side), number(cell.picture))
            if cell.solid != 0, cell.top == 0 { cell.top = cell.floor }
            taken[place] = cell
        }
        var sides: [(place: SIMD2<Int>, side: LevelSide, step: Int, paint: UInt16)] = []
        copied.forEachPaintedSide { sides.append(($0, $1, $2, number($3))) }
        (rest, cells, painted) = (ground, taken, sides)
    }

    var places: Set<SIMD2<Int>> { Set(cells.keys.map { $0 &+ way }) }

    /// Whether nothing would look different, because the same is at this place already.
    var isThere: Bool {
        !cells.isEmpty && cells.allSatisfy { place, cell in
            var (old, new) = (rest[place &+ way], cell)
            if old.solid != 0, old.top == 0 { old.top = old.floor }
            if new.solid != 0, old.floor != 0 { new.floor = old.floor }
            return old == new
        }
    }

    /// The level with the cells at their new place. `base` is where a cell begins, when there are layers below.
    func level(on base: (SIMD2<Int>) -> LevelStack.Base) -> LevelMap {
        var map = rest
        let side = rise != 0 ? wall.map { map.number(of: $0) } ?? 0 : 0, moved = Dictionary(uniqueKeysWithValues: cells.map { ($0.key &+ way, $0.value) })
        map.update(moved.keys) { place, cell in
            let floor = cell.floor
            cell = moved[place]!
            if cell.solid != 0, floor != 0 { cell.floor = floor }
            guard rise != 0, !slopes else { return }
            cell.raise(by: rise)
            if cell.side == 0, cell.peak != 0 { cell.side = side }
        }
        for (place, side, step, paint) in painted { map[place &+ way, side, step] = paint }
        if rise != 0, slopes { map.lean(moved.keys, to: .higher(rise), side: side, on: base) }
        return map
    }

    /// Turns everything clockwise, seen from above. The corner at the upper left stays where it is.
    mutating func turn() {
        guard let first = cells.keys.first else { return }
        let low = cells.keys.reduce(first, pointwiseMin), high = cells.keys.reduce(first, pointwiseMax), depth = high.y - low.y
        func turned(_ place: SIMD2<Int>) -> SIMD2<Int> { low &+ SIMD2(depth - (place.y - low.y), place.x - low.x) }
        var known: [UInt16: UInt16] = [:]
        func turned(_ number: UInt16) -> UInt16 {
            if let next = known[number] { return next }
            guard var paint = rest.paint(number) else { return number }
            paint.turn = (paint.turn + 1) % 4 + (paint.turn >= 4 ? 4 : 0)
            known[number] = rest.number(of: paint)
            return known[number]!
        }
        var next: [SIMD2<Int>: LevelCell] = [:]
        for (place, var cell) in cells {
            (cell.floor, cell.top) = (turned(cell.floor), turned(cell.top))
            if let slope = cell.slope { cell.slope = LevelSlope(side: slope.side.turned(by: 1), part: slope.part, count: slope.count, isStairs: slope.isStairs) }
            // The corner at the lower left goes to the upper left.
            cell.rise = SIMD4(cell.rise.y, cell.rise.z, cell.rise.w, cell.rise.x)
            if cell.picture != 0, cell.stand != .cross { cell.stand = cell.stand == .front ? .side : .front }
            next[turned(place)] = cell
        }
        cells = next
        painted = painted.map { (turned($0.place), $0.side.turned(by: 1), $0.step, $0.paint) }
    }

    /// How many cells they take up from side to side and from front to back.
    var size: SIMD2<Int> {
        guard let first = cells.keys.first else { return .zero }
        return cells.keys.reduce(first, pointwiseMax) &- cells.keys.reduce(first, pointwiseMin) &+ 1
    }
}
