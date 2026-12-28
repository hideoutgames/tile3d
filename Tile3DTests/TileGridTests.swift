import Testing
@testable import Tile3D

struct TileGridTests {
    /// The tile set, with every tile moved apart.
    private func spread(spacing: Int, margin: Int, fill: RGBA = .clear) -> PixelImage {
        let sheet = Sheet.tileSet, tiles = sheet.composite, step = 16 + spacing
        var out = PixelImage(width: sheet.columns * step - spacing + 2 * margin, height: sheet.rows * step - spacing + 2 * margin, fill: fill)
        for row in 0..<sheet.rows {
            for column in 0..<sheet.columns {
                let tile = tiles.cropped(to: PixelRect(x: column * 16, y: row * 16, width: 16, height: 16))
                out.stamp(tile, x: margin + column * step, y: margin + row * step)
            }
        }
        return out
    }

    private func enlarged(_ image: PixelImage, _ scale: Int) -> PixelImage {
        var pixels: [RGBA] = []
        for y in 0..<image.height * scale { for x in 0..<image.width * scale { pixels.append(image[x / scale, y / scale]) } }
        return PixelImage(width: image.width * scale, height: image.height * scale, pixels: pixels)
    }

    @Test func findsTheSizeOfTheTileSet() {
        #expect(TileGrid(recognizing: Sheet.tileSet.composite) == TileGrid(tileSize: 16))
    }

    @Test func findsAnotherSize() {
        for sheet in Project.blocks().sheets {
            #expect(TileGrid(recognizing: sheet.composite) == TileGrid(tileSize: 18), "\(sheet.name)")
        }
    }

    @Test func findsPlainColors() {
        #expect(TileGrid(recognizing: Project.starter().sheets[0].composite) == TileGrid(tileSize: 16))
    }

    @Test(arguments: [(1, 0), (2, 0), (1, 1), (2, 2)]) func findsGaps(spacing: Int, margin: Int) {
        for fill in [RGBA.clear, RGBA(r: 255, g: 0, b: 255, a: 255)] {
            let image = spread(spacing: spacing, margin: margin, fill: fill)
            let grid = TileGrid(recognizing: image)
            #expect(grid == TileGrid(tileSize: 16, spacing: spacing, margin: margin))
            let packed = grid.pack(image)
            #expect(packed.width == Sheet.tileSet.width && packed.height == Sheet.tileSet.height)
            if fill == .clear { #expect(packed.pixels == Sheet.tileSet.composite.pixels) }
        }
    }

    @Test(arguments: [2, 3, 4]) func undoesEnlarging(scale: Int) {
        let image = Sheet.tileSet.composite
        #expect(enlarged(image, scale).withoutEnlargement.pixels == image.pixels)
        #expect(image.withoutEnlargement.width == image.width)
    }

    /// Some pictures are made a lot larger, so that somebody sees their pixels.
    @Test(arguments: [5, 16, 20, 24, 37, 64]) func undoesAnyEnlarging(scale: Int) {
        for tile in [SpriteTile.mushroom, .door, .fire] { #expect(enlarged(tile.image, scale).withoutEnlargement.pixels == tile.image.pixels, "\(tile)") }
        // Something of one color could have any size. A tile is left of it.
        #expect(PixelImage(width: 64 * scale, height: 64 * scale, fill: .white).withoutEnlargement.width >= 8)
    }

    @Test func survivesOddPictures() {
        #expect(TileGrid(recognizing: PixelImage(width: 1, height: 1)).tileSize == 4)
        #expect(TileGrid(recognizing: PixelImage(width: 64, height: 64)).tileSize == 16)
        let odd = PixelImage(width: 101, height: 57, fill: .white)
        let grid = TileGrid(recognizing: odd)
        let packed = grid.pack(odd)
        #expect(packed.width >= 1 && packed.height >= 1)
    }
}
