import Foundation
import simd

/// Working on one tile at a time. Actions on a whole tile change all of its pixel layers.
extension PixelController {
    // MARK: Focus

    func focus(on tile: PixelPoint) {
        guard let sheet, sheet.contains(tile: tile) else { return }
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

    func canStep(x: Int, y: Int) -> Bool {
        guard let sheet, let focus else { return false }
        return sheet.contains(tile: PixelPoint(x: focus.x + x, y: focus.y + y))
    }

    func step(x: Int, y: Int) {
        guard let focus, canStep(x: x, y: y) else { return }
        self.focus(on: PixelPoint(x: focus.x + x, y: focus.y + y))
    }

    // MARK: Whole tile

    /// Changes the tile in focus on every layer that is not locked.
    private func editTile(_ body: (inout PixelImage, PixelRect) -> Void) {
        guard let sheet, let focus, let index = editor.project.sheetIndex(sheet.id) else { return }
        let area = sheet.area(ofTile: focus)
        selection = nil
        editor.change { project in
            for layer in project.sheets[index].layers.indices where !project.sheets[index].layers[layer].isLocked {
                body(&project.sheets[index].layers[layer].image, area)
            }
        }
    }

    private func replaceTile(_ body: (PixelImage) -> PixelImage) {
        editTile { image, area in
            let result = body(image.cropped(to: area))
            image.clear(area)
            image.stamp(result, x: area.x, y: area.y)
        }
    }

    func turnTile() { replaceTile(\.turned) }
    func flipTile(horizontally: Bool) { replaceTile { $0.flipped(horizontally: horizontally) } }
    func clearTile() { editTile { image, area in image.clear(area) } }
    func shiftTile(x: Int, y: Int) { editTile { image, area in image.shift(area, x: x, y: y) } }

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
        editor.change { $0.swapTiles(first, other, sheet: index) }
        lastTile = other
    }
}

nonisolated extension Project {
    mutating func swapTiles(_ a: PixelPoint, _ b: PixelPoint, sheet index: Int) {
        let sheet = sheets[index], first = sheet.area(ofTile: a), second = sheet.area(ofTile: b)
        for layer in sheets[index].layers.indices {
            let one = sheets[index].layers[layer].image.cropped(to: first), two = sheets[index].layers[layer].image.cropped(to: second)
            for area in [first, second] { sheets[index].layers[layer].image.clear(area) }
            sheets[index].layers[layer].image.stamp(two, x: first.x, y: first.y)
            sheets[index].layers[layer].image.stamp(one, x: second.x, y: second.y)
        }
        let offset = SIMD2(Float(second.x - first.x), Float(second.y - first.y))
        for object in objects.indices {
            for layer in objects[object].layers.indices {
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
