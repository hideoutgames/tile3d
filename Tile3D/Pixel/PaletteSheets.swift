import Foundation
import simd

/// Palettes as tiles, one for each color: on a sheet of their own, in the place of another one, or on a layer of a sheet.
nonisolated extension BuiltInPalette {
    /// The colors that a project is painted with, when somebody has brought or mixed them. Nil for one that comes with the app.
    static func current(in project: Project) -> BuiltInPalette? {
        project.palette.isEmpty || all.contains { $0.colors == project.palette } ? nil : BuiltInPalette(name: "Current Palette", colors: project.palette)
    }

    /// What a sheet or a layer with these colors is called.
    var title: String { [Self.standard.id, "Current Palette"].contains(id) ? String(localized: "Colors") : String(localized: name) }

    func sheet(tileSize: Int) -> Sheet { .starter(palette: colors, name: title, tileSize: tileSize) }
}

nonisolated extension Sheet {
    /// Whether there is nothing on it but a palette that comes with the app.
    var isPalette: Bool {
        let pixels = composite.pixels
        return BuiltInPalette.all.contains { $0.sheet(tileSize: tileSize).layers[0].image.pixels == pixels }
    }
}

nonisolated extension PixelImage {
    /// A tile for every color, row by row.
    static func tiles(_ colors: [RGBA], size: Int, columns: Int) -> PixelImage {
        let width = size * columns, rows = max((colors.count + columns - 1) / columns, 1)
        var image = PixelImage(width: width, height: size * rows)
        image.edit { out in
            for y in 0..<size * rows {
                for x in 0..<width {
                    let index = y / size * columns + x / size
                    if index < colors.count { out[y * width + x] = colors[index] }
                }
            }
        }
        return image
    }

    /// What a part of the picture looks like from far away. Nil when nothing is there.
    fileprivate func average(in area: PixelRect) -> SIMD3<Float>? {
        let area = area.intersection(PixelRect(x: 0, y: 0, width: width, height: height))
        var sum = SIMD3<Float>.zero, weight: Float = 0
        for y in area.y..<max(area.maxY, area.y) {
            for x in area.x..<max(area.maxX, area.x) {
                let color = self[x, y]
                sum += SIMD3(Float(color.r), Float(color.g), Float(color.b)) * Float(color.a)
                weight += Float(color.a)
            }
        }
        return weight > 0 ? sum / weight : nil
    }
}

nonisolated extension Project {
    /// Puts a palette in the place of a sheet. Everything that showed a tile gets the color that comes closest to it, so models still look like
    /// what they are.
    mutating func replaceSheet(at index: Int, with palette: BuiltInPalette) {
        let old = sheets[index], picture = old.composite, colors = palette.colors.map(\.lab)
        var new = palette.sheet(tileSize: old.tileSize), known: [PixelRect: PixelRect] = [:]
        new.id = old.id
        guard !colors.isEmpty else { return }
        /// The tile with the color for a part of the old sheet.
        func tile(for area: PixelRect) -> PixelRect {
            if let tile = known[area] { return tile }
            var number = 0
            if let average = picture.average(in: area) {
                let color = RGBA(r: UInt8(average.x.rounded()), g: UInt8(average.y.rounded()), b: UInt8(average.z.rounded()), a: 255).lab
                number = colors.indices.min { simd_distance_squared(colors[$0], color) < simd_distance_squared(colors[$1], color) }!
            }
            let tile = new.area(ofTile: PixelPoint(x: number % new.columns, y: number / new.columns))
            known[area] = tile
            return tile
        }
        sheets[index] = new
        for object in objects.indices {
            for layer in objects[object].layers.indices {
                objects[object].layers[layer].level?.updatePaints { paint in
                    guard paint.sheet == old.id, case let tile = tile(for: paint.area) else { return }
                    // Pictures of several cells find room on a single tile.
                    (paint.x, paint.y, paint.size) = (tile.x, tile.y, max(new.tileSize / max(paint.width, paint.height), 1))
                }
                if var shape = objects[object].layers[layer].shape, shape.sheet == old.id, shape.solid.kind != .sprite {
                    let size = shape.tileSize, area = shape.brush.area
                    let color = tile(for: PixelRect(x: area.x * size, y: area.y * size, width: area.width * size, height: area.height * size))
                    shape.show(PixelRect(x: color.x / new.tileSize, y: color.y / new.tileSize, width: 1, height: 1), of: new)
                    (objects[object].layers[layer].shape, objects[object].layers[layer].mesh) = (shape, shape.mesh(on: new))
                    continue
                }
                guard objects[object].layers[layer].mesh.faces.contains(where: { $0.sheet == old.id }) else { continue }
                objects[object].layers[layer].mesh.updateFaces { _, face in
                    guard face.sheet == old.id else { return }
                    let shown = face.uvBounds, tile = tile(for: face.pixelArea), low = SIMD2(Float(tile.x), Float(tile.y))
                    let before = TextureArea(min: shown.min, max: shown.max), after = TextureArea(min: low, max: low + Float(new.tileSize))
                    for corner in 0..<face.count { face.setUV(before.map(face.uv(at: corner), to: after), at: corner) }
                }
            }
        }
    }

    /// Puts a palette onto a new layer of a sheet, above another one. It goes where nothing is yet, and the sheet grows when there is no room, so
    /// everything looks the same as before. Returns the layer, or nil when the sheet cannot be that large.
    mutating func addLayer(with palette: BuiltInPalette, sheet index: Int, above sibling: UUID?) -> UUID? {
        let sheet = sheets[index], size = sheet.tileSize, columns = max(sheet.columns, Sheet.paletteColumns)
        let block = PixelSize(width: Sheet.paletteColumns, height: (palette.colors.count + Sheet.paletteColumns - 1) / Sheet.paletteColumns)
        guard block.height > 0, columns * size <= Self.largestSheet else { return nil }
        if columns > sheet.columns {
            sheets[index].resize(width: columns * size, height: sheet.height)
            sheets[index].ownHeight = sheet.ownHeight
        }
        guard let place = freePlace(for: block, sheet: index, growsBy: block.height) else { return nil }
        var layer = PixelLayer(name: palette.title, image: PixelImage(width: sheets[index].width, height: sheets[index].height))
        layer.image.stamp(.tiles(palette.colors, size: size, columns: Sheet.paletteColumns), x: place.x * size, y: place.y * size)
        sheets[index].layers.insert(layer, at: sheets[index].layerIndex(sibling).map { $0 + 1 } ?? sheets[index].layers.count)
        return layer.id
    }
}

extension Editor {
    /// Colors that somebody has chosen for painting stay when another palette comes.
    private var hasChosenColors: Bool { BuiltInPalette.current(in: project) != nil }

    /// Gives a palette to build with. It takes the place of colors that nothing uses yet, or becomes a sheet of its own. The cube of a new
    /// project changes along with it.
    func use(_ palette: BuiltInPalette) {
        // Its tiles are as large as the ones that people build with.
        let sheet = palette.sheet(tileSize: activeSheet?.plainTileSize ?? 16)
        if let known = project.sheet(like: sheet) { return showSheet(known.id) }
        let isNew = project.firstCubeTile.map { $0 == project.sheets.first?.tileForCube } ?? false, used = isNew ? [] : project.usedSheets, keepsColors = hasChosenColors
        let old = activeSheet.flatMap { used.contains($0.id) || !$0.isPalette ? nil : project.sheetIndex($0.id) }
        change(.addSheet) { project in
            if !keepsColors { project.palette = palette.colors }
            guard let old else { return project.sheets.append(sheet) }
            let isOnCube = isNew && project.usedSheets.contains(project.sheets[old].id)
            project.sheets[old] = sheet
            if isOnCube { project.addFirstCube(on: sheet) }
        }
        showSheet(sheet.id)
        modeling.brush = TileBrush()
    }

    /// Puts a palette in the place of the active sheet.
    func replaceSheet(with palette: BuiltInPalette) {
        guard let sheet = activeSheet, let index = project.sheetIndex(sheet.id) else { return }
        pixels.cancel()
        // Colors for painting that all come from the sheet go along with it. Nobody has chosen those.
        let shown = Set(sheet.composite.pixels), keepsColors = hasChosenColors && !project.palette.allSatisfy(shown.contains)
        change(.replacePicture) { project in
            if !keepsColors { project.palette = palette.colors }
            project.replaceSheet(at: index, with: palette)
        }
        // From now on, it has nothing to do with a file.
        SheetFiles.shared.forget(sheet.id)
        showSheet(sheet.id)
        modeling.brush = TileBrush()
        validate()
    }

    /// Puts a palette onto a layer of the active sheet, above the one in hand.
    func addPixelLayer(with palette: BuiltInPalette) {
        guard let sheet = activeSheet, let index = project.sheetIndex(sheet.id) else { return }
        pixels.cancel()
        var next = project
        guard let layer = next.addLayer(with: palette, sheet: index, above: pixels.layer?.id) else { return notice = .sheetIsTooSmall }
        change(.addLayer) { $0 = next }
        pixels.activeLayerID = layer
        let grown = next.sheets[index]
        if grown.height > sheet.height || grown.width > sheet.width { notice = .sheetHasGrown }
    }
}
