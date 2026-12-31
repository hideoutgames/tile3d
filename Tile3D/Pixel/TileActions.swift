import Foundation
import simd

/// Working on one tile at a time. Actions on a whole tile change all of its pixel layers.
extension PixelController {
    // MARK: Focus

    func focus(on tile: PixelPoint) {
        guard let sheet, !sheet.isUnwrapped, sheet.contains(tile: tile) else { return }
        if focus != tile { selection = nil }
        focus = tile
    }

    func toggleFocus() {
        if focus == nil { focus(on: lastTile ?? visibleTile) } else { leaveFocus() }
    }

    func leaveFocus() {
        focus = nil
        selection = nil
    }

    /// The tile next to everything that is in focus. Pictures of a moving tile have the same neighbors as the tile itself.
    private func neighbor(x: Int, y: Int) -> PixelPoint? {
        guard let sheet, let focus = focus.map(sheet.home(ofTile:)) else { return nil }
        let tiles = sheet.tiles(touching: sheet.workArea(ofTile: focus))
        let next = PixelPoint(x: (x < 0 ? tiles.x : x > 0 ? tiles.maxX - 1 : focus.x) + x, y: (y < 0 ? tiles.y : y > 0 ? tiles.maxY - 1 : focus.y) + y)
        return sheet.contains(tile: next) ? next : nil
    }

    func canStep(x: Int, y: Int) -> Bool { neighbor(x: x, y: y) != nil }

    /// The next tile takes the place of the one before. A view that somebody has moved only follows, and comes no closer.
    func step(x: Int, y: Int) {
        guard let sheet, let focus, let next = neighbor(x: x, y: y) else { return }
        var view = views[sheet.id, focus]
        view?.follow(from: sheet.workArea(ofTile: focus), to: sheet.workArea(ofTile: next))
        // Nobody would find a tile that is out of sight. Repeated ones are everywhere.
        self.focus(on: next)
        if isRepeating || seesFocus { views[sheet.id, next] = view }
    }

    /// Goes to a tile that was tapped. A view that somebody has moved stays where it is, because the tile is there already.
    func go(to tile: PixelPoint) {
        guard let sheet, let focus, sheet.contains(tile: tile) else { return self.focus(on: tile) }
        var view = views[sheet.id, focus]
        let old = sheet.wayHome(fromTile: focus), new = sheet.wayHome(fromTile: tile)
        view?.center.x += CGFloat(old.x - new.x)
        view?.center.y += CGFloat(old.y - new.y)
        self.focus(on: tile)
        views[sheet.id, tile] = view
    }

    // MARK: Coming from Model mode

    /// The tile that is chosen for modeling is the chosen one for drawing too, until somebody picks another one here.
    func takeTileFromModel() {
        guard let sheet, let area = editor.modeling.chosenArea, case let choice = TileArea(sheet: sheet.id, area: area), choice != modelChoice else { return }
        modelChoice = choice
        lastTile = sheet.tile(at: area.corner)
    }

    // MARK: Whole tile

    /// Changes the tile in focus on every layer that is not locked.
    private func editTile(_ name: StepName, _ body: (inout PixelImage, PixelRect) -> Void) {
        guard let sheet, let focus, let index = editor.project.sheetIndex(sheet.id) else { return }
        let area = sheet.workArea(ofTile: focus)
        selection = nil
        editor.change(name) { project in
            project.sheets[index].updateBitmaps { layer in
                if !layer.isLocked { body(&layer.image, area) }
            }
            project.sheets[index].dropLostGlow()
        }
    }

    private func replaceTile(_ name: StepName, _ body: (PixelImage) -> PixelImage) {
        editTile(name) { image, area in
            let result = body(image.cropped(to: area))
            image.clear(area)
            image.stamp(result, x: area.x, y: area.y)
        }
    }

    func turnTile() { replaceTile(.turn, \.turned) }
    func flipTile(horizontally: Bool) { replaceTile(.flip) { $0.flipped(horizontally: horizontally) } }
    func clearTile() { editTile(StepName("Clear Tile", "trash")) { image, area in image.clear(area) } }
    func shiftTile(x: Int, y: Int) { editTile(.move) { image, area in image.shift(area, x: x, y: y) } }

    // MARK: Swapping

    /// Goes back to the whole sheet, where the next tap chooses the other tile.
    func beginSwapping() {
        swapSource = focus
        leaveFocus()
    }

    /// Lets two tiles trade places. The model follows, so it looks the same as before.
    func swap(with other: PixelPoint) {
        guard let first = swapSource, let sheet, let index = editor.project.sheetIndex(sheet.id) else { return }
        swapSource = nil
        guard first != other, sheet.contains(tile: other) else { return }
        editor.change(StepName("Swap Tiles", "rectangle.2.swap")) { $0.swapTiles(first, other, sheet: index) }
        lastTile = other
    }
}

nonisolated extension Project {
    mutating func swapTiles(_ a: PixelPoint, _ b: PixelPoint, sheet index: Int) {
        let sheet = sheets[index], first = sheet.area(ofTile: a), second = sheet.area(ofTile: b)
        sheets[index].updateBitmaps { layer in
            let one = layer.image.cropped(to: first), two = layer.image.cropped(to: second)
            for area in [first, second] { layer.image.clear(area) }
            layer.image.stamp(two, x: first.x, y: first.y)
            layer.image.stamp(one, x: second.x, y: second.y)
        }
        sheets[index].exchangePlaces(first, second)
        let offset = SIMD2(Float(second.x - first.x), Float(second.y - first.y))
        for object in objects.indices {
            for layer in objects[object].layers.indices {
                if let shape = objects[object].layers[layer].shape, shape.sheet == sheet.id, shape.tileSize == sheet.tileSize, shape.brush.area.width * shape.brush.area.height == 1 {
                    let tile = PixelPoint(x: shape.brush.area.x, y: shape.brush.area.y), other = tile == a ? b : tile == b ? a : tile
                    objects[object].layers[layer].shape?.brush.area = PixelRect(x: other.x, y: other.y, width: 1, height: 1)
                }
                for (index, face) in objects[object].layers[layer].mesh.faces.enumerated() where face.sheet == sheet.id {
                    let area = face.pixelArea
                    // Faces that show more than one tile have no other place to go.
                    let move = area.intersection(first) == area ? offset : area.intersection(second) == area ? -offset : nil
                    guard let move else { continue }
                    objects[object].layers[layer].mesh.update(face: index) { face in
                        for corner in 0..<face.count { face.setUV(face.uv(at: corner) + move, at: corner) }
                    }
                }
            }
        }
    }
}
