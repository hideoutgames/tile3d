import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Tiles that are small on the screen come from smaller copies of their sheet. They still have to be the same tiles.
@MainActor struct SmallTileTests {
    private static let count = 8

    /// Every tile of the sheet has a color of its own, and stands on the wall at the same place as on the sheet.
    private static func wall(tileSize size: Int) -> Project {
        var image = PixelImage(width: size * count, height: size * count)
        image.edit { out in for y in 0..<size * count { for x in 0..<size * count { out[y * size * count + x] = color(x / size, y / size) } } }
        let sheet = Sheet(name: "Colors", image: image, tileSize: size)
        var layer = ModelLayer(name: "Wall")
        for row in 0..<count {
            for column in 0..<count {
                let x = Float(column), y = Float(count - 1 - row)
                layer.mesh.setFace([SIMD3(x, y, 0), SIMD3(x + 1, y, 0), SIMD3(x + 1, y + 1, 0), SIMD3(x, y + 1, 0)], uv: Look.tile(column, row, size: size), sheet: sheet.id)
            }
        }
        return Project(layers: [layer], sheets: [sheet], palette: [])
    }

    private static func color(_ column: Int, _ row: Int) -> RGBA { RGBA(r: UInt8(20 + column * 30), g: UInt8(20 + row * 30), b: 128, a: 255) }

    /// The numbers are how many points a tile has from side to side. On the way from large to small, all copies get their turn.
    @Test(arguments: [7, 8, 12, 16, 18, 32]) func tilesKeepTheirColorsHoweverSmallTheyAre(tileSize: Int) throws {
        let project = Self.wall(tileSize: tileSize), size = CGSize(width: 400, height: 400)
        for (yaw, pitch) in [(Float(0), Float(0)), (0.9, 0.5), (1.3, 0.2)] {
            for points in [40, 22, 15, 11, 8, 5.5, 4] as [Float] {
                var camera = OrbitCamera(target: SIMD3(4, 4, 0), yaw: yaw, pitch: pitch, distance: 10, isOrthographic: true)
                camera.distance *= 1 / camera.unitsPerPoint(at: camera.target, in: size) / points
                for pixels in [Float(1), 0.6] {
                    var frame = Look.frame(project, camera)
                    frame.isLit = false
                    let image = try Look.canvas(frame, width: 400, height: 400, scale: 1, detail: ImageDetail(pixels: pixels))
                    var wrong: [String] = []
                    for row in 0..<Self.count {
                        for column in 0..<Self.count {
                            // Between pixels, half of the next one may be another tile, so this only looks where the middle of a tile is far from its edges.
                            let place = try #require(camera.project(SIMD3(Float(column) + 0.5, Float(Self.count - row) - 0.5, 0), in: size)), own = Self.color(column, row)
                            guard points * min(cos(yaw), cos(pitch)) * pixels > 3 else { continue }
                            let shown = image[Int(place.x), Int(place.y)]
                            if abs(Int(shown.r) - Int(own.r)) > 3 || abs(Int(shown.g) - Int(own.g)) > 3 { wrong.append("\(column) \(row): \(shown.r) \(shown.g) instead of \(own.r) \(own.g)") }
                        }
                    }
                    #expect(wrong.isEmpty, "\(points) points, yaw \(yaw), \(pixels) of the pixels, \(wrong.count) wrong: \(wrong.prefix(3))")
                }
            }
        }
    }
}
