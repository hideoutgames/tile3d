import Foundation
import simd

/// Puts tiles back together that lie in smaller cells. A level that was divided for a finer grid only has more tiles where somebody has changed
/// something since then.
nonisolated struct LevelTileParts {
    /// An upper side. Heights are in parts of a step.
    struct Plate {
        /// The first cell, at the upper left on a map.
        var place: SIMD2<Int>
        var heights: LevelRelief
        var paint: LevelPaint
        var shades: [UInt8]?
        var spot: LevelSpot
        /// How many cells it is long and wide.
        var count = 1
    }

    /// One row of a wall. Everything goes from left to right as seen from outside.
    struct Row {
        var place: SIMD2<Int>
        var side: LevelSide
        var low: SIMD2<Int32>
        var high: SIMD2<Int32>
        /// Where the row begins, which may be higher than what can be seen of it.
        var top: SIMD2<Int32>
        /// Where its left edge and its right one are, as parts of its length. Next to a slope, that can be less than all of it.
        var range = SIMD2<Float>(0, 1)
        var paint: LevelPaint
        var column: Int
        var row: Int
        var shades: [UInt8]?
        var spot: LevelSpot
        var count = 1

        /// How far to the right it is, wherever that begins.
        var along: Int {
            let right = side.right.way, axis = right.x != 0 ? 0 : 1
            return right[axis] > 0 ? place[axis] : -1 - place[axis]
        }
    }

    private enum Kind: Hashable { case floor, top, side(LevelSide), other }

    /// What belongs to the same tile, if it is one.
    private struct Home: Hashable {
        var kind: Kind
        /// Where that begins. On a wall, how far to the right it is and in which row of cells.
        var tile: SIMD2<Int>
        /// The step that it is on.
        var level: Int32 = 0
        var part = 0
    }

    // In the order in which they came, so that a level always has the same tiles.
    private var plates: [[Plate]] = []
    private var rows: [[Row]] = []
    private var homes: [Home: Int] = [:]
    /// Which part of a tile every paint shows.
    private var knownParts: [LevelPaint: SIMD2<Int>?] = [:]

    mutating func add(_ plate: Plate, _ count: Int) {
        // Tiles can begin anywhere, not only where whole ones would.
        let part = knownParts[plate.paint] ?? plate.paint.place(inTileOf: count), kind = if case .floor = plate.spot { Kind.floor } else { Kind.top }
        knownParts[plate.paint] = part
        var home = Home(kind: kind, tile: plate.place &- (part ?? .zero))
        // A cell can have several of them, such as below a window and above it.
        while let known = homes[home], plates[known].contains(where: { $0.place == plate.place }) { home.part += 1 }
        if let known = homes[home] { plates[known].append(plate) } else { (homes[home], plates) = (plates.count, plates + [[plate]]) }
    }

    mutating func add(_ row: Row, _ count: Int) {
        let across = row.side.way.x != 0 ? row.place.x : row.place.y, isOther = if case .other = row.spot { true } else { false }
        var home = Home(kind: .side(row.side), tile: SIMD2(row.along.divided(by: count), across), level: Int32(row.row) << 1 | (isOther ? 1 : 0))
        if case .side(_, _, let step, _) = row.spot { home.level = Int32(step) << 1 }
        // The same step can be seen in two parts, above and below something else.
        while let known = homes[home], rows[known].contains(where: { $0.place == row.place }) { home.part += 1 }
        if let known = homes[home] { rows[known].append(row) } else { (homes[home], rows) = (rows.count, rows + [[row]]) }
    }

    /// Between two ends, the same as for everything that was divided.
    private static func between(_ first: Int32, _ last: Int32, _ index: Int, of count: Int) -> Int32 {
        let sum = Int(first) * (count - index) + Int(last) * index
        return Int32((Double(sum) / Double(count)).rounded(.toNearestOrAwayFromZero))
    }

    private static func between(_ first: UInt8, _ last: UInt8, _ index: Int, of count: Int) -> UInt8 { UInt8(between(Int32(first), Int32(last), index, of: count)) }

    /// Nobody can see a small difference between two shades.
    private static func isClose(_ first: UInt8, _ second: UInt8) -> Bool { abs(Int(first) - Int(second)) <= 3 }

    // MARK: Upper sides

    func joinedPlates(_ count: Int) -> [Plate] { plates.flatMap { plates in Self.joined(plates, count).map { [$0] } ?? plates } }

    private static func joined(_ plates: [Plate], _ count: Int) -> Plate? {
        guard count > 1, plates.count == count * count, let first = plates.first, let part = first.paint.place(inTileOf: count) else { return nil }
        let corner = first.place &- part, whole = first.paint.whole(count)
        var cells = [Plate?](repeating: nil, count: count * count)
        for plate in plates {
            let place = plate.place &- corner
            guard all(place .>= 0), all(place .< count) else { return nil }
            cells[place.y * count + place.x] = plate
        }
        let last = count - 1
        guard let southWest = cells[last * count], let southEast = cells[count * count - 1], let northEast = cells[last], let northWest = cells[0] else { return nil }
        let heights = LevelRelief(SIMD4(southWest.heights.corners.x, southEast.heights.corners.y, northEast.heights.corners.z, northWest.heights.corners.w))
        var shades: [UInt8]?
        if let first = southWest.shades, let second = southEast.shades, let third = northEast.shades, let fourth = northWest.shades { shades = [first[0], second[1], third[2], fourth[3]] }
        for row in 0..<count {
            for column in 0..<count {
                guard let plate = cells[row * count + column], plate.paint == whole.part(column, row, 1, 1) else { return nil }
                for corner in 0..<4 {
                    let place: SIMD2<Int> = SIMD2(column, row) &+ LevelRelief.ends[corner]
                    guard plate.heights.corners[corner] == heights.at(Int32(place.x), Int32(place.y), of: Int32(count)) else { return nil }
                    guard let shades, let own = plate.shades?[corner] else { continue }
                    let upper = between(shades[3], shades[2], place.x, of: count), lower = between(shades[0], shades[1], place.x, of: count)
                    guard isClose(between(upper, lower, place.y, of: count), own) else { return nil }
                }
            }
        }
        let spot = if case .floor = first.spot { LevelSpot.floor(corner, cells: count) } else { LevelSpot.top(corner, cells: count) }
        return Plate(place: corner, heights: heights, paint: whole, shades: shades, spot: spot, count: count)
    }

    // MARK: Walls

    func joinedRows(_ count: Int) -> [Row] { rows.flatMap { rows in Self.joined(rows, count).map { [$0] } ?? rows } }

    private static func joined(_ rows: [Row], _ count: Int) -> Row? {
        guard count > 1, rows.count == count, case let rows = rows.sorted(by: { $0.along < $1.along }), let first = rows.first, let last = rows.last else { return nil }
        guard zip(rows, rows.dropFirst()).allSatisfy({ $0.along + 1 == $1.along && $0.row == $1.row && $0.spot.isOther == $1.spot.isOther }), rows.allSatisfy({ $0.range == SIMD2(0, 1) }) else { return nil }
        var next = first
        (next.low.y, next.high.y, next.top.y, next.count) = (last.low.y, last.high.y, last.top.y, count)
        if let left = first.shades, let right = last.shades { next.shades = [left[0], right[1], right[2], left[3]] }
        if rows.allSatisfy({ $0.paint == first.paint }), first.paint.columns > 1 {
            guard zip(rows, rows.dropFirst()).allSatisfy({ $0.column + 1 == $1.column }) else { return nil }
        } else {
            // Single columns of one tile.
            var paint = first.paint
            paint.x = rows.map(\.paint.x).min()!
            paint.y = rows.map(\.paint.y).min()!
            if paint.turn % 2 == 0 { paint.width = count } else { paint.height = count }
            guard first.paint.columns == 1, rows.indices.allSatisfy({ paint.part($0, 0, 1, paint.rows) == rows[$0].paint }) else { return nil }
            (next.paint, next.column) = (paint, 0)
        }
        for (index, row) in rows.enumerated() {
            func fits(_ line: SIMD2<Int32>, _ whole: SIMD2<Int32>) -> Bool {
                line.x == between(whole.x, whole.y, index, of: count) && line.y == between(whole.x, whole.y, index + 1, of: count)
            }
            guard fits(row.low, next.low), fits(row.high, next.high), fits(row.top, next.top) else { return nil }
            guard let all = next.shades, let own = row.shades else { continue }
            guard isClose(between(all[0], all[1], index, of: count), own[0]), isClose(between(all[0], all[1], index + 1, of: count), own[1]) else { return nil }
            guard isClose(between(all[3], all[2], index + 1, of: count), own[2]), isClose(between(all[3], all[2], index, of: count), own[3]) else { return nil }
        }
        if case .side(let place, let side, let step, _) = first.spot { next.spot = .side(place, side, step, cells: count) }
        return next
    }
}

private nonisolated extension LevelSpot {
    var isOther: Bool { if case .other = self { true } else { false } }
}
