import CoreGraphics
import Testing
import UIKit
@testable import Tile3D

struct HomeTests {
    /// Windows from a narrow one to a 13 inch iPad, with the height of the bar.
    private static let windows = [
        HomeLayout(size: CGSize(width: 375, height: 800), bar: 126), HomeLayout(size: CGSize(width: 744, height: 1133), bar: 74),
        HomeLayout(size: CGSize(width: 1133, height: 744), bar: 74), HomeLayout(size: CGSize(width: 1210, height: 834), bar: 74),
        HomeLayout(size: CGSize(width: 834, height: 1210), bar: 74), HomeLayout(size: CGSize(width: 1376, height: 1032), bar: 74)
    ]

    private func frame(_ world: Sky.World) -> CGRect {
        CGRect(x: world.center.x - world.size / 2, y: world.center.y - world.size / 2, width: world.size, height: world.size)
    }

    @Test(arguments: windows) func theWorldStaysClearOfTheName(_ layout: HomeLayout) throws {
        let world = frame(try #require(layout.sky(isEmpty: false, scene: .cottage).worlds.first))
        let name = CGRect(x: layout.margin, y: layout.bar + layout.headerHeight - layout.titleSize, width: layout.titleSize * 3.2, height: layout.titleSize)
        #expect(!world.intersects(name))
        #expect(world.minY > 20 && world.maxX <= layout.size.width)
        #expect(world.maxY < layout.bar + layout.headerHeight + 26)
    }

    @Test(arguments: windows) func theFirstWorldLeavesRoomForEverythingElse(_ layout: HomeLayout) throws {
        let world = frame(try #require(layout.sky(isEmpty: true, scene: .cottage).worlds.first))
        #expect(world.width > 200)
        #expect(world.minY > 24 && world.minX >= 0 && world.maxX <= layout.size.width)
        #expect(world.maxY < layout.size.height - layout.starterRowHeight)
        // The name and the button are next to it, or between it and the row of starters.
        if layout.isWide {
            #expect(world.minX > layout.margin * 2 + layout.welcomeTitleSize * 3.2)
        } else {
            #expect(world.maxY + layout.welcomeTitleSize + 90 < layout.size.height - layout.starterRowHeight)
        }
    }

    /// Empty and the five starters are all seen at once, without scrolling.
    @Test(arguments: [CGSize(width: 1008, height: 767), CGSize(width: 960, height: 660), CGSize(width: 780, height: 1100), CGSize(width: 700, height: 900)])
    func everyTemplateIsInView(_ size: CGSize) {
        let layout = PickerLayout(size: size), rows = CGFloat(6 / layout.columns)
        #expect(layout.columns == (size.width > size.height ? 3 : 2))
        let width = (size.width - layout.margin * 2 - PickerLayout.gap * CGFloat(layout.columns - 1)) / CGFloat(layout.columns)
        #expect(rows * (width / layout.shape + 30) + PickerLayout.gap * (rows - 1) + PickerLayout.edge * 2 <= size.height + 1)
        #expect(width / layout.shape > 180)
    }

    /// Worlds have to appear where the layout puts them, whatever their depth and size in space.
    @MainActor @Test func worldsAppearAtTheirPlaces() throws {
        let size = CGSize(width: 1200, height: 400), scene = SkyScene()
        let sky = Sky(worlds: [.init(scene: .cottage, center: CGPoint(x: 300, y: 200), size: 260), .init(scene: .tower, center: CGPoint(x: 900, y: 190), size: 180)])
        let frame = scene.frame(of: sky, size: size, time: 0, turn: 0, colors: CanvasColors(.current))
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 1200, height: 400))
        for world in sky.worlds {
            let area = CGRect(x: world.center.x - 150, y: 0, width: 300, height: 400)
            var low = CGPoint(x: 1e6, y: 1e6), high = CGPoint(x: -1e6, y: -1e6)
            for y in 0..<400 { for x in Int(area.minX)..<Int(area.maxX) where picture[x, y].a > 128 {
                low = CGPoint(x: min(low.x, CGFloat(x)), y: min(low.y, CGFloat(y)))
                high = CGPoint(x: max(high.x, CGFloat(x)), y: max(high.y, CGFloat(y)))
            } }
            // It turns around its middle, so a tree may reach a little farther on one side than on the other.
            let middle = CGPoint(x: (low.x + high.x) / 2, y: (low.y + high.y) / 2)
            #expect(hypot(middle.x - world.center.x, middle.y - world.center.y) < world.size * 0.08, "\(middle) instead of \(world.center)")
            #expect(abs(max(high.x - low.x, high.y - low.y) - world.size) < 14)
        }
    }
}
