import Foundation
import simd

/// The grid that new things land on, counted in tiles.
///
/// Its cells can be larger or smaller than a tile. Tiles keep their size either way, or their pixels would no longer match.
nonisolated struct BuildGrid: Equatable, Sendable {
    /// The side of a cell.
    var size: Float = 1

    /// The corner of the cell that a place is in.
    func cell<Vector: SIMD>(_ place: Vector) -> Vector where Vector.Scalar == Float { (place / size).rounded(.down) * size }

    /// The corner of a whole tile around a place. On a fine grid it goes where the place is in the middle of the tile.
    func tile<Vector: SIMD>(_ place: Vector) -> Vector where Vector.Scalar == Float {
        size < 1 ? ((place - 0.5) / size + 0.5).rounded(.down) * size : cell(place)
    }

    /// The closest line.
    func line<Vector: SIMD>(_ place: Vector) -> Vector where Vector.Scalar == Float { (place / size).rounded(.toNearestOrAwayFromZero) * size }
    func line(_ value: Float) -> Float { (value / size).rounded(.toNearestOrAwayFromZero) * size }

    /// Whether a place is on a line in every direction, except for what a hand cannot see.
    func holds<Vector: SIMD>(_ place: Vector) -> Bool where Vector.Scalar == Float {
        let gap = (place - line(place)) / size
        return gap.indices.allSatisfy { abs(gap[$0]) < 0.02 }
    }
}

extension Editor {
    /// The smallest and the largest cell, in tiles.
    static let gridSizes = 1.0 / 64...16

    /// How many pixels a cell of the grid has from side to side, on a sheet with tiles of this size. Lines between pixels would be of no use.
    ///
    /// Levels are made of cells, so there it has to be a whole part of a tile, or half tiles more than one.
    func gridPixels(tile: Int) -> Int {
        let pixels = min(max(Int((gridSize * Double(tile)).rounded()), 1), tile * 16)
        guard mode == .level else { return pixels }
        if pixels < tile { return Self.parts(of: tile).min { (abs($0 - pixels), -$0) < (abs($1 - pixels), -$1) } ?? tile }
        let half = tile % 2 == 0 ? tile / 2 : tile
        return Int((Double(pixels) / Double(half)).rounded()) * half
    }

    private static func parts(of tile: Int) -> [Int] { (1...tile).filter { tile % $0 == 0 } }

    /// Tiles of the sheet in hand, or of a level, count as one.
    private var gridTile: Int { mode == .level ? levels.saved.stack.maps[0].tile : activeSheet?.plainTileSize ?? project.pixelsPerUnit }
    var gridPixels: Int { gridPixels(tile: gridTile) }

    /// The side of a cell of the grid, in space.
    var gridLength: Float { Float(gridPixels) / Float(project.pixelsPerUnit) }

    /// What the grid really has, because it keeps to whole pixels. Typing a third of a tile gives the closest number of them.
    var exactGridSize: Double { Double(gridPixels) / Double(gridTile) }

    /// The next size that fits the tiles, such as half of one, or two. Nil when there is no other one.
    func nextGridSize(isLarger: Bool) -> Double? {
        let tile = gridTile, now = gridPixels, sizes = Self.parts(of: tile) + [2, 4, 8, 16].map { $0 * tile }
        guard let next = isLarger ? sizes.first(where: { $0 > now }) : sizes.last(where: { $0 < now }), mode != .level || levels.canBuild(on: next) else { return nil }
        return Double(next) / Double(tile)
    }

    func setGridSize(_ size: Double) {
        guard size > 0 else { return }
        gridSize = min(max(size, Self.gridSizes.lowerBound), Self.gridSizes.upperBound)
    }
}

/// Numbers that people type and read, such as 1, 0.5 or 0.0625.
nonisolated enum Fraction {
    static func read(_ text: String) -> Double? { Double(text.replacing(NumberEntry.separator, with: ".")) }

    /// As short as it can be without becoming another number.
    static func write(_ value: Double) -> String {
        for digits in 0..<4 {
            let factor = pow(10, Double(digits)), rounded = (value * factor).rounded() / factor
            if abs(rounded - value) < 0.0004 { return rounded.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never)) }
        }
        return value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never))
    }
}
