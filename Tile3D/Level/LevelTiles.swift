import Foundation
import simd

/// The tiles of one layer in one piece of the grid.
///
/// Places are counted in cells and steps, and kept as whole numbers, so that tiles that meet share their corners exactly.
nonisolated struct LevelTiles {
    /// Parts of a cell or of a step.
    static let unit: Int32 = 64

    private let map: LevelMap
    private let layer: Int
    private let origin: SIMD2<Int>
    private let painted: [LevelFace: UInt16]
    private let keepsSpots: Bool
    private(set) var places: [SIMD3<Int32>] = []
    private(set) var faces: [Face] = []
    private(set) var spots: [LevelSpot] = []
    private var numbers: [SIMD3<Int32>: Int32] = [:]

    // The piece with one cell more on every side.
    private static let width = LevelMap.Chunk.size + 2
    private var cells = [LevelCell](repeating: LevelCell(), count: width * width)
    private var bases = [LevelStack.Base](repeating: .init(), count: width * width)
    private var solid = [UInt64](repeating: 0, count: width * width)

    init(map: LevelMap, layer: Int, key: SIMD2<Int>, keepsSpots: Bool, columns: (SIMD2<Int>) -> (bases: [LevelStack.Base], solid: [UInt64])?) {
        (self.map, self.layer, self.keepsSpots) = (map, layer, keepsSpots)
        let size = LevelMap.Chunk.size
        origin = key &* size
        painted = map.chunks[key]?.painted ?? [:]
        for z in -1...1 {
            for x in -1...1 {
                let around = key &+ SIMD2(x, z), chunk = map.chunks[around], column = columns(around)
                guard chunk != nil || column != nil else { continue }
                for row in max(z * size, -1)..<min(z * size + size, size + 1) {
                    for place in max(x * size, -1)..<min(x * size + size, size + 1) {
                        let from = (row - z * size) * size + place - x * size, to = Self.index(place, row)
                        if let chunk { cells[to] = chunk.cells[from] }
                        if let column { (bases[to], solid[to]) = (column.bases[from], column.solid[from]) }
                    }
                }
            }
        }
    }

    private static func index(_ x: Int, _ z: Int) -> Int { (z + 1) * width + x + 1 }

    mutating func make() {
        for z in 0..<LevelMap.Chunk.size {
            for x in 0..<LevelMap.Chunk.size {
                let index = Self.index(x, z), cell = cells[index]
                if cell.exists { addCell(cell, SIMD2(x, z), base: bases[index]) }
                if let paint = map.paint(cell.picture) { addPicture(paint, cell, SIMD2(x, z), base: bases[index]) }
            }
        }
    }

    // MARK: Cells

    private mutating func addCell(_ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base) {
        let ground = map.paint(cell.floor), upper = map.paint(cell.top) ?? ground, wall = map.paint(cell.side), height = cell.height
        let world = origin &+ place, slope = cell.slope
        if let ground, cell.solid & 1 == 0, cell.solid != 0 || slope == nil {
            if cell.height == 0, let below = base.slope {
                addSlope(below, on: base.height, paint: ground, spot: .floor(world), place)
            } else {
                addLevel(base.height - cell.depth, ground, place, spot: .floor(world))
            }
        }
        for run in cell.runs {
            if run.upperBound < height || slope == nil, let paint = upper ?? wall { addLevel(base.height + run.upperBound, paint, place, spot: .top(world)) }
            if run.lowerBound > 0 || cell.depth > 0, let paint = wall ?? upper { addUnderside(base.height + run.lowerBound, paint, place) }
            for step in run {
                for side in LevelSide.allCases where !isCovered(place, side, step: base.height + step) {
                    let own = painted.isEmpty ? nil : map.paint(painted[LevelFace(cell: place.y * LevelMap.Chunk.size + place.x, side: side, step: step)] ?? 0)
                    guard let paint = own ?? wall ?? upper else { continue }
                    addSide(side, place, step: base.height + step, paint, row: row(of: paint, fromTop: height - 1 - step, of: height, repeats: own != nil), spot: .side(world, side, step))
                }
            }
        }
        if cell.solid == 0, cell.depth > 0 { addPit(cell, place, base: base, paint: wall) }
        if let slope {
            if let paint = upper ?? wall { addSlope(slope, on: base.height + height, paint: paint, spot: .top(world), place) }
            if let paint = wall ?? upper { addSlopeSides(slope, cell, place, base: base, paint) }
        }
    }

    private func isSolid(_ index: Int, _ step: Int) -> Bool {
        let bit = step + LevelStack.bitShift
        return bit >= 0 && bit < 64 && solid[index] >> UInt64(bit) & 1 != 0
    }

    /// Whether something else of this layer hides a side of a step.
    private func isCovered(_ place: SIMD2<Int>, _ side: LevelSide, step: Int) -> Bool {
        let index = Self.index(place.x + side.way.x, place.y + side.way.y), cell = cells[index]
        guard cell.exists else { return false }
        let own = step - bases[index].height
        return own < 0 ? own < -cell.depth : own < LevelCell.highest && cell.solid >> UInt32(own) & 1 != 0
    }

    /// The walls around ground that was lowered.
    private mutating func addPit(_ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base, paint: LevelPaint?) {
        for side in LevelSide.allCases {
            let index = Self.index(place.x + side.way.x, place.y + side.way.y), other = cells[index]
            guard other.exists, bases[index].height == base.height, other.depth < cell.depth else { continue }
            guard let paint = paint ?? map.paint(other.side) ?? map.paint(other.floor) else { continue }
            let next = SIMD2(place.x + side.way.x, place.y + side.way.y), count = cell.depth - other.depth
            for step in 0..<count {
                // It belongs to the cell next to it, and looks at this one.
                addSide(side.opposite, next, step: base.height - other.depth - 1 - step, paint, row: row(of: paint, fromTop: step, of: count, repeats: false), spot: .other(origin &+ place))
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

    private static let shades: [UInt8] = [255, 224, 196, 172]

    /// How dark a corner is, by what stands around it.
    private func shade(_ first: Bool, _ second: Bool, _ corner: Bool) -> UInt8 {
        Self.shades[first && second ? 3 : (first ? 1 : 0) + (second ? 1 : 0) + (corner ? 1 : 0)]
    }

    /// The corners of something level, from the lower left one on.
    private func shades(on level: Int, _ place: SIMD2<Int>) -> [UInt8]? {
        guard map.hasShades else { return nil }
        func at(_ x: Int, _ z: Int) -> Bool { isSolid(Self.index(place.x + x, place.y + z), level) }
        let north = at(0, -1), east = at(1, 0), south = at(0, 1), west = at(-1, 0)
        return [shade(west, south, at(-1, 1)), shade(east, south, at(1, 1)), shade(east, north, at(1, -1)), shade(west, north, at(-1, -1))]
    }

    /// The corners of a side, from the lower left one on.
    private func shades(of side: LevelSide, _ place: SIMD2<Int>, step: Int) -> [UInt8]? {
        guard map.hasShades else { return nil }
        let front = place &+ side.way, right = side.right.way
        func at(_ across: Int, _ up: Int) -> Bool { isSolid(Self.index(front.x + right.x * across, front.y + right.y * across), step + up) }
        let left = at(-1, 0), other = at(1, 0), below = at(0, -1), above = at(0, 1)
        return [shade(left, below, at(-1, -1)), shade(other, below, at(1, -1)), shade(other, above, at(1, 1)), shade(left, above, at(-1, 1))]
    }

    // MARK: Tiles

    /// One tile that lies level.
    private mutating func addLevel(_ level: Int, _ paint: LevelPaint, _ place: SIMD2<Int>, spot: LevelSpot) {
        let x = Float(place.x), z = Float(place.y), y = Float(level)
        add([SIMD3(x, y, z + 1), SIMD3(x + 1, y, z + 1), SIMD3(x + 1, y, z), SIMD3(x, y, z)], paint, [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), .zero], shades(on: level, place), spot)
    }

    private mutating func addUnderside(_ level: Int, _ paint: LevelPaint, _ place: SIMD2<Int>) {
        let x = Float(place.x), z = Float(place.y), y = Float(level), column = Float(column(of: paint, .south, place)), row = Float(paint.rows - 1)
        add([SIMD3(x, y, z), SIMD3(x + 1, y, z), SIMD3(x + 1, y, z + 1), SIMD3(x, y, z + 1)], paint,
            [SIMD2(column, row + 1), SIMD2(column + 1, row + 1), SIMD2(column + 1, row), SIMD2(column, row)], nil, .other(origin &+ place))
    }

    private mutating func addSide(_ side: LevelSide, _ place: SIMD2<Int>, step: Int, _ paint: LevelPaint, row: Int, spot: LevelSpot) {
        let edge = line(side, place), low = Float(step), column = Float(column(of: paint, side, place)), height = Float(paint.rows) / Float(steps(of: paint)), top = Float(row) * height
        add([SIMD3(edge.start.x, low, edge.start.y), SIMD3(edge.end.x, low, edge.end.y), SIMD3(edge.end.x, low + 1, edge.end.y), SIMD3(edge.start.x, low + 1, edge.start.y)], paint,
            [SIMD2(column, top + height), SIMD2(column + 1, top + height), SIMD2(column + 1, top), SIMD2(column, top)], shades(of: side, place, step: step), spot)
    }

    /// The lower edge of a side from left to right, seen from outside.
    private func line(_ side: LevelSide, _ place: SIMD2<Int>) -> (start: SIMD2<Float>, end: SIMD2<Float>) {
        let middle = SIMD2<Float>(place) + 0.5, out = SIMD2<Float>(side.way) / 2, right = SIMD2<Float>(side.right.way) / 2
        return (middle + out - right, middle + out + right)
    }

    /// The upper side of something that rises. The picture lies the way it would on level ground.
    private mutating func addSlope(_ slope: LevelSlope, on level: Int, paint: LevelPaint, spot: LevelSpot, _ place: SIMD2<Int>) {
        let count = slope.stairs, way = SIMD2<Float>(slope.side.way), right = SIMD2<Float>(slope.side.turned(by: 1).way), middle = SIMD2<Float>(repeating: 0.5)
        for stair in 0..<count {
            let start = Float(stair) / Float(count), end = Float(stair + 1) / Float(count), rise = slope.high - slope.low
            let high = slope.low + rise * end, low = slope.isStairs ? high : slope.low + rise * start
            let corners = [(start, Float(0), low), (start, 1, low), (end, 1, high), (end, 0, high)].map { along, across, height in
                (place: middle + way * (along - 0.5) + right * (across - 0.5), height: height)
            }
            add(corners.map { SIMD3(Float(place.x) + $0.place.x, Float(level) + $0.height, Float(place.y) + $0.place.y) }, paint, corners.map(\.place), nil, spot)
        }
    }

    /// What can be seen of the sides of something that rises.
    private mutating func addSlopeSides(_ slope: LevelSlope, _ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base, _ paint: LevelPaint) {
        let level = base.height + cell.height, spot = LevelSpot.other(origin &+ place)
        let height = Float(paint.rows) / Float(steps(of: paint))
        func neighbor(_ side: LevelSide) -> LevelSlope? {
            let index = Self.index(place.x + side.way.x, place.y + side.way.y)
            guard let other = cells[index].slope, bases[index].height + cells[index].height == level, other.side == slope.side, other.count == slope.count else { return nil }
            return other
        }
        /// A part of a side, by how far it is from the left and how high it is.
        func add(_ side: LevelSide, _ corners: [SIMD2<Float>]) {
            let edge = line(side, place), shift = Float(self.column(of: paint, side, place))
            let points = corners.map { corner -> SIMD3<Float> in
                let along = edge.start + (edge.end - edge.start) * corner.x
                return SIMD3(along.x, Float(level) + corner.y, along.y)
            }
            self.add(points, paint, corners.map { SIMD2(shift + $0.x, (1 - $0.y) * height) }, nil, spot)
        }
        let back = slope.side, front = back.opposite
        if !isCovered(place, back, step: level), neighbor(back)?.part != slope.part + 1 { add(back, [.zero, SIMD2(1, 0), SIMD2(1, slope.high), SIMD2(0, slope.high)]) }
        if slope.part > 0, !isCovered(place, front, step: level), neighbor(front)?.part != slope.part - 1 { add(front, [.zero, SIMD2(1, 0), SIMD2(1, slope.low), SIMD2(0, slope.low)]) }
        for side in [back.turned(by: 1), back.turned(by: 3)] where !isCovered(place, side, step: level) && neighbor(side)?.part != slope.part {
            // Seen from outside, one of both sides rises to the right.
            let risesRight = side.right == back
            func corners(_ start: Float, _ end: Float, _ low: Float, _ high: Float) -> [SIMD2<Float>] {
                risesRight ? [SIMD2(start, 0), SIMD2(end, 0), SIMD2(end, high), SIMD2(start, low)] : [SIMD2(1 - end, 0), SIMD2(1 - start, 0), SIMD2(1 - start, low), SIMD2(1 - end, high)]
            }
            let count = slope.stairs, rise = slope.high - slope.low
            for stair in 0..<count {
                let start = Float(stair) / Float(count), end = Float(stair + 1) / Float(count), high = slope.low + rise * end
                add(side, corners(start, end, slope.isStairs ? high : slope.low, high))
            }
        }
        guard slope.isStairs else { return }
        // The front of every stair.
        let count = slope.stairs, rise = slope.high - slope.low, edge = line(front, place), inward = SIMD2<Float>(back.way), shift = Float(self.column(of: paint, front, place))
        for stair in 0..<count {
            let along = inward * Float(stair) / Float(count), low = slope.low + rise * Float(stair) / Float(count), high = slope.low + rise * Float(stair + 1) / Float(count)
            let start = edge.start + along, end = edge.end + along, floor = Float(level)
            self.add([SIMD3(start.x, floor + low, start.y), SIMD3(end.x, floor + low, end.y), SIMD3(end.x, floor + high, end.y), SIMD3(start.x, floor + high, start.y)], paint,
                [SIMD2(shift, (1 - low) * height), SIMD2(shift + 1, (1 - low) * height), SIMD2(shift + 1, (1 - high) * height), SIMD2(shift, (1 - high) * height)], nil, spot)
        }
    }

    /// Something that stands on the cell, such as a tree. It may be wider than that.
    private mutating func addPicture(_ paint: LevelPaint, _ cell: LevelCell, _ place: SIMD2<Int>, base: LevelStack.Base) {
        let width = Float(paint.columns), height = Float(paint.rows * map.cell) / Float(map.step)
        let slope = cell.slope ?? (cell.height == 0 ? base.slope : nil), low = Float(base.height + cell.height) + (slope?.height(at: SIMD2(0.5, 0.5)) ?? 0)
        let foot = SIMD2(Float(place.x), Float(place.y) + 0.5), spot = LevelSpot.picture(origin &+ place)
        func stand(_ start: SIMD2<Float>, _ end: SIMD2<Float>) {
            add([SIMD3(start.x, low, start.y), SIMD3(end.x, low, end.y), SIMD3(end.x, low + height, end.y), SIMD3(start.x, low + height, start.y)], paint,
                [SIMD2(0, Float(paint.rows)), SIMD2(width, Float(paint.rows)), SIMD2(width, 0), .zero], nil, spot)
        }
        switch cell.stand {
        case .front: stand(foot, foot + SIMD2(width, 0))
        case .side: stand(SIMD2(foot.x + 0.5, foot.y + 0.5), SIMD2(foot.x + 0.5, foot.y + 0.5 - width))
        case .cross:
            let middle = foot + SIMD2(width / 2, 0), reach = width / 2 * Float(0.5).squareRoot()
            stand(middle - reach, middle + reach)
            stand(middle + SIMD2(-reach, reach), middle + SIMD2(reach, -reach))
        }
    }

    // MARK: Adding

    /// Adds a tile. The picture counts in cells from the upper left corner of the paint.
    private mutating func add(_ points: [SIMD3<Float>], _ paint: LevelPaint, _ picture: [SIMD2<Float>], _ shades: [UInt8]?, _ spot: LevelSpot) {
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

    private mutating func number(of point: SIMD3<Float>) -> Int32 {
        let shift = SIMD3(Float(origin.x), 0, Float(origin.y))
        let key = SIMD3<Int32>(((point + shift) * Float(Self.unit)).rounded(.toNearestOrAwayFromZero))
        if let known = numbers[key] { return known }
        let number = Int32(places.count)
        places.append(key)
        numbers[key] = number
        return number
    }
}
