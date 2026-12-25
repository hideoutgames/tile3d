import SwiftUI

enum PixelTool: String, CaseIterable, Identifiable, Codable {
    case move, pencil, dither, lighten, darken, eraser, fill, replace, gradient, glow, line, rectangle, ellipse, select, lasso, wand

    /// Tools that share one place in the palette.
    static let groups: [[PixelTool]] = [
        [.move], [.pencil, .dither], [.lighten, .darken], [.eraser], [.fill, .replace, .gradient], [.glow], [.line, .rectangle, .ellipse], [.select, .lasso, .wand]
    ]

    var id: Self { self }

    /// What a step that was made with it is called.
    var stepName: StepName { StepName(title, symbol) }

    var title: LocalizedStringResource {
        switch self {
        case .move: "Move"
        case .pencil: "Pencil"
        case .dither: "Dither"
        case .lighten: "Lighten"
        case .darken: "Darken"
        case .eraser: "Eraser"
        case .fill: "Fill"
        case .replace: "Replace Color"
        case .gradient: "Gradient"
        case .glow: "Glow"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .select: "Select"
        case .lasso: "Lasso"
        case .wand: "Select Color"
        }
    }

    var symbol: String {
        switch self {
        case .move: "hand.draw"
        case .pencil: "pencil"
        case .dither: "checkerboard.rectangle"
        case .lighten: "sun.max"
        case .darken: "moon"
        case .eraser: "eraser"
        case .fill: "drop"
        case .replace: "rectangle.2.swap"
        case .gradient: "circle.bottomrighthalf.pattern.checkered"
        case .glow: "lightbulb"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .select: "rectangle.dashed"
        case .lasso: "lasso"
        case .wand: "wand.and.rays"
        }
    }

    /// Draws along the path of the finger.
    var isFreehand: Bool { [.pencil, .dither, .lighten, .darken, .eraser, .glow].contains(self) }
    var selects: Bool { [.select, .lasso, .wand].contains(self) }
    var usesColor: Bool { ![.move, .eraser, .lighten, .darken, .glow].contains(self) && !selects }
    var worksOnModel: Bool { self == .move || isFreehand || self == .fill || self == .replace }

    var shape: PixelShape? {
        switch self {
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        default: nil
        }
    }
}
