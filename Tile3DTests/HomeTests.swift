import CoreGraphics
import Testing
import UIKit
@testable import Tile3D

struct HomeTests {
    /// Windows from a narrow one to a 13 inch iPad, with the height of the bar. The narrow one has its tabs at the lower edge.
    private static let windows = [
        (size: CGSize(width: 375, height: 800), bar: 126.0, foot: 72.0), (size: CGSize(width: 744, height: 1133), bar: 74, foot: 20),
        (size: CGSize(width: 1133, height: 744), bar: 74, foot: 20), (size: CGSize(width: 1210, height: 834), bar: 74, foot: 20),
        (size: CGSize(width: 834, height: 1210), bar: 74, foot: 20), (size: CGSize(width: 1376, height: 1032), bar: 74, foot: 20)
    ]
    private static var layouts: [HomeLayout] {
        windows.flatMap { window in HomeTab.allCases.map { HomeLayout($0, size: window.size, bar: window.bar, foot: window.foot) } }
    }

    private func frame(_ world: Sky.World) -> CGRect {
        CGRect(x: world.center.x - world.size / 2, y: world.center.y - world.size / 2, width: world.size, height: world.size)
    }

    @Test(arguments: layouts) func theWorldStaysClearOfTheNameAndTheTabs(_ layout: HomeLayout) throws {
        let world = frame(try #require(layout.sky(isEmpty: false, scene: .cottage).worlds.first))
        #expect(world.minY > layout.bar && world.maxX <= layout.size.width && world.width > 90)
        #expect(world.maxY < layout.bar + layout.headerHeight + 26)
        // The name of the app fits in front of it, and so does the longest name of the library in another language, a little smaller.
        #expect(layout.margin + layout.titleWidth < world.minX)
        #expect(layout.titleWidth > layout.titleSize * 3.2 && layout.titleWidth > layout.titleSize * 6 * 0.7)
    }

    @Test(arguments: layouts) func theFirstWorldLeavesRoomForEverythingElse(_ layout: HomeLayout) throws {
        var layout = layout
        // There is nothing to search yet.
        layout.bar = 74
        let world = frame(try #require(layout.sky(isEmpty: true, scene: .cottage).worlds.first))
        #expect(world.width > 200)
        #expect(world.minY > 60 && world.minX >= 0 && world.maxX <= layout.size.width)
        #expect(world.maxY < layout.size.height - layout.starterRowHeight)
        // The name and the button are next to it, or between it and the row of starters.
        let button = layout.welcomeTop + layout.welcomeHeight
        #expect(button < layout.size.height - layout.starterRowHeight)
        if layout.isWide {
            #expect(world.minX > layout.margin * 2 + layout.welcomeTitleSize * 3.2 && layout.welcomeTop > layout.bar)
        } else {
            #expect(world.maxY <= layout.welcomeTop)
        }
        // Below the button of the library there is still room for how far an import is, above the tabs of a narrow window.
        #expect(button + 60 + 18 + 44 < layout.size.height - layout.foot)
        #expect(layout.starterRowHeight > layout.starterSize + 28 + layout.foot)
    }

    /// Windows can have any shape. What matters stays in place, even when there is hardly any room for the world.
    @Test(arguments: [CGSize(width: 700, height: 500), CGSize(width: 731, height: 795), CGSize(width: 900, height: 520), CGSize(width: 375, height: 560)])
    func oddWindowsWork(_ size: CGSize) throws {
        let layout = HomeLayout(size: size, bar: 74, foot: size.width < 600 ? 72 : 20)
        #expect(layout.welcomeTop >= layout.bar && layout.welcomeTop + layout.welcomeHeight <= size.height - layout.starterRowHeight)
        #expect(try #require(layout.sky(isEmpty: true, scene: .cottage).worlds.first).size >= 1)
        #expect(layout.titleWidth > layout.titleSize * 3.1 && layout.world.minY > layout.bar)
    }

    /// Nothing but the text and the button changes on the way from one empty tab to the other.
    @Test(arguments: windows) func emptyTabsLookAlike(_ window: (size: CGSize, bar: Double, foot: Double)) {
        let projects = HomeLayout(.projects, size: window.size, bar: window.bar, foot: window.foot), library = HomeLayout(.library, size: window.size, bar: window.bar, foot: window.foot)
        #expect(projects.sky(isEmpty: true, scene: .cottage) == library.sky(isEmpty: true, scene: .cottage) && projects.welcomeTop == library.welcomeTop)
        #expect(projects.sky(isEmpty: false, scene: .tower) == library.sky(isEmpty: false, scene: .tower))
    }

    /// More objects than projects fit next to each other, and never so many that their names get lost.
    @Test(arguments: windows) func objectsHaveSmallCards(_ window: (size: CGSize, bar: Double, foot: Double)) {
        func columns(_ tab: HomeTab) -> Int {
            let layout = HomeLayout(tab, size: window.size, bar: window.bar, foot: window.foot)
            return Int((layout.size.width - layout.margin * 2 + layout.spacing) / (layout.cardWidth + layout.spacing))
        }
        #expect(columns(.library) > columns(.projects) && (3...8).contains(columns(.library)))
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
        let sky = Sky(worlds: [.init(scene: .island, center: CGPoint(x: 300, y: 200), size: 260), .init(scene: .tower, center: CGPoint(x: 900, y: 190), size: 180)])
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
