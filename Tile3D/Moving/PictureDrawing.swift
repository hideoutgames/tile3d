import SwiftUI

/// What the flat canvas shows while a picture of a moving tile is in focus, as ways to other places on the sheet.
struct ShownPicture {
    /// The picture that takes the place of the one in focus while all of them play.
    var shift = PixelPoint.zero
    /// The one that shines through.
    var ghost = PixelPoint.zero
    /// The tile itself. What is around it shows around every picture, so that nothing else changes from one to the next.
    var home = PixelPoint.zero
}

/// Drawing the pictures of a moving tile.
extension PixelController {
    /// The moving tile in focus, and which of its pictures that is.
    var focusedPicture: (tile: MovingTile, frame: Int)? {
        guard !paintsOnModel, let sheet, let focus, let place = sheet.picture(at: sheet.area(ofTile: focus)) else { return nil }
        return (sheet.moving[place.tile], place.frame)
    }

    func shownPicture(at seconds: Double) -> ShownPicture {
        guard let (tile, frame) = focusedPicture else { return ShownPicture() }
        func way(to other: Int) -> PixelPoint { tile.frames[frame].way(to: tile.frames[other]) }
        if playsPictures { return ShownPicture(shift: way(to: tile.frame(at: seconds)), home: way(to: 0)) }
        return ShownPicture(ghost: showsGhosts ? way(to: tile.frame(before: frame)) : .zero, home: way(to: 0))
    }

    /// The picture in focus may be gone, for example after undo. Its tile is still there.
    func leaveLostPicture() {
        guard let sheet, let focus, let focusHome, focusHome != focus, sheet.home(ofTile: focus) == focus, sheet.contains(tile: focusHome) else { return }
        self.focus = focusHome
    }

    /// The middle of a picture that is larger than a tile, in half pixels. Smaller ones have the same middle as their tile.
    func pictureMiddle(_ axis: Int) -> Int? {
        guard let sheet, let focus, case let area = sheet.workArea(ofTile: focus), area != sheet.area(ofTile: focus) else { return nil }
        return axis == 0 ? area.x + area.maxX : area.y + area.maxY
    }

    /// What can move: the chosen tile, or several tiles that are selected.
    var motionArea: PixelRect? {
        guard let sheet, !sheet.isUnwrapped else { return nil }
        if !isTileNewer, let selectedTiles { return sheet.area(ofTiles: selectedTiles) }
        guard let tile = chosenTile, sheet.contains(tile: tile) else { return nil }
        return sheet.workArea(ofTile: tile)
    }

    /// Several whole tiles that a selection covers, give or take a few pixels.
    var selectedTiles: PixelRect? {
        guard focus == nil, let sheet, let area = selection?.bounds else { return nil }
        func line(_ place: Int) -> Int? {
            let line = (Double(place) / Double(sheet.tileSize)).rounded()
            return abs(line * Double(sheet.tileSize) - Double(place)) * 4 <= Double(sheet.tileSize) ? Int(line) : nil
        }
        guard let left = line(area.x), let top = line(area.y), let right = line(area.maxX), let bottom = line(area.maxY), right > left, bottom > top,
              (right - left) * (bottom - top) > 1 else { return nil }
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    // MARK: Pictures

    func togglePlaying() {
        // What is selected belongs to one picture only.
        if !playsPictures { deselect() }
        playsPictures.toggle()
    }

    func show(picture frame: Int) {
        guard let (tile, _) = focusedPicture, let sheet, tile.frames.indices.contains(frame) else { return }
        playsPictures = false
        focus(on: sheet.tile(at: tile.frames[frame]))
    }

    /// Changes the tile in focus as one step, and then shows one of its pictures.
    private func changePictures(_ name: StepName, showing frame: Int, _ body: (inout Project, _ sheet: Int, _ tile: UUID) -> Void) {
        guard let (tile, _) = focusedPicture, let index = editor.project.sheetIndex(sheet?.id) else { return }
        cancel()
        editor.change(name) { body(&$0, index, tile.id) }
        // A tile whose last other picture is gone does not move any more.
        let place = editor.project.sheets[index].moving.first { $0.id == tile.id }.map { $0.frames[min(frame, $0.frames.count - 1)] } ?? tile.frames[0]
        playsPictures = false
        if let sheet { focus(on: sheet.tile(at: place)) }
    }

    func duplicatePicture(_ frame: Int) {
        var hasRoom = true
        changePictures(StepName("Add Picture", "film"), showing: frame + 1) { hasRoom = $0.duplicatePicture(frame, of: $2, onSheet: $1) }
        if !hasRoom { editor.notice = .sheetIsFull }
    }

    func deletePicture(_ frame: Int) {
        guard let (tile, shown) = focusedPicture else { return }
        // The one that is being drawn stays in sight, and the next one takes the place of one that is gone.
        changePictures(StepName("Delete Picture", "trash"), showing: shown > frame || shown == tile.frames.count - 1 ? max(shown - 1, 0) : shown) { $0.removePicture(frame, of: $2, onSheet: $1) }
    }

    func movePicture(_ frame: Int, to target: Int) {
        guard let (_, shown) = focusedPicture, frame != target else { return }
        let next = shown == frame ? target : shown > frame && shown <= target ? shown - 1 : shown < frame && shown >= target ? shown + 1 : shown
        changePictures(.reorder, showing: next) { $0.movePicture(frame, to: target, of: $2, onSheet: $1) }
    }
}

nonisolated extension MovingTile {
    /// The picture that shows before another one.
    func frame(before frame: Int) -> Int { frame > 0 ? frame - 1 : swings ? min(1, frames.count - 1) : frames.count - 1 }
}

extension Editor.Notice {
    static var sheetIsFull: Editor.Notice { Editor.Notice(text: "The sheet is full", symbol: "square.grid.3x3.fill") }
    static var sheetIsTooSmall: Editor.Notice { Editor.Notice(text: "Not enough room on the sheet", symbol: "square.grid.3x3.fill") }
    static var textureIsFull: Editor.Notice { Editor.Notice(text: "Not enough room on the texture", symbol: Unwrapping.symbol, seconds: 1.8) }
    static var sheetHasGrown: Editor.Notice { Editor.Notice(text: "Made the sheet bigger to fit", symbol: "square.grid.3x3.fill", seconds: 1.6) }
}
