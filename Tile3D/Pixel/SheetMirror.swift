import SwiftUI

/// The mirror of a flat sheet: a line, or two that cross.
///
/// It goes through the middle of the tile that is being drawn on, and comes along to the next one. Whoever moves it puts it
/// in one place for the whole sheet, such as between two tiles that make up one thing.
struct SheetMirror: Equatable, Codable {
    var isOn = false
    /// 0 for left and right, 1 for up and down.
    var axes: Set<Int> = [0]
    /// The places that were chosen, by sheet, in half pixels from the top left. The first one is across, the second one down.
    private var places: [UUID: SIMD2<Int>] = [:]

    /// The middle of every tile.
    private static let nowhere = -1

    func place(_ axis: Int, on sheet: UUID) -> Int? { places[sheet].flatMap { $0[axis] == Self.nowhere ? nil : $0[axis] } }

    mutating func move(_ axis: Int, to place: Int?, on sheet: UUID) {
        places[sheet, default: SIMD2(repeating: Self.nowhere)][axis] = place ?? Self.nowhere
    }
}

extension PixelController {
    /// How strokes on the flat sheet are repeated.
    var symmetry: Symmetry {
        guard let sheet else { return Symmetry() }
        guard sheetMirror.isOn else { return Symmetry(tileSize: sheet.tileSize) }
        return Symmetry(
            isHorizontal: sheetMirror.axes.contains(0), isVertical: sheetMirror.axes.contains(1), tileSize: sheet.tileSize,
            column: mirrorPlace(0) ?? pictureMiddle(0), row: mirrorPlace(1) ?? pictureMiddle(1))
    }

    /// Where a line was put. While a single tile is in focus, only lines that go through it count.
    private func mirrorPlace(_ axis: Int) -> Int? {
        guard let sheet, let place = sheetMirror.place(axis, on: sheet.id) else { return nil }
        guard let focus else { return place }
        let area = sheet.workArea(ofTile: focus), range = axis == 0 ? area.x..<area.maxX : area.y..<area.maxY
        return place > 2 * range.lowerBound && place < 2 * range.upperBound ? place : nil
    }

    /// The tile that the lines go through as long as nobody has moved them.
    private var mirroredTile: PixelPoint { focus ?? lastTile ?? visibleTile }

    /// Where a line shows: its place in half pixels, and the part of the sheet that it runs along.
    func mirrorLine(_ axis: Int) -> (place: Int, area: PixelRect)? {
        guard let sheet, sheetMirror.isOn, sheetMirror.axes.contains(axis) else { return nil }
        let tile = focus.map(sheet.workArea(ofTile:)) ?? sheet.area(ofTile: mirroredTile)
        if let place = mirrorPlace(axis) { return (place, focus == nil ? sheet.bounds : tile) }
        return (axis == 0 ? tile.x + tile.maxX : tile.y + tile.maxY, tile)
    }

    /// Moves a line to a place in pixels. The middle of a tile and the border between two hold on to it when they are closer than `reach`.
    func moveMirror(_ axis: Int, to place: Double, reach: Double) {
        guard let sheet else { return }
        let size = sheet.tileSize, area = focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds
        let range = axis == 0 ? area.x..<area.maxX : area.y..<area.maxY
        let held = (place * 2 / Double(size)).rounded() * Double(size) / 2
        let line = min(max(Int(((abs(held - place) < reach ? held : place) * 2).rounded()), 2 * range.lowerBound + 1), 2 * range.upperBound - 1)
        let tile = line / (2 * size), rest = line - tile * 2 * size
        // Back in the middle of a tile it goes along from tile to tile again.
        sheetMirror.move(axis, to: rest == size ? nil : line, on: sheet.id)
        if rest == size, focus == nil {
            var next = mirroredTile
            if axis == 0 { next.x = tile } else { next.y = tile }
            if next != lastTile { lastTile = next }
        }
        func pixels(_ halves: Int) -> String { (Double(halves) / 2).formatted(.number.precision(.fractionLength(0...1))) }
        dragLabel = rest == size ? String(localized: "Middle") : rest == 0 ? String(localized: "Between Tiles") : "\(pixels(rest)) + \(pixels(2 * size - rest)) px"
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
