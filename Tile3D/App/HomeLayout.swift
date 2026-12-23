import SwiftUI

/// The tabs of the main menu.
nonisolated enum HomeTab: String, CaseIterable {
    case projects, library
}

/// Sizes of one tab of the main menu for a window.
nonisolated struct HomeLayout: Equatable {
    var tab = HomeTab.projects
    /// The whole window.
    var size = CGSize(width: 1200, height: 800)
    /// Where the bar with the tabs ends, or the search field below it.
    var bar: CGFloat = 74
    /// What the system needs at the lower edge. Narrow windows have their tabs there.
    var foot: CGFloat = 20

    init(_ tab: HomeTab = .projects) { self.tab = tab }

    init(_ tab: HomeTab = .projects, size: CGSize, bar: CGFloat, foot: CGFloat = 20) { (self.tab, self.size, self.bar, self.foot) = (tab, size, bar, foot) }

    init(_ tab: HomeTab, _ geometry: GeometryProxy) {
        let edges = geometry.safeAreaInsets
        self.init(
            tab, size: CGSize(width: geometry.size.width + edges.leading + edges.trailing, height: geometry.size.height + edges.top + edges.bottom),
            bar: edges.top, foot: edges.bottom)
    }

    var isCompact: Bool { size.width < 600 }
    var margin: CGFloat { isCompact ? 18 : 36 }

    // MARK: Cards

    /// People have more objects than projects, so theirs are smaller. A square fits most of them.
    var cardWidth: CGFloat { tab == .library ? (isCompact ? 100 : 134) : (isCompact ? 150 : 236) }
    /// The width of a picture for a height of one.
    var cardShape: CGFloat { tab == .library ? 1 : 1.3 }
    var cardRadius: CGFloat { tab == .library ? 22 : 26 }
    var spacing: CGFloat { tab == .library ? (isCompact ? 14 : 22) : (isCompact ? 16 : 26) }

    var titleSize: CGFloat { isCompact ? 44 : 68 }
    /// The space for the name, below the bar.
    var headerHeight: CGFloat { isCompact ? 84 : size.height > size.width ? 150 : 122 }

    // MARK: Empty tabs

    var welcomeTitleSize: CGFloat { isCompact ? 60 : 104 }
    var welcomeSpacing: CGFloat { isCompact ? 18 : 24 }
    /// Three ways to start stand next to each other.
    var starterSpacing: CGFloat { isCompact ? 14 : 26 }
    var starterSize: CGFloat { min((size.width - margin * 2 - starterSpacing * 2) / 3, max(min(size.height * 0.22, 190), 96)) }
    /// The row of starters with their names, down to the lower edge of the window.
    var starterRowHeight: CGFloat { starterSize + 30 + max(foot + 16, isCompact ? 36 : 56) }

    /// What the name and the button take together.
    var welcomeHeight: CGFloat { welcomeTitleSize * 1.2 + welcomeSpacing + 58 }
    /// Where the name begins, in the middle of the sky above the starters. It stays in its place when people go from one empty tab to the
    /// other, although only one of them has starters.
    var welcomeTop: CGFloat { max((bar + size.height - starterRowHeight - welcomeHeight) / 2, bar) }

    // MARK: Sky

    /// Where the light of the horizon begins.
    func horizon(isEmpty: Bool) -> CGFloat { isEmpty ? size.height * 0.45 : bar + headerHeight * 0.75 }

    func clouds(isEmpty: Bool) -> [SkyCloud] {
        func cloud(_ picture: SkyCloud.Picture, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ speed: CGFloat, _ pull: CGFloat) -> SkyCloud {
            SkyCloud(picture: picture, start: CGPoint(x: size.width * x, y: y), width: isCompact ? width * 0.7 : width, speed: speed, pull: pull)
        }
        let height = size.height, bottom = bar + headerHeight
        return isEmpty ? [
            cloud(.small, 0.36, height * 0.1, 140, 4, 0), cloud(.wide, 0.08, height * 0.2, 230, 7, 0), cloud(.round, 0.84, height * 0.17, 200, 5, 0),
            cloud(.round, 0.16, height * 0.6, 190, 6, 0), cloud(.wide, 0.9, height * 0.54, 250, 8, 0)
        ] : [
            cloud(.small, 0.36, bar - 22, 120, 3.4, 0.2), cloud(.round, 0.88, bar + 8, 150, 4, 0.25), cloud(.round, 0.03, bar - 8, 190, 6, 0.3),
            cloud(.wide, 0.62, bottom - 52, 250, 7, 0.4), cloud(.small, 0.2, bottom + 52, 170, 5, 0.3)
        ]
    }
}
