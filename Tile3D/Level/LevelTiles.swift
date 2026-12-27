import Foundation
import simd

/// The tiles of one layer in one piece of the grid.
///
/// Places are kept as whole numbers, in parts of a cell to the side and in parts of a step upward, so that tiles that meet share their corners
/// exactly.
nonisolated struct LevelTiles {
    /// Parts of a cell.
    static let unit: Int32 = 64
    /// Parts of a step.
    private static let step = Int32(LevelCell.parts)

    private let map: LevelMap
    private let layer: Int
    private let origin: SIMD2<Int>
    private let painted: [LevelFace: UInt16]
    private let keepsSpots: Bool
    private(set) var places: [SIMD3<Int32>] = []
    private(set) var faces: [Face] = []
    private(set) var spots: [LevelSpot] = []
    /// The first place that only pictures need.
    private(set) var firstPicture = 0
    private var numbers: [SIMD3<Int32>: Int32] = [:]

    /// How many cells a tile has from side to side. The piece knows as many cells more on every side.
    private let reach: Int
    private let width: Int
    private var cells: [LevelCell]
    private var bases: [LevelStack.Base]
    private var solid: [UInt64]
    private var tops: [LevelStack.Base]
    /// Cells that have nothing but whole steps, also below them. Most levels have no others, and those are quicker to make.
    private var isWhole: [Bool]
    /// Parts of tiles in smaller cells, which wait for the others.
    private var parts = LevelTileParts()

    init(map: LevelMap, layer: Int, key: SIMD2<Int>, keepsSpots: Bool, columns: (SIMD2<Int>) -> (bases: [LevelStack.PackedBase], solid: [UInt64], tops: [LevelStack.PackedBase])?) {
        (self.map, self.layer, self.keepsSpots) = (map, layer, keepsSpots)
        let size = LevelMap.Chunk.size, reach = min(max(map.tileCells, 1), size), width = size + 2 * reach
        (self.reach, self.width) = (reach, width)
        origin = key &* size
        painted = map.chunks[key]?.painted ?? [:]
        (cells, bases) = ([LevelCell](repeating: LevelCell(), count: width * width), [LevelStack.Base](repeating: .init(), count: width * width))
        (solid, tops, isWhole) = ([UInt64](repeating: 0, count: width * width), bases, [Bool](repeating: true, count: width * width))
        for z in -1...1 {
            for x in -1...1 {
                let around = key &+ SIMD2(x, z), chunk = map.chunks[around], column = columns(around)
                guard chunk != nil || column != nil else { continue }
                for row in max(z * size, -reach)..<min(z * size + size, size + reach) {
                    for place in max(x * size, -reach)..<min(x * size + size, size + reach) {
                        let from = (row - z * size) * size + place - x * size, to = (row + reach) * width + place + reach
                        if let chunk { cells[to] = chunk.cells[from] }
                        if let column { (bases[to], solid[to], tops[to]) = (column.bases[from].base, column.solid[from], column.tops[from].base) }
                        isWhole[to] = cells[to].isWhole && bases[to].cut == 0 && bases[to].rise == .zero
                    }
                }
            }
        }
    }

    private func index(_ x: Int, _ z: Int) -> Int { (z + reach) * width + x + reach }

    mutating func make() {
        var pictures: [(paint: LevelPaint, place: SIMD2<Int>)] = []
        for z in 0..<LevelMap.Chunk.size {
            for x in 0..<LevelMap.Chunk.size {
                let own = index(x, z), cell = cells[own]
                if cell.exists { addCell(cell, SIMD2(x, z), base: bases[own]) }
                if let paint = map.paint(cell.picture) { pictures.append((paint, SIMD2(x, z))) }
            }
        }
        addParts()
        firstPicture = places.count
        for (paint, place) in pictures { addPicture(paint, cells[index(place.x, place.y)], place, base: bases[index(place.x, place.y)]) }
    }

    // MARK: Cells

    private func start(_ index: Int) -> LevelRelief { cells[index].start(on: bases[index]) }
    private func top(_ index: Int) -> LevelRelief { cells[index].top(on: bases[index]) }
    private func foot(_ index: Int) -> LevelRelief { cells[index].foot(on: bases[index]) }

    private mutating func addCell(_ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base) {
        let world = origin &+ place, ground = map.paint(cell.floor), side = map.paint(cell.side), own = map.paint(cell.top) ?? ground, height = cell.height, cut = Int32(cell.cut)
        // What has only one kind of tile shows it on all sides.
        let upper = own ?? side?.part(inTile(world.x), inTile(world.y), 1, 1), wall = side ?? own?.whole(reach)
        let slope = cell.slope, index = self.index(place.x, place.y), start = start(index), top = top(index)
        func level(_ step: Int) -> LevelRelief { LevelRelief(start.corners &+ Int32(step) * Self.step) }
        if let ground, cell.solid & 1 == 0, cell.solid != 0 || slope == nil {
            let level = cell.solid == 0 ? top : level(-cell.depth)
            if cell.height == 0, let below = base.slope { addSlope(below, on: level, paint: ground, spot: .floor(world), place) } else { addLevel(level, ground, place, spot: .floor(world)) }
        }
        for run in cell.runs {
            let isTop = run.upperBound == height, low = level(run.lowerBound), high = isTop ? top : level(run.upperBound), leans = isTop && cell.rise != .zero
            if !isTop || slope == nil, let upper { addLevel(high, upper, place, spot: .top(world)) }
            if run.lowerBound > 0 || cell.depth > 0, let wall { addUnderside(low, wall, place) }
            // Rows hang from the upper side, so whatever does not fit is missing at the bottom. Those below an opening do not follow a slope.
            let rows = leans ? cell.rows : height, first = leans ? rows - (cell.peak - run.lowerBound * LevelCell.parts + Int(cell.rise.max()) + LevelCell.parts - 1) / LevelCell.parts : run.lowerBound
            for step in first..<(isTop ? rows : cut == 0 ? run.upperBound : run.upperBound + 1) {
                for side in LevelSide.allCases {
                    let next = self.index(place.x + side.way.x, place.y + side.way.y), ends = side.corners, isPlain = isWhole[index] && isWhole[next]
                    if isPlain, isCovered(next, step: base.height + step) { continue }
                    let own = painted.isEmpty ? nil : map.paint(painted[LevelFace(cell: place.y * LevelMap.Chunk.size + place.x, side: side, step: step)] ?? 0)
                    guard let paint = own ?? wall else { continue }
                    let row = row(of: paint, fromTop: rows - 1 - step, of: rows, repeats: own != nil), bottom = low[ends]
                    let top = leans ? top[ends] &- Int32(rows - 1 - step) * Self.step : start[ends] &+ (Int32(step + 1) * Self.step - cut)
                    var parts = [Strip(low: top &- Self.step, high: pointwiseMin(top, high[ends]))]
                    if leans { parts = parts[0].without(Strip(low: Self.lowest, high: bottom)) } else { parts[0].low = pointwiseMax(parts[0].low, bottom) }
                    if !isPlain { parts = parts.flatMap { visible($0, side, next) } }
                    for part in parts { addSide(side, place, part, top: top, paint, row: row, spot: .side(world, side, step)) }
                }
            }
        }
        addWallsAround(cell, place, index, paint: side)
        if let slope {
            if let upper { addSlope(slope, on: top, paint: upper, spot: .top(world), place) }
            if let wall { addSlopeSides(slope, from: cell.solid == 0 ? foot(index) : top, on: top, place, wall) }
        }
    }

    /// Which part of a tile lies at a place in the level.
    private func inTile(_ place: Int) -> Int { (place % reach + reach) % reach }

    /// Whether another cell of this layer hides a side of a step next to it.
    private func isCovered(_ index: Int, step: Int) -> Bool {
        let cell = cells[index]
        guard cell.exists else { return false }
        let own = step - bases[index].height
        return own < 0 ? own < -cell.depth : own < LevelCell.highest && cell.solid >> UInt32(own) & 1 != 0
    }

    /// A part of a wall between two cells, seen from outside: how high it begins and ends at its left edge and at its right one.
    private struct Strip {
        var low: SIMD2<Int32>
        var high: SIMD2<Int32>
        /// Where both edges are, in parts of a cell from the left.
        var range = SIMD2<Int32>(0, unit)

        /// A line that goes from one side of the cell to the other one, at the edges of the strip.
        static func cut(_ line: SIMD2<Int32>, to range: SIMD2<Int32>) -> SIMD2<Int32> { range == SIMD2(0, unit) || line.x == line.y ? line : SIMD2(at(range.x, line), at(range.y, line)) }

        private static func at(_ place: Int32, _ line: SIMD2<Int32>) -> Int32 {
            let sum = Int(line.x) * Int(unit - place) + Int(line.y) * Int(place)
            return Int32((Double(sum) / Double(unit)).rounded(.toNearestOrAwayFromZero))
        }

        /// What is left beside something else, which reaches from one side of the cell to the other one.
        func without(_ other: Strip) -> [Strip] {
            let hidden = (low: Self.cut(other.low, to: range), high: Self.cut(other.high, to: range))
            func isBelow(_ first: SIMD2<Int32>, _ second: SIMD2<Int32>) -> Bool { first.x <= second.x && first.y <= second.y }
            if isBelow(hidden.high, low) || isBelow(high, hidden.low) { return [self] }
            // Where lines cross, both halves are looked at on their own.
            for (first, second) in [(low, hidden.low), (low, hidden.high), (high, hidden.low), (high, hidden.high)] {
                let start = Int(first.x) - Int(second.x), end = Int(first.y) - Int(second.y)
                guard start != 0, end != 0, (start < 0) != (end < 0) else { continue }
                let place = range.x + Int32((Double(range.y - range.x) * Double(start) / Double(start - end)).rounded())
                guard place > range.x, place < range.y else { continue }
                return part(from: range.x, to: place).without(other) + part(from: place, to: range.y).without(other)
            }
            // Now one is above the other all the way, except for what was lost to whole numbers.
            func isLower(_ first: SIMD2<Int32>, _ second: SIMD2<Int32>) -> Bool { first.x &+ first.y < second.x &+ second.y }
            var result: [Strip] = []
            if isLower(low, hidden.low) { result.append(Strip(low: pointwiseMin(low, hidden.low), high: isLower(high, hidden.low) ? high : hidden.low, range: range)) }
            if isLower(hidden.high, high) { result.append(Strip(low: pointwiseMin(isLower(hidden.high, low) ? low : hidden.high, high), high: high, range: range)) }
            return result
        }

        private func part(from start: Int32, to end: Int32) -> Strip {
            func at(_ line: SIMD2<Int32>, _ place: Int32) -> Int32 {
                let sum = Double(line.x) * Double(range.y - place) + Double(line.y) * Double(place - range.x)
                return Int32((sum / Double(range.y - range.x)).rounded(.toNearestOrAwayFromZero))
            }
            return Strip(low: SIMD2(at(low, start), at(low, end)), high: SIMD2(at(high, start), at(high, end)), range: SIMD2(start, end))
        }
    }

    private static let lowest = SIMD2<Int32>(repeating: -1_000_000), highest = SIMD2<Int32>(repeating: 1_000_000)

    /// The parts of a wall that the cell on its other side does not hide.
    private func visible(_ strip: Strip, _ side: LevelSide, _ index: Int) -> [Strip] {
        let cell = cells[index]
        guard cell.exists else { return [strip] }
        // Seen from over there, left is right.
        let ends = (left: side.opposite.corners.right, right: side.opposite.corners.left), start = start(index)[ends], top = top(index)[ends]
        // Below a ramp that was raised, everything is solid up to where that begins.
        var rest = strip.without(Strip(low: Self.lowest, high: cell.solid == 0 ? pointwiseMax(foot(index)[ends], top) : foot(index)[ends]))
        for run in cell.runs where !rest.isEmpty {
            let other = Strip(low: start &+ Int32(run.lowerBound) * Self.step, high: run.upperBound == cell.height ? top : start &+ Int32(run.upperBound) * Self.step)
            rest = rest.flatMap { $0.without(other) }
        }
        return rest
    }

    /// The walls between this cell and higher ground beside it, such as around a pit.
    private mutating func addWallsAround(_ cell: LevelCell, _ place: SIMD2<Int>, _ index: Int, paint: LevelPaint?) {
        for side in LevelSide.allCases {
            let next = place &+ side.way, beside = self.index(next.x, next.y), other = cells[beside]
            guard other.exists, bases[beside].height == bases[index].height else { continue }
            if isWhole[index], isWhole[beside], cell.solid != 0 || other.depth >= cell.depth { continue }
            // Seen from this cell.
            let ends = side.opposite.corners, own = (left: side.corners.right, right: side.corners.left)
            // Where the layer below is not even, that one has the wall.
            guard bases[beside].shift[ends] == bases[index].shift[own] else { continue }
            // In an opening, it can be seen as well.
            let high = foot(beside)[ends], low = foot(index)[own]
            let count = Int(max(high.x - low.x, high.y - low.y, 0) + Self.step - 1) / LevelCell.parts
            guard count > 0, let paint = paint ?? map.paint(other.side) ?? map.paint(other.floor)?.whole(reach) else { continue }
            for step in 0..<count {
                let top = high &- Int32(step) * Self.step, row = row(of: paint, fromTop: step, of: count, repeats: false)
                // It belongs to the cell next to it, and looks at this one.
                for part in visible(Strip(low: top &- Self.step, high: top), side.opposite, index) { addSide(side.opposite, next, part, top: top, paint, row: row, spot: .other(origin &+ place)) }
            }
        }
    }

    // MARK: Pictures on tiles

    /// How many steps a paint is high.
    private func steps(of paint: LevelPaint) -> Int { Self.steps(of: paint, map) }

    private static func steps(of paint: LevelPaint, _ map: LevelMap) -> Int { max(Int((Float(paint.rows * map.cell) / Float(map.step)).rounded()), 1) }

    /// Which part of a paint belongs on a step. The first row stays at the top of a wall and the last one at the bottom, and those between
    /// them repeat.
    private static func row(fromTop step: Int, of count: Int, rows: Int, repeats: Bool) -> Int {
        if repeats { return step % rows }
        if step == 0 || rows == 1 { return 0 }
        if step == count - 1 || rows == 2 { return rows - 1 }
        return 1 + (step - 1) % (rows - 2)
    }

    private func row(of paint: LevelPaint, fromTop step: Int, of count: Int, repeats: Bool) -> Int {
        Self.row(fromTop: step, of: count, rows: steps(of: paint), repeats: repeats)
    }

    /// Which column of a paint a wall shows, seen from outside.
    private static func column(of paint: LevelPaint, _ side: LevelSide, at world: SIMD2<Int>) -> Int {
        let along = switch side {
        case .north: -1 - world.x
        case .east: -1 - world.y
        case .south: world.x
        case .west: world.y
        }
        return (along % paint.columns + paint.columns) % paint.columns
    }

    private func column(of paint: LevelPaint, _ side: LevelSide, _ place: SIMD2<Int>) -> Int { Self.column(of: paint, side, at: origin &+ place) }

    /// Which part of a paint a step of a wall shows: a column, counted in cells, and a row, counted in steps.
    static func part(of paint: LevelPaint, _ side: LevelSide, _ world: SIMD2<Int>, fromTop step: Int, of count: Int, _ map: LevelMap) -> (column: Int, row: Int) {
        (column(of: paint, side, at: world), row(fromTop: step, of: count, rows: steps(of: paint, map), repeats: false))
    }

    // MARK: Shades

    private static let shades: [UInt8] = [255, 233, 212, 192]

    /// Whether something solid is right above a height at one corner of a cell, or right below it.
    private func isSolid(_ index: Int, _ height: Int32, at corner: Int, above: Bool) -> Bool {
        let top = tops[index], local = Int(height &- top.rise[corner]) + (above ? 1 : -1), bit = local / LevelCell.parts - (local % LevelCell.parts < 0 ? 1 : 0) + LevelStack.bitShift
        guard bit >= 0, bit < 64, solid[index] >> UInt64(bit) & 1 != 0 else { return false }
        // The last step may not be a whole one.
        return top.cut == 0 || bit != top.height - 1 + LevelStack.bitShift || local < Int(top.peak)
    }

    /// How dark a place is where four parts meet, by which of them are solid. The second one lies across from the first one, and so do the others.
    private static func darkness(_ first: Bool, _ second: Bool, _ third: Bool, _ fourth: Bool) -> Int {
        first && second || third && fourth ? 3 : (first ? 1 : 0) + (second ? 1 : 0) + (third ? 1 : 0) + (fourth ? 1 : 0)
    }

    /// Smaller cells do not make shades any smaller, so they fade over a whole tile. `darkness` tells how dark it is somewhere beside the place.
    private func shade(_ ways: [SIMD2<Int>], _ darkness: (SIMD2<Int>) -> Int) -> UInt8 {
        var result = Int(Self.shades[darkness(.zero)])
        for step in 1..<max(reach, 1) {
            for way in ways {
                let dark = 255 - Int(Self.shades[darkness(way &* step)])
                result = min(result, 255 - dark * (reach - step) / reach)
            }
        }
        return UInt8(result)
    }

    private static let around: [SIMD2<Int>] = [SIMD2(-1, -1), SIMD2(0, -1), SIMD2(1, -1), SIMD2(-1, 0), SIMD2(1, 0), SIMD2(-1, 1), SIMD2(0, 1), SIMD2(1, 1)]

    /// The corners of an upper side, from the lower left one on.
    private func shades(on heights: SIMD4<Int32>, _ place: SIMD2<Int>) -> [UInt8]? {
        guard map.hasShades else { return nil }
        var result: [UInt8] = []
        for corner in 0..<4 {
            let end = LevelRelief.ends[corner], height = heights[corner]
            result.append(shade(Self.around) { (way: SIMD2<Int>) -> Int in darkness(on: height, x: place.x + end.x + way.x, z: place.y + end.y + way.y) })
        }
        return result
    }

    /// The same for one corner of the grid, by the four cells around it.
    private func darkness(on height: Int32, x: Int, z: Int) -> Int {
        let northWest = isSolid(index(x - 1, z - 1), height, at: 1, above: true), southEast = isSolid(index(x, z), height, at: 3, above: true)
        let northEast = isSolid(index(x, z - 1), height, at: 0, above: true), southWest = isSolid(index(x - 1, z), height, at: 2, above: true)
        // Where everything is higher, the ground only goes up.
        return northWest && southEast && northEast && southWest ? 0 : Self.darkness(northWest, southEast, northEast, southWest)
    }

    /// The corners of a side, from the lower left one on.
    private func shades(of side: LevelSide, _ place: SIMD2<Int>, _ strip: Strip) -> [UInt8]? {
        guard map.hasShades else { return nil }
        let front = place &+ side.way, right = side.right.way, its = side.opposite.corners
        func shade(_ height: Int32, isRight: Bool) -> UInt8 {
            // The two cells in front of the wall that meet at this edge.
            let other: SIMD2<Int> = isRight ? front &+ right : front, first: SIMD2<Int> = other &- right
            return self.shade([right, SIMD2<Int>.zero &- right]) { (way: SIMD2<Int>) -> Int in
                let left = index(first.x + way.x, first.y + way.y), next = index(other.x + way.x, other.y + way.y)
                let leftAbove = isSolid(left, height, at: its.left, above: true), leftBelow = isSolid(left, height, at: its.left, above: false)
                let rightAbove = isSolid(next, height, at: its.right, above: true), rightBelow = isSolid(next, height, at: its.right, above: false)
                return leftAbove && leftBelow && rightAbove && rightBelow ? 0 : Self.darkness(leftAbove, rightBelow, rightAbove, leftBelow)
            }
        }
        return [shade(strip.low.x, isRight: false), shade(strip.low.y, isRight: true), shade(strip.high.y, isRight: true), shade(strip.high.x, isRight: false)]
    }

    // MARK: Tiles

    /// Something in the grid, along x and z in cells and upward in parts of a step.
    private func point(_ place: SIMD2<Float>, _ height: Int32) -> SIMD3<Int32> {
        let flat = SIMD2<Int32>(((place + SIMD2<Float>(origin)) * Float(Self.unit)).rounded(.toNearestOrAwayFromZero))
        return SIMD3(flat.x, height, flat.y)
    }

    private static func parts(_ steps: Float) -> Int32 { Int32((steps * Float(step)).rounded(.toNearestOrAwayFromZero)) }

    /// One tile that lies on the grid, or that leans.
    private mutating func addLevel(_ heights: LevelRelief, _ paint: LevelPaint, _ place: SIMD2<Int>, spot: LevelSpot) {
        let shades = shades(on: heights.corners, place)
        guard reach > 1 else { return addPlate(heights, paint, place, shades: shades, spot: spot) }
        parts.add(LevelTileParts.Plate(place: origin &+ place, heights: heights, paint: paint, shades: shades, spot: spot), reach)
    }

    /// An upper side, by how high its corners are. It is `count` cells long and wide.
    private mutating func addPlate(_ heights: LevelRelief, _ paint: LevelPaint, _ place: SIMD2<Int>, cells count: Int = 1, shades: [UInt8]?, spot: LevelSpot) {
        let size = Float(count), corners = LevelRelief.places.map { $0 * size }
        addPlate((0..<4).map { point(SIMD2<Float>(place) + corners[$0], heights.corners[$0]) }, isFlat: heights.isFlat, foldsThroughFirst: heights.foldsThroughFirst, paint, corners, shades, spot)
    }

    /// Puts parts together that still show one whole tile. All others stay as they are.
    private mutating func addParts() {
        for plate in parts.joinedPlates(reach) { addPlate(plate.heights, plate.paint, plate.place &- origin, cells: plate.count, shades: plate.shades, spot: plate.spot) }
        for row in parts.joinedRows(reach) { addRow(row) }
        parts = LevelTileParts()
    }

    /// Bent tiles are made of two halves, so that each of them is flat.
    private mutating func addPlate(
        _ points: [SIMD3<Int32>], isFlat: Bool, foldsThroughFirst: Bool, _ paint: LevelPaint, _ picture: [SIMD2<Float>], _ shades: [UInt8]?, _ spot: LevelSpot
    ) {
        if isFlat { return add(points, paint, picture, shades, spot) }
        for half in foldsThroughFirst ? [[0, 1, 2], [0, 2, 3]] : [[0, 1, 3], [1, 2, 3]] { add(half.map { points[$0] }, paint, half.map { picture[$0] }, shades.map { shades in half.map { shades[$0] } }, spot) }
    }

    private mutating func addUnderside(_ heights: LevelRelief, _ paint: LevelPaint, _ place: SIMD2<Int>) {
        let column = Float(column(of: paint, .south, place)), row = Float(paint.rows - 1 - inTile(origin.y + place.y))
        // Seen from below, the corners go the other way around.
        addPlate([3, 2, 1, 0].map { point(SIMD2<Float>(place) + LevelRelief.places[$0], heights.corners[$0]) }, isFlat: heights.isFlat, foldsThroughFirst: !heights.foldsThroughFirst, paint,
            [SIMD2(column, row + 1), SIMD2(column + 1, row + 1), SIMD2(column + 1, row), SIMD2(column, row)], nil, .other(origin &+ place))
    }

    /// One row of a wall. `top` is where the row begins, which may be higher than what can be seen of it.
    private mutating func addSide(_ side: LevelSide, _ place: SIMD2<Int>, _ strip: Strip, top: SIMD2<Int32>, _ paint: LevelPaint, row: Int, spot: LevelSpot) {
        let next = LevelTileParts.Row(
            place: origin &+ place, side: side, low: strip.low, high: strip.high, top: Strip.cut(top, to: strip.range), range: SIMD2<Float>(strip.range) / Float(Self.unit), paint: paint,
            column: column(of: paint, side, place), row: row, shades: shades(of: side, place, strip), spot: spot)
        if reach > 1 { parts.add(next, reach) } else { addRow(next) }
    }

    private mutating func addRow(_ row: LevelTileParts.Row) {
        let first = row.place &- origin, whole = (start: line(row.side, first).start, end: line(row.side, first &+ row.side.right.way &* (row.count - 1)).end), way = whole.end - whole.start
        let start = whole.start + way * row.range.x, end = whole.start + way * row.range.y, count = Float(row.count)
        let paint = row.paint, left = Float(row.column) + row.range.x * count, right = Float(row.column) + row.range.y * count, height = Float(paint.rows) / Float(steps(of: paint))
        func down(_ place: Int32, _ top: Int32) -> Float { (Float(row.row) + Float(top - place) / Float(Self.step)) * height }
        add([point(start, row.low.x), point(end, row.low.y), point(end, row.high.y), point(start, row.high.x)], paint,
            [SIMD2(left, down(row.low.x, row.top.x)), SIMD2(right, down(row.low.y, row.top.y)), SIMD2(right, down(row.high.y, row.top.y)), SIMD2(left, down(row.high.x, row.top.x))], row.shades, row.spot)
    }

    /// The lower edge of a side from left to right, seen from outside.
    private func line(_ side: LevelSide, _ place: SIMD2<Int>) -> (start: SIMD2<Float>, end: SIMD2<Float>) {
        let middle = SIMD2<Float>(place) + 0.5, out = SIMD2<Float>(side.way) / 2, right = SIMD2<Float>(side.right.way) / 2
        return (middle + out - right, middle + out + right)
    }

    /// The upper side of something that rises. The picture lies the way it would on level ground.
    private mutating func addSlope(_ slope: LevelSlope, on level: LevelRelief, paint: LevelPaint, spot: LevelSpot, _ place: SIMD2<Int>) {
        let heights = level + slope.relief
        if !slope.isStairs, reach > 1 { return parts.add(LevelTileParts.Plate(place: origin &+ place, heights: heights, paint: paint, shades: nil, spot: spot), reach) }
        if !slope.isStairs, !heights.isFlat { return addPlate(heights, paint, place, shades: nil, spot: spot) }
        let count = slope.stairs, way = SIMD2<Float>(slope.side.way), right = SIMD2<Float>(slope.side.turned(by: 1).way), middle = SIMD2<Float>(repeating: 0.5)
        for stair in 0..<count {
            let start = Float(stair) / Float(count), end = Float(stair + 1) / Float(count), (low, high) = slope.isStairs ? (slope.height(ofStair: stair), slope.height(ofStair: stair)) : (slope.low, slope.high)
            let corners = [(start, Float(0), low), (start, 1, low), (end, 1, high), (end, 0, high)].map { along, across, height in
                (place: middle + way * (along - 0.5) + right * (across - 0.5), height: height)
            }
            add(corners.map { point(SIMD2<Float>(place) + $0.place, Self.parts($0.height) + Int32(level.at($0.place).rounded())) }, paint, corners.map(\.place), nil, spot)
        }
    }

    /// What can be seen of the sides of something that rises. `foot` is where they begin, and `level` where the slope does.
    private mutating func addSlopeSides(_ slope: LevelSlope, from foot: LevelRelief, on level: LevelRelief, _ place: SIMD2<Int>, _ paint: LevelPaint) {
        let spot = LevelSpot.other(origin &+ place), height = Float(paint.rows) / Float(steps(of: paint)), back = slope.side, front = back.opposite
        func index(_ side: LevelSide) -> Int { self.index(place.x + side.way.x, place.y + side.way.y) }
        /// The same slope on the other side of an edge.
        func neighbor(_ side: LevelSide) -> LevelSlope? {
            let index = index(side), ends = side.opposite.corners
            guard let other = cells[index].slope, other.side == slope.side, other.count == slope.count, top(index)[(ends.right, ends.left)] == level[side.corners] else { return nil }
            return other
        }
        /// A part of a side up to a height, which counts from where the slope begins. `range` is where it is, from the left to the right.
        func add(_ side: LevelSide, _ left: Float, _ right: Float, _ range: SIMD2<Int32> = SIMD2(0, Self.unit)) {
            let ends = side.corners, start = level[ends], low = Strip.cut(foot[ends], to: range), high = Strip.cut(start, to: range) &+ SIMD2(Self.parts(left), Self.parts(right)), upper = Strip(low: low, high: high, range: range)
            let edge = line(side, place), column = Float(self.column(of: paint, side, place)), zero = min(start.x, start.y)
            // One row for every step, so that no part of the picture gets longer.
            for row in (min(low.x, low.y) - zero - Self.step + 1) / Self.step..<max((max(high.x, high.y) - zero + Self.step - 1) / Self.step, 1) {
                let bottom = zero + row * Self.step, from = SIMD2<Int32>(repeating: bottom), to = SIMD2<Int32>(repeating: bottom + Self.step)
                for part in upper.without(Strip(low: Self.lowest, high: from)).flatMap({ $0.without(Strip(low: to, high: Self.highest)) }).flatMap({ visible($0, side, index(side)) }) {
                    let share = SIMD2<Float>(part.range) / Float(Self.unit), left = edge.start + (edge.end - edge.start) * share.x, right = edge.start + (edge.end - edge.start) * share.y
                    func down(_ height: Int32) -> Float { Float(bottom + Self.step - height) / Float(Self.step) }
                    self.add([point(left, part.low.x), point(right, part.low.y), point(right, part.high.y), point(left, part.high.x)], paint,
                        [SIMD2(column + share.x, down(part.low.x) * height), SIMD2(column + share.y, down(part.low.y) * height), SIMD2(column + share.y, down(part.high.y) * height), SIMD2(column + share.x, down(part.high.x) * height)], nil, spot)
                }
            }
        }
        if neighbor(back)?.part != slope.part + 1 { add(back, slope.high, slope.high) }
        if neighbor(front)?.part != slope.part - 1 { add(front, slope.isStairs ? slope.heightBefore : slope.low, slope.isStairs ? slope.heightBefore : slope.low) }
        for side in [back.turned(by: 1), back.turned(by: 3)] where neighbor(side)?.part != slope.part {
            // Seen from outside, one of both sides rises to the right.
            let risesRight = side.right == back, count = slope.stairs
            for stair in 0..<count {
                let start = Int32((Float(stair) / Float(count) * Float(Self.unit)).rounded()), end = Int32((Float(stair + 1) / Float(count) * Float(Self.unit)).rounded())
                let (low, high) = slope.isStairs ? (slope.height(ofStair: stair), slope.height(ofStair: stair)) : (slope.low, slope.high)
                if risesRight { add(side, low, high, SIMD2(start, end)) } else { add(side, high, low, SIMD2(Self.unit - end, Self.unit - start)) }
            }
        }
        guard slope.isStairs else { return }
        // The front of every stair.
        let count = slope.stairs, edge = line(front, place), inward = SIMD2<Float>(back.way), column = Float(self.column(of: paint, front, place))
        for stair in 0..<count {
            let along = inward * Float(stair) / Float(count), low = stair == 0 ? slope.heightBefore : slope.height(ofStair: stair - 1), high = slope.height(ofStair: stair)
            func corner(_ end: SIMD2<Float>, _ height: Float) -> SIMD3<Int32> { point(end + along, Self.parts(height) + Int32(level.at(end + along - SIMD2<Float>(place)).rounded())) }
            self.add([corner(edge.start, low), corner(edge.end, low), corner(edge.end, high), corner(edge.start, high)], paint,
                [SIMD2(column, (1 - low) * height), SIMD2(column + 1, (1 - low) * height), SIMD2(column + 1, (1 - high) * height), SIMD2(column, (1 - high) * height)], nil, spot)
        }
    }

    /// Something that stands on the cell, such as a tree. It may be wider than that.
    private mutating func addPicture(_ paint: LevelPaint, _ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base) {
        let size = SIMD2(Float(paint.columns), Float(paint.rows)), spot = LevelSpot.picture(origin &+ place)
        for board in LevelBoard.boards(of: paint, on: cell, at: place, base: base, in: map) {
            let (low, high) = (Self.parts(board.low), Self.parts(board.high))
            add([point(board.start, low), point(board.end, low), point(board.end, high), point(board.start, high)], paint, [SIMD2(0, size.y), size, SIMD2(size.x, 0), .zero], nil, spot)
        }
    }

    // MARK: Adding

    /// Adds a tile. The picture counts in cells from the upper left corner of the paint.
    private mutating func add(_ points: [SIMD3<Int32>], _ paint: LevelPaint, _ picture: [SIMD2<Float>], _ shades: [UInt8]?, _ spot: LevelSpot) {
        var corners: [(point: Int32, uv: SIMD2<Float>, shade: UInt8)] = []
        for index in points.indices {
            let number = number(of: points[index])
            // A side that begins at the ground has only three corners.
            if corners.contains(where: { $0.point == number }) { continue }
            corners.append((number, paint.pixel(at: picture[index]), shades?[index] ?? 255))
        }
        guard corners.count >= 3 else { return }
        // Tiles are divided from their first corner to their third one. Going through the brighter ones looks the same on every side of a wall.
        if corners.count == 4, Int(corners[0].shade) + Int(corners[2].shade) < Int(corners[1].shade) + Int(corners[3].shade) { corners.append(corners.removeFirst()) }
        var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: paint.sheet)
        for (slot, corner) in corners.enumerated() {
            face.corners[slot] = corner.point
            face.setUV(corner.uv, at: slot)
            if corner.shade != 255 { face.setTint(RGBA(r: corner.shade, g: corner.shade, b: corner.shade, a: 255), at: slot) }
        }
        faces.append(face)
        if keepsSpots { spots.append(spot) }
    }

    private mutating func number(of place: SIMD3<Int32>) -> Int32 {
        if let known = numbers[place] { return known }
        let number = Int32(places.count)
        places.append(place)
        numbers[place] = number
        return number
    }
}
