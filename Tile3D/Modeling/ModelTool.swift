import SwiftUI

/// How tiles are laid out while a finger moves.
enum DrawStyle: String, CaseIterable, Codable {
    case free, line, rectangle
}

/// How far painting and erasing reach from the tile that was touched.
enum FillScope: String, CaseIterable, Codable {
    case tile, area, connected, sameTile
}

enum CutScope: String, CaseIterable, Codable {
    /// All around the model.
    case loop
    case tile
    /// Only a corner more, for the tiles at that place.
    case point
}

enum ShadeStyle: String, CaseIterable, Codable {
    case shadow, light, color, glow
}

enum ModelTool: Hashable, Codable {
    case select
    case draw(DrawStyle)
    case block
    case solid(SolidKind)
    case cut(CutScope)
    case fill(FillScope)
    case shade(ShadeStyle)
    case clear(FillScope)
    /// Draws with whole objects.
    case stamp

    static let tile = ModelTool.draw(.free)
    static let paint = ModelTool.fill(.tile)
    static let erase = ModelTool.clear(.tile)

    /// Everything that is placed as a whole, in the order of the gallery.
    static let shapes: [ModelTool] = [
        .solid(.sprite),
        .solid(.plane), .solid(.wall), .solid(.cross), .solid(.box), .block,
        .solid(.ramp), .solid(.corner), .solid(.stairs), .solid(.roof), .solid(.pyramid),
        .solid(.cylinder), .solid(.tube), .solid(.cone), .solid(.dome), .solid(.sphere),
        .solid(.capsule), .solid(.gem), .solid(.torus), .solid(.arch), .solid(.frame)
    ]

    var isShape: Bool { self == .block || solid != nil }

    /// Tools that put something on the plane that is drawn on.
    var places: Bool {
        if case .draw = self { return true }
        return isShape
    }

    /// Tools that belong together share one place in the palette. Shapes have a gallery of their own.
    static func groups(shape: ModelTool) -> [[ModelTool]] {
        [
            [.select],
            [shape],
            DrawStyle.allCases.map { .draw($0) },
            [.stamp],
            CutScope.allCases.map { .cut($0) },
            FillScope.allCases.map { .fill($0) },
            ShadeStyle.allCases.map { .shade($0) },
            [.clear(.tile), .clear(.area), .clear(.connected)]
        ]
    }

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .draw(.free): "Tile"
        case .draw(.line): "Line"
        case .draw(.rectangle): "Rectangle"
        case .block: "Blocks"
        case .solid(let kind): kind.title
        case .cut(.loop): "Cut Around"
        case .cut(.tile): "Cut Tile"
        case .cut(.point): "Add Point"
        case .fill(.tile): "Paint"
        case .fill(.area): "Paint Area"
        case .fill(.connected): "Paint Connected"
        case .fill(.sameTile): "Replace Tile"
        case .shade(.shadow): "Shadow"
        case .shade(.light): "Light"
        case .shade(.color): "Tint"
        case .shade(.glow): "Glow"
        case .clear(.tile): "Erase"
        case .clear(.area): "Erase Area"
        case .clear: "Erase Connected"
        case .stamp: "Object Brush"
        }
    }

    /// What a step that was made with it is called.
    var stepName: StepName { StepName(title, symbol) }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .draw(.free): "square.grid.2x2"
        case .draw(.line): "line.diagonal"
        case .draw(.rectangle): "rectangle.dashed"
        case .block: "square.stack.3d.up"
        case .solid(let kind): kind.symbol
        case .cut(.loop): "scissors"
        case .cut(.tile): "square.split.2x1"
        case .cut(.point): "dot.squareshape"
        case .fill(.tile): "paintbrush"
        case .fill(.area): "paint.bucket.classic"
        case .fill(.connected): "point.3.connected.trianglepath.dotted"
        case .fill(.sameTile): "square.on.square"
        case .shade(.shadow): "circle.lefthalf.filled"
        case .shade(.light): "sun.max"
        case .shade(.color): "paintpalette"
        case .shade(.glow): "lightbulb"
        case .clear(.tile): "eraser"
        case .clear(.area): "eraser.line.dashed"
        case .clear: "trash"
        case .stamp: "tree"
        }
    }

    /// Tools that put the chosen tile somewhere.
    var usesBrush: Bool {
        switch self {
        case .draw, .block, .solid, .fill: true
        case .select, .cut, .shade, .clear, .stamp: false
        }
    }

    /// Tools that change single tiles of the surface that they touch. Light only changes the sheet.
    var changesTiles: Bool {
        switch self {
        case .cut, .fill, .clear: true
        case .shade(let style): style != .glow
        case .select, .draw, .block, .solid, .stamp: false
        }
    }

    /// Tools that change what a surface looks like, or get their shape from what a tile shows.
    var needsPicture: Bool {
        switch self {
        case .fill, .shade, .solid(.sprite): true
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
        case .sprite: "Sprite"
        case .plane: "Plane"
        case .wall: "Wall"
        case .cross: "Cross"
        case .box: "Box"
        case .ramp: "Ramp"
        case .corner: "Corner"
        case .stairs: "Stairs"
        case .roof: "Roof"
        case .pyramid: "Pyramid"
        case .cylinder: "Cylinder"
        case .tube: "Tube"
        case .cone: "Cone"
        case .dome: "Dome"
        case .sphere: "Sphere"
        case .capsule: "Capsule"
        case .gem: "Gem"
        case .torus: "Ring"
        case .arch: "Arch"
        case .frame: "Doorway"
        }
    }

    var symbol: String {
        switch self {
        case .sprite: "puzzlepiece"
        case .plane: "square"
        case .wall: "rectangle.portrait"
        case .cross: "leaf"
        case .box: "cube"
        case .ramp: "righttriangle"
        case .corner: "triangle"
        case .stairs: "stairs"
        case .roof: "house"
        case .pyramid: "pyramid"
        case .cylinder: "cylinder"
        case .tube: "circle.circle"
        case .cone: "cone"
        case .dome: "circle.tophalf.filled"
        case .sphere: "circle"
        case .capsule: "capsule.portrait"
        case .gem: "suit.diamond"
        case .torus: "torus"
        case .arch: "rainbow"
        case .frame: "door.left.hand.closed"
        }
    }

    /// What the detail of a shape is called.
    var detailTitle: LocalizedStringResource { self == .stairs ? "Steps" : "Sides" }
}

enum ElementKind: String, CaseIterable, Identifiable, Codable {
    case point, edge, face, object

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .point: "Points"
        case .edge: "Edges"
        case .face: "Faces"
        case .object: "Layers"
        }
    }

    var symbol: String {
        switch self {
        case .point: "smallcircle.filled.circle"
        case .edge: "line.diagonal"
        case .face: "square"
        case .object: "square.3.layers.3d"
        }
    }
}

nonisolated struct ModelSelection: Equatable {
    var faces: Set<Int> = []
    var edges: Set<Edge> = []
    var points: Set<Int> = []
    /// What is selected as a whole: objects, and layers inside of others. Both can come from anywhere in the scene.
    var objects: Set<UUID> = []
    var layers: Set<UUID> = []

    var isEmpty: Bool { faces.isEmpty && edges.isEmpty && points.isEmpty && !isWhole }
    var isWhole: Bool { !objects.isEmpty || !layers.isEmpty }

    /// The points of everything that is selected.
    func vertices(in mesh: Mesh) -> Set<Int> {
        var result = points.union(mesh.vertices(of: faces))
        for edge in edges { result.formUnion([edge.a, edge.b]) }
        return result.filter { $0 < mesh.vertices.count }
    }
}
