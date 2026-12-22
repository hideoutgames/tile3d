import simd

/// The part of a sheet that new faces show, and how it is turned.
nonisolated struct TileBrush: Sendable, Equatable {
    /// In tiles, counted from the top left.
    var area = PixelRect(x: 0, y: 0, width: 1, height: 1)
    /// Quarter turns clockwise.
    private(set) var turns = 0
    private(set) var isFlippedX = false
    private(set) var isFlippedY = false

    /// Tiles covered in space, after turning.
    var columns: Int { turns % 2 == 0 ? area.width : area.height }
    var rows: Int { turns % 2 == 0 ? area.height : area.width }

    var isTransformed: Bool { turns != 0 || isFlippedX || isFlippedY }

    mutating func turn() {
        // Turning after a flip looks like turning the other way before it.
        turns = (turns + (isFlippedX != isFlippedY ? 3 : 1)) % 4
    }

    mutating func flipHorizontally() { isFlippedX.toggle() }
    mutating func flipVertically() { isFlippedY.toggle() }

    mutating func reset() { (turns, isFlippedX, isFlippedY) = (0, false, false) }

    /// Sheet pixels for a place inside one cell. Cells count from the bottom left of the brush and repeat endlessly.
    func pixel(cell: SIMD2<Int>, at point: SIMD2<Float>, tileSize: Int) -> SIMD2<Float> {
        let column = cell.x - Int((Float(cell.x) / Float(columns)).rounded(.down)) * columns
        let row = cell.y - Int((Float(cell.y) / Float(rows)).rounded(.down)) * rows
        var p = SIMD2((Float(column) + point.x) / Float(columns), (Float(row) + point.y) / Float(rows))
        if isFlippedX { p.x = 1 - p.x }
        if isFlippedY { p.y = 1 - p.y }
        for _ in 0..<turns { p = SIMD2(1 - p.y, p.x) }
        return SIMD2(Float(area.x) + p.x * Float(area.width), Float(area.y) + (1 - p.y) * Float(area.height)) * Float(tileSize)
    }

    /// Texture corners of one cell, counterclockwise from the bottom left.
    func corners(cell: SIMD2<Int>, tileSize: Int) -> [SIMD2<Float>] {
        [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map { pixel(cell: cell, at: $0, tileSize: tileSize) }
    }

    /// Texture corners for a block side. A brush with several rows shows its first row on top and its last below.
    func corners(for side: BlockSide, tileSize: Int) -> [SIMD2<Float>] {
        let row = switch side {
        case .top: rows - 1
        case .bottom: 0
        default: rows > 2 ? rows - 2 : 0
        }
        return corners(cell: SIMD2(0, row), tileSize: tileSize)
    }
}
