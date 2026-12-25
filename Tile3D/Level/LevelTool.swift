import SwiftUI

/// How a wall is laid out while a finger moves.
enum WallStyle: String, CaseIterable, Codable {
    case free, line
    /// Walls all around a rectangle, with a floor inside.
    case room
}

/// Which cells rise together with the one that was touched.
enum RaiseScope: String, CaseIterable, Codable {
    case cell, area, connected, sameTile
}

enum LevelTool: Hashable, Codable {
    case select
    case tile(DrawStyle)
    /// Pictures that stand on the ground, such as trees.
    case stand(LevelStand)
    /// Everything connected that looks the same, or all tiles that look the same.
    case fill(isEverywhere: Bool)
    case wall(WallStyle)
    case raise(RaiseScope)
    case opening(isWindow: Bool)
    case slope(isStairs: Bool)
    /// Where a game stops people, or lets them through, whatever it looks like.
    case mark(isOpen: Bool)
    /// Draws with whole models, from the scene or the library.
    case objects
    case clear(FillScope)

    static let erase = LevelTool.clear(.tile)

    /// Tools that belong together share one place in the palette.
    static let groups: [[LevelTool]] = [
        [.select],
        DrawStyle.allCases.map { .tile($0) },
        [.fill(isEverywhere: false), .fill(isEverywhere: true)],
        [.stand(.cross), .stand(.front), .stand(.side)],
        WallStyle.allCases.map { .wall($0) },
        RaiseScope.allCases.map { .raise($0) },
        [.opening(isWindow: false), .opening(isWindow: true)],
        [.slope(isStairs: false), .slope(isStairs: true)],
        [.objects],
        [.mark(isOpen: false), .mark(isOpen: true)],
        [.clear(.tile), .clear(.area), .clear(.connected)]
    ]

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .tile(.free): "Tile"
        case .tile(.line): "Line"
        case .tile(.rectangle): "Rectangle"
        case .stand(.cross): "Standing Cross"
        case .stand(.front): "Standing Front"
        case .stand(.side): "Standing Side"
        case .fill(isEverywhere: false): "Fill"
        case .fill(isEverywhere: true): "Replace Tile"
        case .wall(.free): "Wall"
        case .wall(.line): "Wall Line"
        case .wall(.room): "Room"
        case .raise(.cell): "Raise"
        case .raise(.area): "Raise Area"
        case .raise(.connected): "Raise Connected"
        case .raise(.sameTile): "Raise Same Tile"
        case .opening(isWindow: false): "Door"
        case .opening(isWindow: true): "Window"
        case .slope(isStairs: false): "Ramp"
        case .slope(isStairs: true): "Stairs"
        case .mark(isOpen: false): "Block"
        case .mark(isOpen: true): "Walk Through"
        case .objects: "Object Brush"
        case .clear(.tile): "Erase"
        case .clear(.area): "Erase Area"
        case .clear: "Erase Connected"
        }
    }

    /// What a step that was made with it is called.
    var stepName: StepName { StepName(title, symbol) }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .tile(.free): "square.grid.2x2"
        case .tile(.line): "line.diagonal"
        case .tile(.rectangle): "rectangle.dashed"
        case .stand(.cross): "leaf"
        case .stand(.front): "rectangle.portrait"
        case .stand(.side): "rectangle.portrait.rotate"
        case .fill(isEverywhere: false): "paint.bucket.classic"
        case .fill(isEverywhere: true): "square.on.square"
        case .wall(.free): "square.stack.3d.up"
        case .wall(.line): "rectangle.split.3x1"
        case .wall(.room): "square.inset.filled"
        case .raise(.cell): "arrow.up.to.line"
        case .raise(.area): "arrow.up.square"
        case .raise(.connected): "point.3.connected.trianglepath.dotted"
        case .raise(.sameTile): "square.on.square.dashed"
        case .opening(isWindow: false): "door.left.hand.open"
        case .opening(isWindow: true): "window.vertical.closed"
        case .slope(isStairs: false): "triangle.lefthalf.filled"
        case .slope(isStairs: true): "stairs"
        case .mark(isOpen: false): "hand.raised"
        case .mark(isOpen: true): "figure.walk"
        case .objects: "tree"
        case .clear(.tile): "eraser"
        case .clear(.area): "eraser.line.dashed"
        case .clear: "trash"
        }
    }

    /// What the panel with the tiles chooses for.
    var target: LevelTarget? {
        switch self {
        case .select, .tile, .stand, .fill: .floor
        case .wall, .raise, .slope, .opening: .wall
        case .mark, .objects, .clear: nil
        }
    }

    /// Whether the height in the bar matters.
    var hasHeight: Bool {
        switch self {
        case .wall, .raise: true
        default: false
        }
    }

    /// Whether it goes on with the layer that a finger has found something on. All others stay on the layer in hand, so that nobody erases the
    /// ground when a flower on it was meant.
    var changesLayer: Bool {
        switch self {
        case .raise, .opening, .slope, .mark: true
        default: false
        }
    }

    var isClearing: Bool { if case .clear = self { true } else { false } }
    var isMark: Bool { if case .mark = self { true } else { false } }

    /// Whether it does something on empty cells as well, as soon as there is a level. A mark there is a wall that nobody sees.
    var worksOnNothing: Bool {
        switch self {
        case .fill, .mark(isOpen: false): true
        default: false
        }
    }

    /// Whether it puts something where nothing has been. All others need something to change.
    var adds: Bool {
        switch self {
        case .tile, .stand, .wall: true
        default: false
        }
    }
}

/// The parts of a level that have tiles of their own.
enum LevelTarget: String, Codable {
    case floor, wall
    /// The upper side of walls.
    case roof
}
