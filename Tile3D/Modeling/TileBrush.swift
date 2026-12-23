import simd

/// The part of a sheet that new faces show, and how it is turned.
nonisolated struct TileBrush: Sendable, Equatable, Codable {
    /// In tiles, counted from the top left.
    var area = PixelRect(x: 0, y: 0, width: 1, height: 1)
    /// Quarter turns clockwise.
    private(set) var turns = 0
    private(set) var isFlippedX = false
    private(set) var isFlippedY = false
    /// Each place gets any one of the chosen tiles instead of the next one in the pattern.
    var mixesTiles = false
    /// Each tile lies turned some way.
    var turnsRandomly = false
    /// Changes with every stroke, so that drawing again gives another result.
    var seed: UInt32 = 0

    /// Tiles covered in space, after turning.
    var columns: Int { turns % 2 == 0 ? area.width : area.height }
    var rows: Int { turns % 2 == 0 ? area.height : area.width }

    var isTransformed: Bool { turns != 0 || isFlippedX || isFlippedY }
    var isRandom: Bool { mixesTiles || turnsRandomly }

    mutating func turn() {
        // Turning after a flip looks like turning the other way before it.
        turns = (turns + (isFlippedX != isFlippedY ? 3 : 1)) % 4
    }

    mutating func flipHorizontally() { isFlippedX.toggle() }
    mutating func flipVertically() { isFlippedY.toggle() }

    /// Sheet pixels for a place inside one cell. Cells count from the bottom left of the brush and repeat endlessly.
    /// `noise` decides what a random brush shows there.
    func pixel(cell: SIMD2<Int>, at point: SIMD2<Float>, tileSize: Int, noise: UInt32 = 0) -> SIMD2<Float> {
        var column = cell.x - Int((Float(cell.x) / Float(columns)).rounded(.down)) * columns
        var row = cell.y - Int((Float(cell.y) / Float(rows)).rounded(.down)) * rows
        var point = point
        if mixesTiles {
            column = Int(noise >> 4) % columns
            row = Int(noise >> 16) % rows
        }
        // Turning single tiles would tear a larger picture apart.
        if turnsRandomly, mixesTiles || area.width * area.height == 1 {
            for _ in 0..<noise % 4 { point = SIMD2(1 - point.y, point.x) }
        }
        // Counted in tiles from here on, which keeps whole pixels whole.
        var size = SIMD2(Float(columns), Float(rows))
        var p = SIMD2(Float(column), Float(row)) + point
        if isFlippedX { p.x = size.x - p.x }
        if isFlippedY { p.y = size.y - p.y }
        for _ in 0..<turns {
            p = SIMD2(size.y - p.y, p.x)
            size = SIMD2(size.y, size.x)
        }
        return (SIMD2(Float(area.x), Float(area.y)) + SIMD2(p.x, size.y - p.y)) * Float(tileSize)
    }

    /// Texture corners of one cell, counterclockwise from the bottom left.
    func corners(cell: SIMD2<Int>, tileSize: Int, noise: UInt32 = 0) -> [SIMD2<Float>] {
        [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map { pixel(cell: cell, at: $0, tileSize: tileSize, noise: noise) }
    }

    /// Texture corners for one side of a single block.
    func corners(for side: BlockSide, tileSize: Int) -> [SIMD2<Float>] { corners(cell: cell(.zero, on: side), tileSize: tileSize) }

    /// The cell that a side of a block shows. A column of two or three tiles stands for top, sides and bottom.
    func cell(_ cell: SIMD2<Int>, on side: BlockSide) -> SIMD2<Int> {
        guard columns == 1, rows == 2 || rows == 3, !mixesTiles else { return cell }
        return switch side {
        case .top: SIMD2(0, rows - 1)
        case .bottom: .zero
        default: SIMD2(0, rows - 2)
        }
    }

    /// A number that looks random but is always the same for one place and one stroke.
    func noise(at place: SIMD3<Float>) -> UInt32 {
        guard isRandom else { return 0 }
        let cell = SIMD3<Int32>((place * 8).rounded(.toNearestOrAwayFromZero))
        var value = UInt32(bitPattern: cell.x) &* 73_856_093 ^ UInt32(bitPattern: cell.y) &* 19_349_663 ^ UInt32(bitPattern: cell.z) &* 83_492_791
        value ^= seed &* 2_654_435_761
        value = (value ^ value >> 16) &* 0x45D9_F3B
        value = (value ^ value >> 16) &* 0x45D9_F3B
        return value ^ value >> 16
    }
}
