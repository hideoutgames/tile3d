import UIKit

/// The pattern that stands for transparent pixels.
enum Checkerboard {
    /// No square may look smaller than this many points, or it would flicker while zooming.
    nonisolated static let smallestSide: CGFloat = 6

    nonisolated static func shades(isDark: Bool) -> (light: CGFloat, dark: CGFloat) { isDark ? (0.34, 0.29) : (0.96, 0.89) }

    /// How many sheet pixels a square covers. The squares fit evenly into a tile, so all tiles look alike,
    /// and they double in size until they are large enough on screen.
    nonisolated static func side(forTile tileSize: Int, pointsPerPixel: CGFloat) -> Int {
        var side = (1...max(tileSize / 4, 1)).last { tileSize % ($0 * 2) == 0 } ?? 1
        while CGFloat(side) * pointsPerPixel < smallestSide, side < 1 << 20 { side *= 2 }
        return side
    }

    /// For small pictures that never move or zoom.
    static let image: UIImage = {
        let side: CGFloat = 8
        let dynamic = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let shades = shades(isDark: style == .dark)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side * 2, height: side * 2))
            let image = renderer.image { context in
                UIColor(white: shades.light, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: side * 2, height: side * 2))
                UIColor(white: shades.dark, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                context.fill(CGRect(x: side, y: side, width: side, height: side))
            }
            dynamic.register(image, with: UITraitCollection(userInterfaceStyle: style))
        }
        return dynamic.image(with: .current)
    }()
}
