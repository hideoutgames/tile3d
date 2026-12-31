import SwiftUI

/// The mirror of a flat sheet: a line, or two that cross.
///
/// It goes through the middle of the tile that is being drawn on, and comes along to the next one. Whoever moves it puts it
/// in one place for the whole sheet, such as between two tiles that make up one thing. That is saved with the sheet, so it is a step like any other.
struct SheetMirror: Equatable, Codable {
    var isOn = false
    /// 0 for left and right, 1 for up and down.
    var axes: Set<Int> = [0]
    /// Where older versions of the app have saved the lines, by sheet. The first one is across, the second one down, and those that nobody has
    /// moved are at -1.
    private var places: [UUID: SIMD2<Int>] = [:]

    func lines(on sheet: UUID) -> MirrorLines? {
        guard let known = places[sheet] else { return nil }
        var lines = MirrorLines()
        for axis in 0..<2 where known[axis] >= 0 { lines[axis] = known[axis] }
        return lines
    }
}

extension PixelController {
    /// How strokes on the flat sheet are repeated.
    var symmetry: Symmetry {
        guard let sheet else { return Symmetry() }
        // The pieces of a texture lie anywhere. Whoever wants both sides of a model paints on the model itself.
        guard sheetMirror.isOn, !sheet.isUnwrapped else { return Symmetry(tileSize: sheet.tileSize) }
        return Symmetry(
            isHorizontal: sheetMirror.axes.contains(0), isVertical: sheetMirror.axes.contains(1), tileSize: sheet.tileSize,
            column: mirrorPlace(0) ?? pictureMiddle(0), row: mirrorPlace(1) ?? pictureMiddle(1))
    }

    /// Where somebody has put the lines, or where a finger has them right now.
    private var mirrorLines: MirrorLines { movedLines ?? sheet.flatMap { $0.mirrorLines ?? sheetMirror.lines(on: $0.id) } ?? MirrorLines() }

    /// Where a line was put. While a single tile is in focus, only lines that go through it count.
    private func mirrorPlace(_ axis: Int) -> Int? {
        guard let sheet, let place = mirrorLines[axis] else { return nil }
        let area = focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds, range = axis == 0 ? area.x..<area.maxX : area.y..<area.maxY
        return place > 2 * range.lowerBound && place < 2 * range.upperBound ? place : nil
    }

    /// The tile that the lines go through as long as nobody has moved them.
    private var mirroredTile: PixelPoint { focus ?? lastTile ?? visibleTile }

    /// Where a line shows: its place in half pixels, and the part of the sheet that it runs along.
    func mirrorLine(_ axis: Int) -> (place: Int, area: PixelRect)? {
        guard let sheet, !sheet.isUnwrapped, sheetMirror.isOn, sheetMirror.axes.contains(axis) else { return nil }
        let tile = focus.map(sheet.workArea(ofTile:)) ?? sheet.area(ofTile: mirroredTile)
        if let place = mirrorPlace(axis) { return (place, focus == nil ? sheet.bounds : tile) }
        return (axis == 0 ? tile.x + tile.maxX : tile.y + tile.maxY, tile)
    }

    /// Moves a line to a place in pixels, until `settleMirror` leaves it there. The middle of a tile and the border between two hold on to it when
    /// they are closer than `reach`.
    func moveMirror(_ axis: Int, to place: Double, reach: Double) {
        guard let sheet else { return }
        let size = sheet.tileSize, area = focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds
        let range = axis == 0 ? area.x..<area.maxX : area.y..<area.maxY
        let held = (place * 2 / Double(size)).rounded() * Double(size) / 2
        let line = min(max(Int(((abs(held - place) < reach ? held : place) * 2).rounded()), 2 * range.lowerBound + 1), 2 * range.upperBound - 1)
        let tile = line / (2 * size), rest = line - tile * 2 * size
        var lines = mirrorLines
        if movedLines == nil { lines.tileBefore = mirroredTile }
        // Back in the middle of a tile it goes along from tile to tile again.
        lines[axis] = rest == size ? nil : line
        if rest == size, focus == nil {
            var next = mirroredTile
            if axis == 0 { next.x = tile } else { next.y = tile }
            if next != lastTile { lastTile = next }
        }
        lines.tile = mirroredTile
        if lines != movedLines { movedLines = lines }
        func pixels(_ halves: Int) -> String { (Double(halves) / 2).formatted(.number.precision(.fractionLength(0...1))) }
        dragLabel = rest == size ? String(localized: "Middle") : rest == 0 ? String(localized: "Between Tiles") : "\(pixels(rest)) + \(pixels(2 * size - rest)) px"
    }

    /// Leaves the lines where a finger has put them. That is a step, unless they are back where they were.
    func settleMirror() {
        guard let lines = movedLines else { return }
        movedLines = nil
        let old = mirrorLines
        guard let index = editor.project.sheetIndex(sheet?.id), lines[0] != old[0] || lines[1] != old[1] || lines.tile != lines.tileBefore else { return }
        editor.change(.moveMirror) { $0.sheets[index].mirrorLines = lines }
    }

    /// Lets go of a line as if nobody had touched it.
    func cancelMirror() {
        guard let lines = movedLines else { return }
        movedLines = nil
        if lastTile != nil, lastTile != lines.tileBefore { lastTile = lines.tileBefore }
    }

    /// Undo and redo also go back to the tile that the lines went through.
    func followMirror(since old: Project) {
        guard focus == nil, let sheet, let before = old.sheets.first(where: { $0.id == sheet.id }), before.mirrorLines != sheet.mirrorLines else { return }
        guard let tile = sheet.mirrorLines?.tile ?? before.mirrorLines?.tileBefore, sheet.contains(tile: tile), tile != lastTile else { return }
        lastTile = tile
    }
}

/// The mirror of the flat sheet in the bar.
struct SheetMirrorButton: View {
    @Bindable var pixels: PixelController

    var body: some View {
        MirrorButton(isOn: $pixels.sheetMirror.isOn, showsPanel: $pixels.showsMirrorPanel) {
            MirrorPanel(isOn: $pixels.sheetMirror.isOn, axes: $pixels.sheetMirror.axes, subject: .sheet) {}
        }
    }
}
