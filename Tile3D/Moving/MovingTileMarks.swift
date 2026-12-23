import UIKit

/// Shows on a sheet which of its tiles move, and lets them do so.
final class MovingTileLayer: CALayer {
    private struct Content: Equatable {
        var image: [AnyHashable]
        var tiles: [MovingTile]
        var isPlaying: Bool
    }

    private var content: Content?

    /// The layer is as large as the sheet, with one point for every pixel. Returns whether its tiles hide what is below them, because
    /// something might shine through their holes otherwise.
    func show(_ sheet: Sheet, picture: CGImage, isPlaying: Bool) -> Bool {
        let next = Content(image: sheet.contentKey, tiles: sheet.moving, isPlaying: isPlaying)
        guard next != content else { return false }
        content = next
        sublayers?.forEach { $0.removeFromSuperlayer() }
        for tile in isPlaying ? sheet.moving : [] {
            let layer = CALayer()
            layer.frame = tile.area.cgRect
            layer.contents = picture
            layer.magnificationFilter = .nearest
            func part(_ area: PixelRect) -> CGRect {
                CGRect(
                    x: CGFloat(area.x) / CGFloat(sheet.width), y: CGFloat(area.y) / CGFloat(sheet.height),
                    width: CGFloat(area.width) / CGFloat(sheet.width), height: CGFloat(area.height) / CGFloat(sheet.height))
            }
            layer.contentsRect = part(tile.area)
            layer.add(.turns(of: "contentsRect", (0..<tile.count).map { part(tile.area(of: tile.frame(atStep: $0))) }, rate: tile.rate), forKey: "turns")
            addSublayer(layer)
        }
        return true
    }

    /// Everything but the tiles that this layer shows.
    func mask(_ size: CGSize) -> CALayer? {
        guard let content, content.isPlaying, !content.tiles.isEmpty else { return nil }
        let mask = CAShapeLayer(), path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: size))
        for tile in content.tiles { path.addRect(tile.area.cgRect) }
        (mask.path, mask.fillRule) = (path, .evenOdd)
        return mask
    }
}

/// A small sign for playing in the corner of every tile that moves.
enum MovingTileMark {
    static func path(_ tiles: [CGRect], unit: CGFloat = 1) -> CGPath {
        let path = CGMutablePath()
        for tile in tiles {
            let side = min(6.5 * unit, min(tile.width, tile.height) * 0.3), right = tile.maxX - side * 0.55, bottom = tile.maxY - side * 0.5
            path.addLines(between: [CGPoint(x: right - side * 0.9, y: bottom - side), CGPoint(x: right, y: bottom - side / 2), CGPoint(x: right - side * 0.9, y: bottom)])
            path.closeSubpath()
        }
        return path
    }

    static func style(_ layer: CAShapeLayer) {
        layer.fillColor = UIColor.white.cgColor
        layer.lineJoin = .round
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.75
        layer.shadowOffset = .zero
    }
}

nonisolated extension Sheet {
    /// The rows that people choose tiles from. Those that the sheet got only for pictures of moving tiles stay out of the way.
    var rowsToChoose: Int {
        guard let ownHeight, ownHeight < height else { return rows }
        let own = ownHeight / tileSize, pictures = Set(moving.flatMap { $0.areas.dropFirst() }.flatMap(tiles(in:)))
        let last = (own..<max(rows, own)).last { row in
            (0..<columns).contains { column in
                let tile = PixelPoint(x: column, y: row)
                return !pictures.contains(tile) && !isEmpty(in: area(ofTile: tile))
            }
        }
        return last.map { $0 + 1 } ?? own
    }

    /// Several tiles in pixels.
    func area(ofTiles tiles: PixelRect) -> PixelRect {
        PixelRect(x: tiles.x * tileSize, y: tiles.y * tileSize, width: tiles.width * tileSize, height: tiles.height * tileSize)
    }

    /// What somebody means by some tiles. Any picture of a moving tile stands for the tile itself.
    func tiles(chosenBy tiles: PixelRect) -> PixelRect { self.tiles(touching: home(of: area(ofTiles: tiles))) }
}

extension ModelingController {
    /// The tiles that everything selected shows, in pixels. Nil when they do not lie next to each other.
    var textureTiles: PixelRect? {
        guard let sheet = editor.activeSheet, let texture = textureArea else { return nil }
        let low = PixelPoint(x: Int(texture.min.x + 0.01), y: Int(texture.min.y + 0.01)), high = PixelPoint(x: Int(texture.max.x - 0.01), y: Int(texture.max.y - 0.01))
        let tiles = sheet.tiles(touching: PixelRect(from: low, to: high)), shown = texturedTiles
        return shown.count <= 64 && shown.count == tiles.width * tiles.height ? sheet.area(ofTiles: tiles) : nil
    }

    /// The part of the active sheet that is chosen, in pixels: what the selected tiles show, or what the next ones will.
    var chosenArea: PixelRect? { textureTiles ?? editor.activeSheet?.area(ofTiles: brush.area) }
}
