import Foundation

/// Ready made ways for a tile to move.
nonisolated enum TileMotion: String, CaseIterable, Codable, Identifiable, Sendable {
    case flow, ripple, flicker, sway, pulse, twinkle

    var id: Self { self }

    /// Pictures in a second.
    var rate: Double {
        switch self {
        case .flow, .pulse, .twinkle: 8
        case .ripple, .sway: 6
        case .flicker: 10
        }
    }

    /// All pictures of a tile, beginning with the tile itself.
    func pictures(of tile: PixelImage, way: TileWay = .right, palette: [RGBA]) -> [PixelImage] {
        let colors = TileColors(tile, palette: palette)
        return [tile] + changes(of: TileShape(tile), way: way).map { $0.apply(to: tile, colors: colors) }
    }

    /// What becomes of a tile in every picture but the first, which is always the tile itself.
    func changes(of tile: TileShape, way: TileWay = .right) -> [PictureChange] {
        switch self {
        case .flow: tile.flow(way)
        case .ripple: tile.ripple()
        case .flicker: tile.isWhole ? tile.glimmer() : tile.burn()
        case .sway: tile.isWhole ? tile.gust() : tile.bend()
        case .pulse: tile.breathe()
        case .twinkle: tile.sparkle()
        }
    }
}

/// Where a flow goes on its tile.
nonisolated enum TileWay: String, CaseIterable, Codable, Identifiable, Sendable {
    case left, up, down, right

    var id: Self { self }
    var x: Int { self == .left ? -1 : self == .right ? 1 : 0 }
    var y: Int { self == .up ? -1 : self == .down ? 1 : 0 }
}

/// How a picture differs from the tile that it was made from. Nothing but this can happen, so pixels stay whole and colors stay in the palette.
nonisolated struct PictureChange: Sendable {
    /// As light as the palette gets.
    static let glint = Int.max

    /// Where each pixel comes from, or -1 for nothing.
    var sources: [Int]
    /// How many steps of the palette each pixel gets lighter, or darker below zero.
    var steps: [Int]

    func apply(to tile: PixelImage, colors: TileColors) -> PixelImage {
        PixelImage(width: tile.width, height: tile.height, pixels: sources.indices.map { index in
            sources[index] < 0 ? .clear : colors.step(from: tile.pixels[sources[index]], by: steps[index])
        })
    }

    /// Moves pixels without changing their color.
    func apply(to picture: PixelImage) -> PixelImage {
        PixelImage(width: picture.width, height: picture.height, pixels: sources.map { $0 < 0 ? .clear : picture.pixels[$0] })
    }
}
