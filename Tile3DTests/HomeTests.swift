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

    @Test(arguments: layouts) func namesFit(_ layout: HomeLayout) {
        // The longest name of the library in another language gets a little smaller.
        #expect(layout.size.width - layout.margin * 2 > layout.titleSize * 6 * 0.7)
        #expect(layout.headerHeight >= layout.titleSize * 1.2)
    }

    /// The field and the button that ends the search fit beside the tabs, or the system would hide both of them.
    @Test(arguments: windows) func searchingHasRoom(_ window: (size: CGSize, bar: Double, foot: Double)) {
        let layout = HomeLayout(size: window.size, bar: window.bar, foot: window.foot), beside = layout.isCompact ? layout.size.width - 70 : (layout.size.width - 200) / 2
        #expect(layout.searchWidth >= 110 && layout.searchWidth + 44 + 12 + 16 < beside)
    }

    /// The name and the button stand in the middle of the sky, and three ways to start fit below them.
    @Test(arguments: layouts) func emptyTabsHaveRoomForEverything(_ layout: HomeLayout) {
        var layout = layout
        // There is nothing to search yet.
        layout.bar = 74
        let top = layout.welcomeTop - layout.bar, below = layout.size.height - layout.starterRowHeight - layout.welcomeTop - layout.welcomeHeight
        #expect(top > 20 && abs(top - below) < 1)
        #expect(layout.starterSize >= 96 && layout.starterSize * 3 + layout.starterSpacing * 2 <= layout.size.width - layout.margin * 2 + 0.01)
        #expect(layout.starterRowHeight > layout.starterSize + 28 + layout.foot)
        // Below the button of the library there is still room for how far an import is, above the tabs of a narrow window.
        #expect(layout.welcomeTop + layout.welcomeHeight + 60 + 18 + 44 < layout.size.height - layout.foot)
    }

    /// Windows can have any shape. What matters stays in place, even when there is hardly any room.
    @Test(arguments: [CGSize(width: 700, height: 500), CGSize(width: 731, height: 795), CGSize(width: 900, height: 520), CGSize(width: 375, height: 560)])
    func oddWindowsWork(_ size: CGSize) {
        let layout = HomeLayout(size: size, bar: 74, foot: size.width < 600 ? 72 : 20)
        #expect(layout.welcomeTop >= layout.bar && layout.welcomeTop + layout.welcomeHeight <= size.height - layout.starterRowHeight + 30)
    }

    /// Nothing but the text and the button changes on the way from one tab to the other.
    @Test(arguments: windows) func tabsLookAlike(_ window: (size: CGSize, bar: Double, foot: Double)) {
        let projects = HomeLayout(.projects, size: window.size, bar: window.bar, foot: window.foot), library = HomeLayout(.library, size: window.size, bar: window.bar, foot: window.foot)
        #expect(projects.welcomeTop == library.welcomeTop && projects.headerHeight == library.headerHeight)
        for isEmpty in [true, false] { #expect(projects.horizon(isEmpty: isEmpty) == library.horizon(isEmpty: isEmpty)) }
    }

    /// More objects than projects fit next to each other, and never so many that their names get lost.
    @Test(arguments: windows) func objectsHaveSmallCards(_ window: (size: CGSize, bar: Double, foot: Double)) {
        func columns(_ tab: HomeTab) -> Int {
            let layout = HomeLayout(tab, size: window.size, bar: window.bar, foot: window.foot)
            return Int((layout.size.width - layout.margin * 2 + layout.spacing) / (layout.cardWidth + layout.spacing))
        }
        #expect(columns(.library) > columns(.projects) && (3...8).contains(columns(.library)))
    }
}
