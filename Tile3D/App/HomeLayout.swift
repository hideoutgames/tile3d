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
    var headerHeight: CGFloat { isCompact ? 84 : size.height > size.width ? 196 : 158 }
    /// How long the name can get before it reaches the world.
    var titleWidth: CGFloat { world.minX - margin - 12 }

    /// The place of the world beside the name: below the tabs, and a little above the first cards.
    var world: CGRect {
        let bottom = bar + headerHeight + (isCompact ? 14 : 22), side = min(headerHeight + (isCompact ? 12 : 18), size.width * 0.3)
        return CGRect(x: size.width * (isCompact ? 0.76 : isWide ? 0.5 : 0.7) - side / 2, y: bottom - side, width: side, height: side)
    }

    // MARK: Empty tabs

    /// The name stands next to the world in wide windows and below it in others.
    var isWide: Bool { size.width >= 860 && size.width > size.height }
    var welcomeTitleSize: CGFloat { isCompact ? 48 : isWide ? min(size.width * 0.078, 104) : 80 }
    var welcomeSpacing: CGFloat { isCompact ? 18 : 26 }
    /// Large enough for all starters to fill the width, when the height allows it.
    var starterSize: CGFloat { isCompact ? 108 : min((size.width - margin * 2) / 6.65, max(size.height * 0.21, 108)) }
    /// The row of starters with its names, down to the lower edge of the window.
    var starterRowHeight: CGFloat { starterSize + 30 + max(foot + 16, isCompact ? 36 : 46) }

    /// What the name and the button take together.
    var welcomeHeight: CGFloat { welcomeTitleSize * 1.2 + welcomeSpacing + 58 }

    /// Where the name begins. The name and the world stay in their places when people go from one empty tab to the other, although
    /// only one of them has starters.
    var welcomeTop: CGFloat {
        let bottom = size.height - starterRowHeight
        return max(isWide ? (bar + bottom - welcomeHeight) / 2 : bottom - welcomeHeight - (isCompact ? 22 : 40), bar)
    }

    /// The room for the first world.
    var welcomeWorld: CGRect {
        if isWide {
            let left = margin * 2 + welcomeTitleSize * 3.4, top = bar - 4
            return CGRect(x: left, y: top, width: size.width - margin - left, height: size.height - starterRowHeight - top - 14)
        }
        let top = bar + 6
        return CGRect(x: margin, y: top, width: size.width - margin * 2, height: max(welcomeTop - (isCompact ? 4 : 20) - top, 0))
    }

    /// How long the name can get next to the world, or below it.
    var welcomeTitleWidth: CGFloat { isWide ? welcomeWorld.minX - margin * 2 : size.width - margin * 2 }
    /// Breaks the text below the name into two lines of about the same length where one would be too long.
    var welcomeTextWidth: CGFloat { isWide ? 300 : isCompact ? 260 : 460 }

    // MARK: Sky

    func skyHeight(isEmpty: Bool) -> CGFloat { isEmpty ? size.height : bar + headerHeight + 190 }

    func sky(isEmpty: Bool, scene: StarterScene) -> Sky {
        let width = size.width
        func cloud(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ speed: CGFloat, _ depth: Float) -> Sky.Cloud {
            Sky.Cloud(start: CGPoint(x: width * x, y: y), size: isCompact ? size * 0.7 : size, speed: speed, depth: depth)
        }
        func place(in room: CGRect) -> Sky.World {
            Sky.World(scene: scene, center: CGPoint(x: room.midX, y: room.midY), size: max(min(room.width, room.height), 1))
        }
        if isEmpty {
            let height = size.height
            return Sky(worlds: [place(in: welcomeWorld)], clouds: [
                cloud(0.02, height * 0.16, 210, 7, 2.2), cloud(0.3, height * 0.1, 140, 4, 3), cloud(0.86, height * 0.2, 180, 5, 2.4),
                cloud(0.12, height * 0.62, 190, 6, 2.2), cloud(0.94, height * 0.56, 230, 8, 1.7), cloud(0.5, height * 0.78, 250, 8, 1.8)
            ])
        }
        let bottom = bar + headerHeight
        return Sky(worlds: [place(in: world)], clouds: [
            cloud(0.02, bar - 10, 190, 6, 2.4), cloud(0.34, bar - 24, 120, 3.4, 3.2), cloud(0.66, bottom - 60, 230, 7, 2),
            cloud(0.86, bar + 10, 140, 4, 3), cloud(0.16, bottom + 50, 170, 5, 2.6)
        ])
    }
}
