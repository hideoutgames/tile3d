import simd

/// Which cells of a map nobody can walk through. Files say that with tiles, shapes and numbers of any size, so every cell is looked at in
/// eight rows of eight spots.
nonisolated struct MapCover: Sendable {
    /// One bit for each spot, from the upper left one on.
    private var cells: [SIMD2<Int>: UInt64] = [:]
    /// The first and the last cell that count. A shape in a file may go on far beyond the map.
    private let low: SIMD2<Int>
    private let high: SIMD2<Int>
    /// A damaged file must not keep anybody waiting.
    private var patience = 1 << 24

    init(from low: SIMD2<Int> = SIMD2(repeating: -2 * LevelMap.limit), to high: SIMD2<Int> = SIMD2(repeating: 2 * LevelMap.limit)) { (self.low, self.high) = (low, high) }

    /// Every cell that is covered by more than a third.
    var blocked: [SIMD2<Int>] { cells.keys.filter(blocks) }

    func blocks(_ place: SIMD2<Int>) -> Bool { (cells[place] ?? 0).nonzeroBitCount > 21 }

    mutating func add(_ place: SIMD2<Int>, _ spots: UInt64 = .max) {
        if all(place .>= low), all(place .<= high) { cells[place, default: 0] |= spots }
    }

    mutating func add(_ other: MapCover, at place: SIMD2<Int> = .zero) {
        patience -= other.cells.count
        guard patience > 0 else { return }
        for (way, spots) in other.cells { add(place &+ way, spots) }
    }

    /// Adds every spot whose middle is inside of a shape. Its corners are counted in cells.
    mutating func add(_ shape: [SIMD2<Double>]) {
        guard shape.count > 2, shape.allSatisfy({ abs($0.x) < 1e12 && abs($0.y) < 1e12 }) else { return }
        let corners = shape.map { $0 * 8 }, sides = corners.indices.map { (corners[$0], corners[($0 + 1) % corners.count]) }
        func spots(_ start: Double, _ end: Double) -> Range<Int> {
            let first = Int((start - 0.5).rounded(.up))
            return first..<max(Int((end - 0.5).rounded(.up)), first)
        }
        let least = corners.reduce(corners[0], simd_min), most = corners.reduce(corners[0], simd_max), rows = spots(least.y, most.y).clamped(to: low.y * 8..<high.y * 8 + 8)
        if corners.count == 4, sides.allSatisfy({ $0.x == $1.x || $0.y == $1.y }) { return fill(spots(least.x, most.x), rows) }
        for row in rows {
            let y = Double(row) + 0.5, crossings = sides.compactMap { a, b in (a.y <= y) != (b.y <= y) ? a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) : nil }.sorted()
            patience -= corners.count
            guard patience > 0 else { return }
            for index in stride(from: 0, to: crossings.count - 1, by: 2) { fill(spots(crossings[index], crossings[index + 1]), row..<row + 1) }
        }
    }

    private mutating func fill(_ columns: Range<Int>, _ rows: Range<Int>) {
        let columns = columns.clamped(to: low.x * 8..<high.x * 8 + 8)
        guard !columns.isEmpty, !rows.isEmpty else { return }
        for y in rows.lowerBound >> 3...(rows.upperBound - 1) >> 3 {
            patience -= columns.count >> 3 + 1
            guard patience > 0 else { return }
            let top = max(rows.lowerBound - y * 8, 0), height = min(rows.upperBound - y * 8, 8) - top
            let down: UInt64 = (height == 8 ? .max : 1 << UInt64(height * 8) - 1) << UInt64(top * 8)
            for x in columns.lowerBound >> 3...(columns.upperBound - 1) >> 3 {
                let left = max(columns.lowerBound - x * 8, 0), width = min(columns.upperBound - x * 8, 8) - left
                let across: UInt64 = (1 << UInt64(width) - 1) << UInt64(left)
                cells[SIMD2(x, y), default: 0] |= across &* 0x0101_0101_0101_0101 & down
            }
        }
    }
}
