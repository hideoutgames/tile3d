import Foundation

/// Sheets that come with the app and can be added to any project.
nonisolated enum BuiltInSheet: String, CaseIterable, Identifiable, Sendable {
    case tiles, colors, stone, sand, marble, rock

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .tiles: "Tiles"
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
        case .tiles:
            var sheet = Sheet.tileSet
            sheet.id = UUID()
            for layer in sheet.layers.indices { sheet.layers[layer].id = UUID() }
            return sheet
        case .colors:
            return .starter(palette: Palette.standard)
        default:
            guard let url = Bundle.main.url(forResource: "Blocks \(rawValue.capitalized)", withExtension: "png"),
                  let image = (try? Data(contentsOf: url)).flatMap(PixelImage.init(data:)) else { return nil }
            return Sheet(name: String(localized: title), image: image, tileSize: 18)
        }
    }
}

extension Editor {
    /// Gives a palette to build with. It takes the place of colors that nothing uses yet, or becomes a sheet of its own.
    func use(_ palette: BuiltInPalette) {
        let sheet = Sheet.starter(palette: palette.colors, name: palette.id == BuiltInPalette.standard.id ? String(localized: "Colors") : String(localized: palette.name))
        if let known = project.sheet(like: sheet) { return showSheet(known.id) }
        let used = project.usedSheets, plain = Set(BuiltInPalette.all.map { Sheet.starter(palette: $0.colors).composite.pixels })
        // Colors that somebody has chosen for painting stay.
        let isUntouched = BuiltInPalette.all.contains { $0.colors == project.palette } || project.palette == Palette.tileSet
        let old = activeSheet.flatMap { used.contains($0.id) || !plain.contains($0.composite.pixels) ? nil : project.sheetIndex($0.id) }
        change { project in
            if isUntouched { project.palette = palette.colors }
            if let old { project.sheets[old] = sheet } else { project.sheets.append(sheet) }
        }
        showSheet(sheet.id)
        modeling.brush = TileBrush()
    }

    /// Adds a sheet that comes with the app, or goes to it when the project has it already.
    func add(_ sheet: BuiltInSheet) {
        guard let sheet = sheet.open() else { return }
        if let known = project.sheet(like: sheet) { showSheet(known.id) } else { add(sheet) }
    }
}
