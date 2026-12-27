import Foundation
import simd

/// Cuts the tiles that were chosen on a sheet into the cells of a level. Pixels keep their size, so a tile may be larger or smaller than a cell.
nonisolated struct LevelBrush: Sendable {
    private let sheet: UUID
    private let tileSize: Int
    private let brush: TileBrush
    /// How many cells a tile covers from side to side, and how many tiles fill a cell.
    private let cells: Int
    private let tiles: Int
    /// In cells, after turning.
    let columns: Int
    let rows: Int
    /// Everything as a single picture, for walls and for what stands on the ground.
    let picture: LevelPaint

    init(_ brush: TileBrush, of sheet: Sheet, cell: Int) {
        (self.brush, self.sheet, tileSize) = (brush, sheet.id, sheet.tileSize)
        cells = tileSize > cell && tileSize % cell == 0 ? tileSize / cell : 1
        let fitting = cell > tileSize && cell % tileSize == 0 ? cell / tileSize : 1
        tiles = brush.columns >= fitting && brush.rows >= fitting ? fitting : 1
        (columns, rows) = (brush.columns * cells / tiles, brush.rows * cells / tiles)
        // A brush is turned before it is flipped, and a paint the other way around.
        let turns = brush.turns
        let turn = switch (brush.isFlippedX, brush.isFlippedY) {
        case (false, false): turns
        case (true, false): 4 + (4 - turns) % 4
        case (false, true): 4 + (6 - turns) % 4
        case (true, true): (turns + 2) % 4
        }
        let isTurned = turns % 2 == 1
        picture = LevelPaint(
            sheet: sheet.id, x: brush.area.x * tileSize, y: brush.area.y * tileSize, size: tileSize * tiles / cells, width: isTurned ? rows : columns, height: isTurned ? columns : rows,
            turn: turn)
    }

    private static func divide(_ value: SIMD2<Int>, _ count: Int) -> SIMD2<Int> {
        func divide(_ value: Int) -> Int { value >= 0 ? value / count : -((count - 1 - value) / count) }
        return SIMD2(divide(value.x), divide(value.y))
    }

    /// What a cell shows. `part` counts from the lower left cell of the brush, to the right and up, and goes on endlessly. The place decides
    /// what a random brush shows there.
    func paint(_ part: SIMD2<Int>, at place: SIMD2<Int>) -> LevelPaint? {
        let tile = Self.divide(part, cells), rest = part &- tile &* cells
        // All cells of one tile have to agree.
        let home = place &- SIMD2(rest.x, -rest.y), noise = brush.noise(at: SIMD3(Float(home.x), 0, Float(home.y)))
        func corner(_ x: Int, _ y: Int) -> SIMD2<Float> {
            if cells > 1 { return brush.pixel(cell: tile, at: (SIMD2<Float>(rest) + SIMD2(Float(x), Float(y))) / Float(cells), tileSize: tileSize, noise: noise) }
            return brush.pixel(cell: part &* tiles &+ SIMD2(x, y) &* (tiles - 1), at: SIMD2(Float(x), Float(y)), tileSize: tileSize, noise: noise)
        }
        return LevelPaint(corners: [corner(0, 0), corner(1, 0), corner(1, 1), corner(0, 1)], sheet: sheet)
    }

    /// The same for a side of a wall, which is as high as a tile. `tile` counts whole tiles, and `column` the cells in that.
    func paint(column: Int, ofTile tile: SIMD2<Int>, cells count: Int, at place: SIMD2<Int>) -> LevelPaint? {
        guard count > 1 else { return paint(tile, at: place) }
        let whole = (0..<count).compactMap { paint(tile &* count &+ SIMD2(column, count - 1 - $0), at: place &+ SIMD2(0, $0)) }
        guard whole.count == count, let first = whole.first else { return nil }
        // They only fit together when they are parts of one tile. Otherwise the first one is all there is room for.
        let next = first.whole(count).part(column, 0, 1, count)
        return zip(whole.indices, whole).allSatisfy { next.part(0, $0, 1, 1) == $1 } ? next : first
    }
}

nonisolated extension LevelMap {
    /// Cells that belong together with one of them.
    enum Region {
        /// Everything around it that looks the same and is as high.
        case connected
        /// Every cell that shows the same tile, wherever it is.
        case sameTile
    }

    /// What can be seen of a cell from above. In small cells, that is a part of a tile, and all parts of it count as the same.
    private func look(_ cell: LevelCell, _ tiles: [UInt16]) -> UInt16 {
        let number = cell.solid != 0 && cell.top != 0 ? cell.top : cell.floor
        return tiles.isEmpty ? number : tiles[Int(number)]
    }

    /// The first paint that shows a part of the same tile, for every one. Empty as long as cells are as large as tiles.
    private var wholeTiles: [UInt16] {
        guard tileCells > 1 else { return [] }
        var known: [LevelPaint: UInt16] = [:]
        return [0] + paints.enumerated().map { index, paint in
            let whole = paint.whole(tileCells), first = known[whole] ?? UInt16(index + 1)
            known[whole] = first
            return first
        }
    }

    /// On empty ground, the area ends at the borders of the level.
    func region(_ region: Region, around place: SIMD2<Int>) -> Set<SIMD2<Int>> {
        let first = self[place], tiles = wholeTiles, tile = look(first, tiles), exists = first.exists
        if region == .sameTile {
            var result: Set<SIMD2<Int>> = []
            if exists { forEachCell { if $1.exists, look($1, tiles) == tile { result.insert($0) } } }
            return result
        }
        guard let bounds = exists ? roughBounds : bounds, exists || all(place .>= bounds.low) && all(place .<= bounds.high) else { return [] }
        /// How high a side is at both ends. Ground that slopes up stays in one piece.
        func edge(_ cell: LevelCell, _ ends: (left: Int, right: Int)) -> SIMD2<Int32> { LevelRelief(cell.corners)[ends] }
        var result: Set = [place], next = [place]
        while let place = next.popLast() {
            let own = self[place]
            for side in LevelSide.allCases {
                let other = place &+ side.way
                guard all(other .>= bounds.low), all(other .<= bounds.high), !result.contains(other) else { continue }
                let cell = self[other], ends = side.opposite.corners
                guard cell.exists == exists, look(cell, tiles) == tile, (cell.slope == nil) == (first.slope == nil), edge(cell, (ends.right, ends.left)) == edge(own, side.corners) else { continue }
                result.insert(other)
                next.append(other)
            }
        }
        return result
    }
}
