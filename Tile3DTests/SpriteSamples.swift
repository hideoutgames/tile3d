import Foundation
import simd
@testable import Tile3D

/// Pictures to cut out, with everything that makes that hard.
enum SpriteSample: String, CaseIterable, CustomStringConvertible {
    case sword, dagger, letters, dot, diagonal, checkers, ring, full, empty

    private static let colors: [Character: Int] = [
        "K": 0x2A2A3A, "W": 0xE3F0F8, "L": 0x98B8D8, "G": 0xE8B040, "B": 0x80503A, "R": 0xC04040, "Y": 0xF8E070, "#": 0x4060A0
    ]

    var rows: [String] {
        switch self {
        case .sword: [
            "..............KK", ".............KWK", "............KWLK", "...........KWLK.", "..........KWLK..", ".........KWLK...", "........KWLK....", ".K.....KWLK.....",
            "KGK...KWLK......", ".KGK.KWLK.......", "..KGKWLK........", "...KGLK.........", "...KBGK.........", "..KBKKGK........", "KKBK..KGK.......", "KBK....K........"
        ]
        case .dagger: [
            ".......KK.......", "......KWLK......", "......KWLK......", "......KWLK......", "......KWLK......", "......KWLK......", "......KWLK......", "......KWLK......",
            "......KWLK......", "......KWLK......", "...KKKKWLKKKK...", "...KGGGGGGGGK...", "....KKKBBKKK....", "......KBBK......", "......KBBK......", "......KGGK......"
        ]
        case .letters: [
            "RRRR..GGGG..####", "R..R..G..G..#..#", "RRRR..G..G..####", "R..R..G..G..#..#", "RRRR..GGGG..####", "................", "................", "................",
            "................", "................", "................", "................", "................", "................", "................", "................"
        ]
        case .dot: ["....", ".R..", "....", "...."]
        case .diagonal: ["R...", ".G..", "..#.", "...Y"]
        case .checkers: ["R.R.", ".G.G", "#.#.", ".Y.Y"]
        case .ring: ["RRGG", "R..G", "#..Y", "##YY"]
        case .full: ["RRGG", "RRGG", "##YY", "##YY"]
        case .empty: ["....", "....", "....", "...."]
        }
    }

    var image: PixelImage { Self.image(rows) }

    /// Every letter is a color, and everything else is clear.
    static func image(_ rows: [String]) -> PixelImage {
        var image = PixelImage(width: rows[0].count, height: rows.count)
        for (y, row) in rows.enumerated() {
            for (x, letter) in row.enumerated() {
                guard let color = colors[letter] else { continue }
                image[x, y] = RGBA(r: UInt8(color >> 16), g: UInt8(color >> 8 & 255), b: UInt8(color & 255), a: 255)
            }
        }
        return image
    }

    /// A sheet with a single tile.
    var sheet: Sheet { Sheet(name: rawValue, image: image, tileSize: rows.count) }
    var pixelCount: Int { image.pixels.count { $0.a > 0 } }
    var description: String { rawValue }

    /// One pixel is one unit long.
    func body(depth: Int = 2) -> Mesh {
        var mesh = sheet.body(of: TileBrush(), depth: Float(depth) / Float(rows.count))
        mesh.transform(by: simd_float4x4(scale: SIMD3(repeating: Float(rows.count))))
        return mesh
    }
}

/// Tiles of the tile set that have an outline.
enum SpriteTile: String, CaseIterable, CustomStringConvertible {
    case grass, tulip, daisy, mushroom, bush, vines, ladder, fence, sign, fish, shells, fern, roundBush, door, banner, fire, sunflower, wheat, leaves

    /// Counted in tiles.
    var area: PixelRect {
        func tile(_ x: Int, _ y: Int, height: Int = 1) -> PixelRect { PixelRect(x: x, y: y, width: 1, height: height) }
        return switch self {
        case .grass: tile(0, 12)
        case .tulip: tile(1, 12)
        case .daisy: tile(2, 12)
        case .mushroom: tile(3, 12)
        case .bush: tile(4, 12)
        case .vines: tile(5, 12)
        case .ladder: tile(6, 12)
        case .fence: tile(7, 12)
        case .sign: tile(7, 13)
        case .fish: tile(7, 17)
        case .shells: tile(1, 18)
        case .fern: tile(2, 18)
        case .roundBush: tile(1, 19)
        case .door: tile(0, 20, height: 2)
        case .banner: tile(1, 20, height: 2)
        case .fire: tile(7, 21)
        case .sunflower: tile(4, 22)
        case .wheat: tile(5, 22)
        case .leaves: tile(0, 16)
        }
    }

    var description: String { rawValue }
    var image: PixelImage { Sheet.tileSet.composite.cropped(to: Sheet.tileSet.area(ofTiles: area)) }
}

extension Mesh {
    /// Corners in the middle of somebody else's side. An engine may show a gap there.
    var strayCorners: Int {
        uniqueEdges.reduce(0) { count, edge in
            let start = position(edge.a), way = position(edge.b) - start
            return count + vertices.count { vertex in
                let share = dot(vertex.position - start, way) / dot(way, way)
                return share > 1e-3 && share < 1 - 1e-3 && simd_distance(vertex.position, start + way * share) < 1e-3
            }
        }
    }
}
