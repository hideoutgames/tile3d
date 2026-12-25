import SwiftUI

/// What becomes of pictures that somebody brings into the scene. Those that show a thing become solid objects, which share a sheet with a tile for
/// each of them. All others are sheets already.
nonisolated struct PictureImport: Sendable {
    private(set) var models: [ImportedModel] = []
    private(set) var sheets: [Sheet] = []
    private(set) var failures: [LibraryImport.Failure] = []

    /// With more things than this, nobody wants all of them in the scene. They only become a sheet.
    static let limit = 12
    /// Whatever is larger in pixels is no sprite.
    private static let largest = 512

    /// Without a depth, each thing gets one that fits its size.
    @concurrent init(_ files: [URL], depth: Int?, turns: Int, pixelsPerUnit: Int) async {
        var things: [(name: String, image: PixelImage)] = []
        for file in files {
            let access = ScopedAccess(file), name = file.deletingPathExtension().lastPathComponent
            defer { withExtendedLifetime(access) {} }
            guard let image = ImportFiles.read(file).flatMap(PixelImage.init(data:))?.withoutEnlargement, max(image.width, image.height) <= Project.largestSheet else {
                failures.append(LibraryImport.Failure(file: file.lastPathComponent, reason: ImportError.unreadable.localizedDescription))
                continue
            }
            if image.showsThing(upTo: Self.largest) {
                things.append((name, image))
            } else {
                let grid = SheetGrid.guess(for: image), packed = grid.pack(image)
                sheets.append(Sheet(name: name, image: packed, tileSize: min(grid.tileSize, packed.width, packed.height)))
            }
        }
        let room = Project.largestSheet / Self.largest
        for start in stride(from: 0, to: things.count, by: room * room) {
            let part = things[start..<min(start + room * room, things.count)], images = part.map(\.image)
            let (sheet, places) = Sheet.collecting(images, name: part.count == 1 ? part[start].name : String(localized: "Sprites"))
            guard things.count <= Self.limit else {
                sheets.append(sheet)
                continue
            }
            models += zip(part, places).map { thing, place in
                let depth = depth ?? SolidOptions.spriteDepth(tileSize: max(thing.image.width, thing.image.height))
                return ImportedModel(name: thing.name, project: Project(sprite: sheet.standing(place, depth: depth, turns: turns, pixelsPerUnit: pixelsPerUnit), on: [sheet], pixelsPerUnit: pixelsPerUnit))
            }
        }
    }
}

nonisolated extension PixelImage {
    /// Whether the picture shows one thing with nothing around it, and is not a sheet with many of them or with tiles.
    func showsThing(upTo largest: Int) -> Bool {
        let side = max(width, height), isSolid = pixels.map { $0.a >= 128 }
        guard side <= largest, isSolid.contains(true), isSolid.contains(false) else { return false }
        // A small one may well show two fish, or a door that fills it up to its edges.
        if side <= 32 { return true }
        let rim = (0..<width).flatMap { [$0, (height - 1) * width + $0] } + (0..<height).flatMap { [$0 * width, $0 * width + width - 1] }
        return (side <= 64 || rim.count { isSolid[$0] } * 2 <= rim.count) && hangsTogether(isSolid)
    }

    /// Whether at least half of some pixels are in one piece.
    private func hangsTogether(_ isSolid: [Bool]) -> Bool {
        var open = isSolid, largest = 0, all = 0
        for start in open.indices where open[start] {
            var piece = [start], next = 0
            open[start] = false
            while next < piece.count {
                let x = piece[next] % width, y = piece[next] / width
                next += 1
                for row in max(y - 1, 0)...min(y + 1, height - 1) {
                    for column in max(x - 1, 0)...min(x + 1, width - 1) where open[row * width + column] {
                        open[row * width + column] = false
                        piece.append(row * width + column)
                    }
                }
            }
            (largest, all) = (max(largest, piece.count), all + piece.count)
        }
        return largest * 2 >= all
    }
}

nonisolated extension Sheet {
    /// A sheet with a tile for each of some sprites, which stand in the middle of its lower edge. Also tells where each of them is.
    static func collecting(_ sprites: [PixelImage], name: String) -> (sheet: Sheet, places: [PixelRect]) {
        let longest = sprites.reduce(1) { max($0, $1.width, $1.height) }, columns = Int(Double(sprites.count).squareRoot().rounded(.up))
        // Tiles have a largest size. Beyond it, a sprite takes several.
        let isLarge = longest > TileGrid.sizes.upperBound, cell = isLarge ? (longest + 15) / 16 * 16 : max(longest, TileGrid.sizes.lowerBound)
        let places = sprites.indices.map { PixelRect(x: $0 % columns * cell, y: $0 / columns * cell, width: cell, height: cell) }
        var image = PixelImage(width: columns * cell, height: (sprites.count + columns - 1) / columns * cell)
        for (sprite, place) in zip(sprites, places) { image.stamp(sprite, x: place.x + (cell - sprite.width) / 2, y: place.maxY - sprite.height) }
        return (Sheet(name: name, image: image, tileSize: isLarge ? 16 : cell), places)
    }
}

extension Editor {
    /// Brings pictures into the scene, in one step. When none of them is a thing, the first tile is ready to be placed instead.
    func placePictures(_ files: [URL]) {
        Task {
            let found = await PictureImport(files, depth: modeling.solidOptions[.sprite]?.detail, turns: camera.side.turnsFromFront, pixelsPerUnit: project.pixelsPerUnit)
            LibraryImport.shared.report(found.failures)
            guard !found.models.isEmpty || !found.sheets.isEmpty else { return }
            await waitForFingers()
            var sheets: [UUID: UUID] = [:]
            beginChange(StepName("Add Pictures", "photo.on.rectangle"))
            if !found.sheets.isEmpty { change { sheets = $0.adopt(found.sheets) } }
            place(found.models)
            endChange()
            if let sheet = found.models.isEmpty ? sheets[found.sheets[0].id] : project.mostUsedSheet(ofLayers: project.layerIDs(ofObjects: modeling.selection.objects)) {
                showSheet(sheet)
                modeling.brush = TileBrush()
                // A level can go on with the new tiles right away.
                if found.models.isEmpty, mode != .level { takeFirstTile() }
            }
        }
    }

    /// Takes the first tile of the active sheet in hand that shows anything. One with clear pixels is placed as a sprite.
    private func takeFirstTile() {
        guard let sheet = activeSheet else { return }
        let tiles = (0..<sheet.rows).lazy.flatMap { row in (0..<sheet.columns).lazy.map { PixelPoint(x: $0, y: row) } }
        let tile = tiles.first { !sheet.isEmpty(in: sheet.area(ofTile: $0)) } ?? .zero
        mode = .model
        modeling.brush.area = PixelRect(x: tile.x, y: tile.y, width: 1, height: 1)
        modeling.tool = sheet.solidParts(of: sheet.area(ofTile: tile), least: 1).contains(0) ? .solid(.sprite) : .tile
    }
}
