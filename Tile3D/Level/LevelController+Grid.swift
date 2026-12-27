import Foundation
import simd

/// Building on a grid whose cells are larger or smaller than those of the level.
///
/// A level has cells as small as anybody has needed so far. As long as nobody builds on a finer grid, tools only see it in smaller cells, and the
/// first real change divides them. After that, every tool still works on whole cells of the grid, or on whole tiles from where a finger came down.
extension LevelController {
    /// Cells of the level that change together.
    struct Pieces {
        /// The upper left cell of the first piece. All others are counted from there.
        var corner: SIMD2<Int>
        /// How many cells it is from one piece to the next.
        var unit: Int
        /// A large brush reaches beyond its piece: the way to its upper left cell, and how many cells it covers.
        var start = SIMD2<Int>.zero
        var size: SIMD2<Int>

        /// The piece that a cell belongs to.
        func piece(_ cell: SIMD2<Int>) -> SIMD2<Int> { (cell &- corner).divided(by: unit) }

        func cells(_ piece: SIMD2<Int>) -> [SIMD2<Int>] {
            let first = corner &+ start &+ piece &* unit
            return (0..<size.x * size.y).map { first &+ SIMD2($0 % size.x, $0 / size.x) }
        }

        /// Which part of a picture belongs on a cell, when that has its lower left corner in the first piece.
        func part(_ cell: SIMD2<Int>) -> SIMD2<Int> { SIMD2(cell.x - corner.x - start.x, corner.y + start.y + size.y - 1 - cell.y) }
    }

    // MARK: Cells of the grid

    /// How many cells of the level a tile has from side to side, and how many a cell of the grid has.
    var tileCells: Int { ground.stack.tileCells }
    var span: Int { max(editor.gridPixels / ground.stack.cell, 1) }

    /// The cell of the grid around a cell of the level.
    func gridCell(_ place: SIMD2<Int>) -> Pieces {
        let span = span
        return Pieces(corner: place.divided(by: span) &* span, unit: span, size: SIMD2(repeating: span))
    }

    /// Where a stroke with a brush begins. On a grid that is finer than its tiles, a finger is in the middle of the first one, and the others follow
    /// tile by tile.
    func pieces(for brush: LevelBrush, at hit: LevelHit) -> Pieces {
        let span = span, tile = tileCells
        guard span < tile else { return pieces(for: brush, from: hit.cell.divided(by: span) &* span, unit: span) }
        return pieces(for: brush, from: SIMD2(corner(ofTileAt: hit, axis: 0), corner(ofTileAt: hit, axis: 1)), unit: tile)
    }

    func pieces(for brush: LevelBrush, from corner: SIMD2<Int>, unit: Int) -> Pieces {
        let size = SIMD2(max(brush.columns, unit), max(brush.rows, unit)), more = size &- unit, half = more / (2 * unit) &* unit
        return Pieces(corner: corner, unit: unit, start: SIMD2(-half.x, half.y - more.y), size: size)
    }

    /// Where a whole tile begins that has a finger in its middle, as far as the grid allows.
    func corner(ofTileAt hit: LevelHit, axis: Int) -> Int {
        let span = span, tile = tileCells, cell = hit.cell[axis]
        guard span < tile else { return cell.divided(by: span) * span }
        // A finger on a wall is right between two cells.
        let place = min(max(axis == 0 ? hit.point.x : hit.point.z, Float(cell)), Float(cell) + 0.999)
        return Int(((place - Float(tile) / 2) / Float(span) + 0.5).rounded(.down)) * span
    }

    /// Finds the upper left cell of the tile that a cell shows a part of.
    func tileCorners(in map: LevelMap) -> (SIMD2<Int>) -> SIMD2<Int> {
        let count = map.tileCells
        guard count > 1 else { return { $0 } }
        var known: [UInt16: SIMD2<Int>] = [:]
        return { place in
            let cell = map[place], number = cell.solid != 0 && cell.top != 0 ? cell.top : cell.floor
            let part = known[number] ?? map.paint(number)?.place(inTileOf: count) ?? .zero
            known[number] = part
            return place &- part
        }
    }

    /// How many tiles some cells are, as people read it.
    func tiles(_ cells: Int) -> String { Fraction.write(Double(cells) / Double(tileCells)) }

    // MARK: Smaller cells

    private static func divisor(_ first: Int, _ second: Int) -> Int { second == 0 ? first : divisor(second, first % second) }

    /// How often the cells of some layers have to be divided for the grid.
    private func count(for stack: LevelStack) -> Int { editor.mode == .level ? stack.cell / Self.divisor(stack.cell, editor.gridPixels) : 1 }

    /// Whether cells of the grid can have this many pixels in the level in hand.
    func canBuild(on pixels: Int) -> Bool {
        let stack = saved.stack, count = stack.cell / Self.divisor(stack.cell, pixels)
        return stack.maps.allSatisfy { $0.canBeRefined(by: count) }
    }

    /// Layers in cells that are small enough for the grid. Nil when they are, or when that is not possible.
    func divided(_ stack: LevelStack) -> [LevelMap]? {
        let count = count(for: stack)
        guard count > 1 else { return nil }
        let key = stack.maps.map(\.revision)
        if let known = knownCells, known.key == key, known.count == count { return known.maps }
        let maps = stack.maps.allSatisfy { $0.canBeRefined(by: count) } ? stack.maps.map { $0.refined(by: count) } : nil
        knownCells = (key, count, maps)
        return maps
    }

    /// Divides the cells of the level in hand, whatever the grid is. Returns whether that was possible.
    func divideCells(by count: Int) -> Bool {
        guard let layer, let found = object?.levelStack(around: layer.id), found.stack.maps.allSatisfy({ $0.canBeRefined(by: count) }) else { return false }
        editor.change { project in
            for (id, map) in zip(found.ids, found.stack.maps) { if let place = project.place(ofLayer: id) { project.objects[place.object].layers[place.layer].level = map.refined(by: count) } }
        }
        return true
    }

    /// Whether the level is too large for a grid like this, or has too few pixels.
    var isGridTooFine: Bool {
        let stack = saved.stack
        return count(for: stack) > 1 && divided(stack) == nil
    }

    /// Whether a version of a layer only differs from another one in the size of its cells.
    func isSame(_ first: Revision, _ second: Revision) -> Bool {
        first == second || knownCells.map { known in known.maps?.indices.contains { known.key[$0] == first && known.maps![$0].revision == second } ?? false } ?? false
    }

    /// Cells that were selected are no longer the same ones.
    func gridSizeChanged() {
        guard editor.mode == .level else { return }
        hovered = nil
        clearSelection()
    }
}
