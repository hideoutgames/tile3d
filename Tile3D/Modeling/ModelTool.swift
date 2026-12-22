import SwiftUI

/// How tiles are laid out while a finger moves.
enum DrawStyle: String, CaseIterable {
    case free, line, rectangle
}

/// How far painting and erasing reach from the tile that was touched.
enum FillScope: String, CaseIterable {
    case tile, area, connected, sameTile
}

enum CutScope: String, CaseIterable {
    /// All around the model.
    case loop
    case tile
}

enum ShadeStyle: String, CaseIterable {
    case shadow, light, color
}

enum ModelTool: Hashable {
    case select
    case tile(DrawStyle)
    case block
    case solid(SolidKind)
    case cut(CutScope)
    case paint(FillScope)
    case shade(ShadeStyle)
    case erase(FillScope)

    /// Tools that belong together share one place in the palette.
    static let groups: [[ModelTool]] = [
        [.select],
        DrawStyle.allCases.map { .tile($0) },
        [.block] + SolidKind.allCases.map { .solid($0) },
        CutScope.allCases.map { .cut($0) },
        FillScope.allCases.map { .paint($0) },
        ShadeStyle.allCases.map { .shade($0) },
        [.erase(.tile), .erase(.area), .erase(.connected)]
    ]

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .tile(.free): "Tile"
        case .tile(.line): "Line"
        case .tile(.rectangle): "Rectangle"
        case .block: "Block"
        case .solid(let kind): kind.title
        case .cut(.loop): "Cut Around"
        case .cut(.tile): "Cut Tile"
        case .paint(.tile): "Paint"
        case .paint(.area): "Paint Area"
        case .paint(.connected): "Paint Connected"
        case .paint(.sameTile): "Replace Tile"
        case .shade(.shadow): "Shadow"
        case .shade(.light): "Light"
        case .shade(.color): "Tint"
        case .erase(.tile): "Erase"
        case .erase(.area): "Erase Area"
        case .erase: "Erase Connected"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .tile(.free): "square.grid.2x2"
        case .tile(.line): "line.diagonal"
        case .tile(.rectangle): "rectangle.dashed"
        case .block: "cube"
        case .solid(let kind): kind.symbol
        case .cut(.loop): "scissors"
        case .cut(.tile): "square.split.2x1"
        case .paint(.tile): "paintbrush"
        case .paint(.area): "paint.bucket.classic"
        case .paint(.connected): "point.3.connected.trianglepath.dotted"
        case .paint(.sameTile): "square.on.square"
        case .shade(.shadow): "circle.lefthalf.filled"
        case .shade(.light): "sun.max"
        case .shade(.color): "paintpalette"
        case .erase(.tile): "eraser"
        case .erase(.area): "eraser.line.dashed"
        case .erase: "trash"
        }
    }

    /// Tools that put the chosen tile somewhere.
    var usesBrush: Bool {
        switch self {
        case .tile, .block, .solid, .paint: true
        case .select, .cut, .shade, .erase: false
        }
    }

    /// Tools that build on the drawing plane.
    var usesPlane: Bool {
        switch self {
        case .tile, .block, .solid: true
        default: false
        }
    }

    var solid: SolidKind? {
        if case .solid(let kind) = self { return kind }
        return nil
    }
}

extension SolidKind {
    var title: LocalizedStringResource {
        switch self {
        case .box: "Box"
        case .ramp: "Ramp"
        case .stairs: "Stairs"
        case .roof: "Roof"
        case .pyramid: "Pyramid"
        case .cylinder: "Cylinder"
        case .cone: "Cone"
        case .sphere: "Sphere"
        case .arch: "Arch"
        }
    }

    var symbol: String {
        switch self {
        case .box: "shippingbox"
        case .ramp: "righttriangle"
        case .stairs: "stairs"
        case .roof: "house"
        case .pyramid: "pyramid"
        case .cylinder: "cylinder"
        case .cone: "cone"
        case .sphere: "globe"
        case .arch: "rainbow"
        }
    }

    /// What the detail of a shape is called.
    var detailTitle: LocalizedStringResource {
        switch self {
        case .stairs: "Steps"
        default: "Sides"
        }
    }
}

enum ElementKind: String, CaseIterable, Identifiable {
    case face, edge, point

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .face: "Tiles"
        case .edge: "Edges"
        case .point: "Points"
        }
    }
}

struct ModelSelection: Equatable {
    var faces: Set<Int> = []
    var edges: Set<Edge> = []
    var points: Set<Int> = []

    var isEmpty: Bool { faces.isEmpty && edges.isEmpty && points.isEmpty }
}
