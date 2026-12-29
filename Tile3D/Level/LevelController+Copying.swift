import Foundation
import simd

/// Copying cells, also into other layers, levels and projects.
extension LevelController {
    var canPaste: Bool { pasteNeeds == nil }
    var pasteNeeds: LocalizedStringResource? {
        switch ClipboardWatch.shared.content {
        case .cells, .objects: nil
        case .layers, .tiles: "Can’t paste model tiles here"
        case nil: "Copy something first"
        }
    }
    var canCopy: Bool { held != nil || !selection.isEmpty }

    func copySelected() {
        if held != nil { return editor.copyObjects(heldModels) }
        guard var layer, let map, !selection.isEmpty, var object else { return }
        (layer.level, layer.parent) = (map.keeping(selection), nil)
        object.layers = [layer]
        var copy = editor.project.keeping(object)
        // Its tiles are still those of the whole level.
        copy.updateLevels(since: Project(layers: [], sheets: [], palette: []), using: LevelMesher())
        editor.putOnClipboard(copy, as: .cells)
    }

    func paste() {
        switch Clipboard.content {
        case .objects: _ = take(editor.pasteObjects())
        case .cells: pasteCells()
        case .layers, .tiles, nil: break
        }
    }

    /// Cells go where they were, or beside that place when the same ones are there. They stay in hand and take nothing away until they are put
    /// down. The first ones of a level are in the middle, and bring their grid along.
    private func pasteCells() {
        guard let copied = Clipboard.take(.cells) else { return }
        editor.beginChange(.paste)
        defer { editor.endChange() }
        if !takeLevel() { addLevel() }
        guard let layer, layer.isMovable else { return editor.notice = .cannotChange(layer) }
        var cells: LevelMap?
        editor.change { cells = $0.adoptObjects(of: copied).first?.layers.first?.level }
        guard var cells, !cells.isEmpty else { return }
        let isFirst = object?.layers.allSatisfy { $0.level?.isEmpty ?? true } ?? true
        if isFirst {
            guard let place = editor.project.place(ofLayer: layer.id) else { return }
            editor.change { project in
                let map = project.objects[place.object].layers[place.layer].level!
                var grid = LevelMap(cell: cells.cell, tile: cells.tile, step: cells.step, density: map.density)
                (grid.placement, grid.elevation, grid.isSolid, grid.hasShades) = (map.placement, map.elevation, map.isSolid, map.hasShades)
                project.objects[place.object].layers[place.layer].level = grid
            }
        }
        // Tiles come to tiles, so both need cells of the same size.
        let (own, count) = (tileCells, cells.tileCells)
        if own % count == 0, cells.canBeRefined(by: own / count) {
            cells = cells.refined(by: own / count)
        } else if count % own == 0 {
            guard divideCells(by: count / own) else { return editor.notice = Editor.Notice(text: "Grid too fine for this level", symbol: "grid") }
        }
        guard let map, let bounds = cells.bounds else { return }
        tool = .select
        held = nil
        var lift = LevelLift(cells, into: map)
        if isFirst { lift.way = SIMD2((bounds.low.x + bounds.high.x) / -2, (bounds.low.y + bounds.high.y) / -2).divided(by: tileCells) &* tileCells }
        while lift.isThere { lift.way.x += lift.size.x }
        show(lift, .paste)
        isSelectionUsed = true
    }
}
