import Foundation

/// How a picture is divided into tiles.
nonisolated struct SheetGrid: Hashable, Sendable {
    var tileSize = 16
    /// Empty pixels around the whole sheet.
    var margin = 0
    /// Empty pixels between two tiles.
    var spacing = 0

    func columns(in width: Int) -> Int { max(1, (width - 2 * margin + spacing) / max(tileSize + spacing, 1)) }
    func rows(in height: Int) -> Int { max(1, (height - 2 * margin + spacing) / max(tileSize + spacing, 1)) }

    /// Where a tile sits in the picture.
    func tile(column: Int, row: Int) -> PixelRect {
        PixelRect(x: margin + column * (tileSize + spacing), y: margin + row * (tileSize + spacing), width: tileSize, height: tileSize)
    }

    /// The tiles moved together, without the gaps.
    func pack(_ image: PixelImage) -> PixelImage {
        guard margin > 0 || spacing > 0 else { return image }
        let columns = columns(in: image.width), rows = rows(in: image.height)
        var result = PixelImage(width: columns * tileSize, height: rows * tileSize)
        for row in 0..<rows {
            for column in 0..<columns { result.stamp(image.cropped(to: tile(column: column, row: row)), x: column * tileSize, y: row * tileSize) }
        }
        return result
    }

    /// A grid that fits the picture, judged by the gaps between tiles and by common tile sizes.
    static func guess(for image: PixelImage) -> SheetGrid {
        let sizes = [16, 32, 8, 24, 48, 64, 18, 20, 12]
        for spacing in 1...2 {
            for size in sizes {
                for margin in [0, spacing] {
                    let grid = SheetGrid(tileSize: size, margin: margin, spacing: spacing)
                    let columns = grid.columns(in: image.width), rows = grid.rows(in: image.height)
                    guard columns * rows > 3, columns * (size + spacing) - spacing + 2 * margin == image.width,
                          rows * (size + spacing) - spacing + 2 * margin == image.height, grid.hasEmptyGaps(in: image) else { continue }
                    return grid
                }
            }
        }
        for size in sizes where image.width % size == 0 && image.height % size == 0 && max(image.width, image.height) / size <= 64 {
            return SheetGrid(tileSize: size)
        }
        return SheetGrid(tileSize: min(16, image.width, image.height))
    }

    /// Whether everything between the tiles has the same color.
    private func hasEmptyGaps(in image: PixelImage) -> Bool {
        let step = tileSize + spacing, first = tileSize + margin
        guard first < image.width, first < image.height else { return false }
        let color = image[first, 0]
        func isGap(_ place: Int) -> Bool { place < margin || (place - margin) % step >= tileSize }
        for y in 0..<image.height {
            for x in 0..<image.width where (isGap(x) || isGap(y)) && image[x, y] != color { return false }
        }
        return true
    }
}

nonisolated extension Sheet {
    func tile(at point: PixelPoint) -> PixelPoint {
        PixelPoint(x: (point.x - point.x.wrapped(tileSize)) / tileSize, y: (point.y - point.y.wrapped(tileSize)) / tileSize)
    }

    func area(ofTile tile: PixelPoint) -> PixelRect {
        PixelRect(x: tile.x * tileSize, y: tile.y * tileSize, width: tileSize, height: tileSize)
    }

    func contains(tile: PixelPoint) -> Bool { tile.x >= 0 && tile.y >= 0 && tile.x < columns && tile.y < rows }

    /// The tiles that an area touches, counted in tiles.
    func tiles(touching area: PixelRect) -> PixelRect {
        let first = tile(at: PixelPoint(x: area.x, y: area.y)), last = tile(at: PixelPoint(x: area.maxX - 1, y: area.maxY - 1))
        return PixelRect(from: first, to: last).intersection(PixelRect(x: 0, y: 0, width: columns, height: rows))
    }

    /// Whether no layer has anything inside of an area.
    func isEmpty(in area: PixelRect) -> Bool {
        let area = area.intersection(bounds)
        return layers.allSatisfy { layer in
            (area.y..<area.maxY).allSatisfy { y in
                layer.image.pixels[y * width + area.x..<y * width + area.maxX].allSatisfy { $0.a == 0 }
            }
        }
    }
}

nonisolated extension Face {
    /// The sheet pixels that a face shows, rounded outward.
    var pixelArea: PixelRect {
        let area = uvBounds
        // Rounding errors must not pull in a row from the tile next door.
        let left = Int((area.min.x + 0.01).rounded(.down)), top = Int((area.min.y + 0.01).rounded(.down))
        let right = Int((area.max.x - 0.01).rounded(.up)), bottom = Int((area.max.y - 0.01).rounded(.up))
        return PixelRect(x: left, y: top, width: max(right - left, 1), height: max(bottom - top, 1))
    }
}

nonisolated extension Project {
    /// The tiles of a sheet that any object shows, with all pictures of those that move.
    func usedTiles(of sheet: Sheet) -> Set<PixelPoint> {
        var result: Set<PixelPoint> = []
        var last: PixelRect?
        for layer in allLayers where !layer.isCollision {
            for face in layer.mesh.faces where face.sheet == sheet.id {
                let area = face.pixelArea
                if area == last { continue }
                last = area
                let tiles = sheet.tiles(touching: area)
                for y in tiles.y..<max(tiles.maxY, tiles.y) {
                    for x in tiles.x..<max(tiles.maxX, tiles.x) { result.insert(PixelPoint(x: x, y: y)) }
                }
            }
        }
        for tile in sheet.moving where !result.isDisjoint(with: sheet.tiles(in: tile.area)) { result.formUnion(tile.areas.flatMap(sheet.tiles(in:))) }
        return result
    }
}
