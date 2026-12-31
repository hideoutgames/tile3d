import Foundation
import simd

/// What a piece takes up on a texture, in cells. It may have gaps that others find room in.
nonisolated struct PieceShape: Hashable {
    var size: SIMD2<Int>
    /// The cells of every row, as runs from left to right.
    var rows: [[Range<Int>]]

    /// Everything that some outlines touch, with a border around them. The piece begins as far inside of its first cell as the border is wide.
    init(_ outlines: [[SIMD2<Double>]], size pixels: SIMD2<Int>, cell: Int, border: Int) {
        let columns = (pixels.x + 2 * border + cell - 1) / cell, count = (pixels.y + 2 * border + cell - 1) / cell
        var isTaken = [Bool](repeating: false, count: columns * count)
        for outline in outlines {
            outline.map { $0 + Double(border) }.eachRow(cell: Double(cell), border: Double(border), slack: 1e-3) { row, cells in
                guard row >= 0, row < count else { return }
                for x in max(cells.lowerBound, 0)..<max(min(cells.upperBound, columns), max(cells.lowerBound, 0)) { isTaken[row * columns + x] = true }
            }
        }
        self.size = SIMD2(columns, count)
        rows = (0..<count).map { y in
            var runs: [Range<Int>] = [], start: Int?
            for x in 0...columns {
                let isFull = x < columns && isTaken[y * columns + x]
                if isFull { start = start ?? x } else if let first = start { (runs, start) = (runs + [first..<x], nil) }
            }
            return runs
        }
    }

    var count: Int { rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } } }
}

nonisolated extension [SIMD2<Double>] {
    /// Goes through the rows of cells that a convex outline reaches into, and tells which cells of each one it touches. With a border it reaches
    /// that much farther to all sides.
    func eachRow(cell: Double = 1, border: Double = 0, slack: Double = 0.02, _ body: (Int, Range<Int>) -> Void) {
        let low = reduce(self[0], simd_min), high = reduce(self[0], simd_max)
        let first = Int(((low.y - border + slack) / cell).rounded(.down)), last = Int(((high.y + border - slack) / cell).rounded(.down))
        guard first <= last else { return }
        for row in first...last {
            let top = Double(row) * cell - border + slack, bottom = Double(row + 1) * cell + border - slack
            var left = Double.infinity, right = -Double.infinity
            for index in indices {
                let a = self[index], b = self[index + 1 < count ? index + 1 : 0], fall = b.y - a.y
                if Swift.max(a.y, b.y) < top || Swift.min(a.y, b.y) > bottom { continue }
                // The part of the side that is in this row.
                let from = abs(fall) < 1e-12 ? 0 : Swift.min(Swift.max((top - a.y) / fall, 0), 1), to = abs(fall) < 1e-12 ? 1 : Swift.min(Swift.max((bottom - a.y) / fall, 0), 1)
                let (one, other) = (a.x + (b.x - a.x) * from, a.x + (b.x - a.x) * to)
                (left, right) = (Swift.min(left, one, other), Swift.max(right, one, other))
            }
            guard left <= right else { continue }
            let start = Int(((left - border + slack) / cell).rounded(.down)), end = Int(((right + border - slack) / cell).rounded(.down))
            if start <= end { body(row, start..<end + 1) }
        }
    }
}

/// Finds places for pieces on a texture. Everything is counted in cells of a few pixels. Seen from far away, the pixels of a cell come together in
/// one, and in none of them two pieces do.
nonisolated struct TextureRoom {
    /// In pixels.
    let cell: Int
    let border: Int
    private(set) var size: SIMD2<Int>
    /// One bit for each cell, row by row.
    private var taken: [UInt64]
    private let words: Int
    /// Pieces of the same shape look for a place where the last one has found it.
    private var starts: [PieceShape: Int] = [:]

    /// The largest texture, in pixels. More would take too much memory on small iPads.
    static let longest = 4096

    /// How fine the cells of a texture are, and how wide the border around its pieces. Finer textures have wider ones, or colors would run into each
    /// other when a model is seen from the same distance.
    static func measures(for sheet: Sheet) -> (cell: Int, border: Int) {
        let detail = max(sheet.unwrapping?.detail ?? 1, 1), border = max(min(sheet.tileSize / 8, 2 * detail), 1)
        return (2 * border, border)
    }

    init(_ pixels: PixelSize, for sheet: Sheet) {
        (cell, border) = Self.measures(for: sheet)
        size = SIMD2(pixels.width / cell, pixels.height / cell)
        words = (size.x + 63) / 64
        taken = [UInt64](repeating: 0, count: words * size.y)
    }

    /// Marks everything that an outline touches, with a border around it.
    mutating func take(_ outline: [SIMD2<Double>]) {
        outline.eachRow(cell: Double(cell), border: Double(border), slack: 1e-3) { row, cells in
            guard row >= 0, row < size.y else { return }
            for x in max(cells.lowerBound, 0)..<max(min(cells.upperBound, size.x), max(cells.lowerBound, 0)) { taken[row * words + x / 64] |= 1 << UInt64(x % 64) }
        }
    }

    /// Places a piece as far up as it goes, and then as far to the left. Returns its cell, or nil when there is no room.
    mutating func place(_ shape: PieceShape) -> SIMD2<Int>? {
        guard shape.size.x <= size.x, shape.size.y <= size.y else { return nil }
        for y in stride(from: starts[shape] ?? 0, through: size.y - shape.size.y, by: 1) {
            guard let x = column(for: shape, row: y) else { continue }
            starts[shape] = y
            for (row, runs) in shape.rows.enumerated() {
                for run in runs { for cell in run { taken[(y + row) * words + (x + cell) / 64] |= 1 << UInt64((x + cell) % 64) } }
            }
            return SIMD2(x, y)
        }
        starts[shape] = size.y
        return nil
    }

    /// The first column where all cells of a piece are free.
    private func column(for shape: PieceShape, row: Int) -> Int? {
        let last = size.x - shape.size.x
        var blocked = [UInt64](repeating: 0, count: words)
        for (index, runs) in shape.rows.enumerated() {
            let start = (row + index) * words
            for run in runs {
                // Every column from which the run would meet something.
                var cells = Array(taken[start..<start + words]), length = 1
                guard cells.contains(where: { $0 != 0 }) else { continue }
                while length < run.count {
                    let step = min(length, run.count - length)
                    Self.shift(cells, by: step).enumerated().forEach { cells[$0.offset] |= $0.element }
                    length += step
                }
                let moved = run.lowerBound == 0 ? cells : Self.shift(cells, by: run.lowerBound)
                var isFull = true
                for word in 0..<words {
                    blocked[word] |= moved[word]
                    if blocked[word] != .max { isFull = false }
                }
                if isFull { return nil }
            }
        }
        for word in 0..<words where blocked[word] != .max {
            let place = word * 64 + (~blocked[word]).trailingZeroBitCount
            return place <= last ? place : nil
        }
        return nil
    }

    /// Moves all bits to the left end.
    private static func shift(_ bits: [UInt64], by count: Int) -> [UInt64] {
        let whole = count / 64, rest = UInt64(count % 64)
        return bits.indices.map { index in
            let low = index + whole < bits.count ? bits[index + whole] : 0
            guard rest > 0 else { return low }
            let high = index + whole + 1 < bits.count ? bits[index + whole + 1] : 0
            return low >> rest | high << (64 - rest)
        }
    }

    // MARK: Whole textures

    /// Finds the smallest texture that has room for everything, with sides that are powers of two, because some engines resize everything else.
    /// Returns where the upper left corner of every piece goes, in pixels. Nil when there is too much of it.
    static func arrange(_ pieces: [TexturePiece], for sheet: Sheet) -> (size: PixelSize, places: [SIMD2<Int>])? {
        let (cell, border) = measures(for: sheet), shapes = pieces.map { PieceShape($0.outlines, size: $0.size, cell: cell, border: border) }
        let least = shapes.reduce(0) { $0 + $1.count } * cell * cell, widest = shapes.map { $0.size.x * cell }.max() ?? 1, highest = shapes.map { $0.size.y * cell }.max() ?? 1
        let sides = (0...).lazy.map { max(cell, 4) << $0 }.prefix { $0 <= longest }
        var sizes: [PixelSize] = []
        for width in sides { for height in sides where width >= widest && height >= highest && width * height >= least { sizes.append(PixelSize(width: width, height: height)) } }
        // A long and narrow one has to save at least half of the pixels. For something that is long and narrow itself, it does.
        func cost(_ size: PixelSize) -> Int { size.width * size.height * (max(size.width, size.height) > 2 * min(size.width, size.height) ? 2 : 1) }
        for size in sizes.sorted(by: { (cost($0), max($0.width, $0.height), -$0.width) < (cost($1), max($1.width, $1.height), -$1.width) }) {
            var room = TextureRoom(size, for: sheet)
            if let places = room.place(shapes) { return (size, places) }
        }
        return nil
    }

    /// Finds room for all pieces beside whatever is there. Returns where their upper left corners go, in pixels.
    mutating func place(_ pieces: [TexturePiece]) -> [SIMD2<Int>]? { place(pieces.map { PieceShape($0.outlines, size: $0.size, cell: cell, border: border) }) }

    /// Large ones first, because small ones find a place between them.
    private mutating func place(_ shapes: [PieceShape]) -> [SIMD2<Int>]? {
        var places = [SIMD2<Int>](repeating: SIMD2(0, 0), count: shapes.count)
        let order = shapes.indices.sorted { a, b in
            let (first, second) = (shapes[a].size, shapes[b].size)
            return (first.y, first.x, -a) > (second.y, second.x, -b)
        }
        for index in order {
            guard let place = place(shapes[index]) else { return nil }
            places[index] = place &* cell &+ border
        }
        return places
    }
}
