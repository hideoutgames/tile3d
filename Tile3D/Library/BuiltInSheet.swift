import Foundation

/// Sheets that come with the app and can be added to any project.
nonisolated enum BuiltInSheet: String, CaseIterable, Identifiable, Sendable {
    case colors, stone, sand, marble, rock

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .colors: "Colors"
        case .stone: "Stone"
        case .sand: "Sand"
        case .marble: "Marble"
        case .rock: "Rock"
        }
    }

    /// The last four have the same layout, so swapping them shows the same tiles in another material.
    func open() -> Sheet? {
        switch self {
        case .colors:
            return .starter(palette: Palette.standard)
        default:
            guard let url = Bundle.main.url(forResource: "Blocks \(rawValue.capitalized)", withExtension: "png"),
                  let image = (try? Data(contentsOf: url)).flatMap(PixelImage.init(data:)) else { return nil }
            return Sheet(name: String(localized: title), image: image, tileSize: 18)
        }
    }
}

nonisolated extension Project {
    /// An empty model with a sheet of tiles and its colors. One tile is one unit long.
    static func starter(_ sheet: Sheet) -> Project {
        let colors = sheet.composite.dominantColors(limit: 64)
        var project = Project(layers: [ModelLayer(name: String(localized: "Layer 1"))], sheets: [sheet], palette: colors.isEmpty ? Palette.standard : colors)
        project.pixelsPerUnit = sheet.tileSize
        return project
    }
}

extension Editor {
    /// Adds a sheet that comes with the app, or goes to it when the project has it already.
    func add(_ sheet: BuiltInSheet) {
        guard let sheet = sheet.open() else { return }
        if let known = project.sheet(like: sheet) { showSheet(known.id) } else { add(sheet) }
    }
}
