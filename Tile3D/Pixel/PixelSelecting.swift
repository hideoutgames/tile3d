import UIKit

/// Selecting pixels, and moving, turning and scaling what is selected.
extension PixelController {
    // MARK: Touches

    func beginSelecting(at point: PixelPoint) {
        guard let image = layer?.image else { return }
        if let selection, isInside(point, selection.bounds) {
            guard checkLayer(layer) else { return }
            action = .move(floating(selection, in: image), start: point)
            return
        }
        switch drawingTool {
        case .lasso:
            selection = nil
            lassoPath = [point]
            action = .lasso
        case .wand:
            selectColor(at: point)
        default:
            action = .marquee(start: point, hadSelection: selection != nil)
            selection = nil
        }
    }

    private func selectColor(at point: PixelPoint) {
        let region = selectable
        guard let image = layer?.image, let spot = region.place(point.x, point.y) else { return selection = nil }
        if focus == nil, let tile = sheet?.tile(at: spot), tile != lastTile { lastTile = tile }
        selection = wandStaysConnected ? PixelMask(connectedTo: spot, of: image, in: region) : PixelMask(image[spot.x, spot.y], of: image, in: region)
    }

    func beginScaling(_ handle: SelectionHandle) {
        guard adjustment == nil, let selection, let image = layer?.image, isDrawable else { return }
        action = .scale(floating(selection, in: image), handle)
    }

    func continueSelecting(to point: PixelPoint, isRegular: Bool) {
        switch action {
        case .marquee(let start, _):
            let end = isRegular ? PixelImage.regularEnd(of: .rectangle, from: start, to: point) : point
            let area = PixelRect(from: start, to: end).intersection(selectable.area)
            selection = area.isEmpty ? nil : PixelMask(area)
            dragLabel = area.isEmpty ? nil : "\(area.width) × \(area.height)"
        case .lasso:
            if lassoPath.last != point { lassoPath.append(point) }
        case .move(var lift, let start):
            lift.frame = lift.frame.moved(x: point.x - start.x, y: point.y - start.y)
            dragLabel = "\(point.x - start.x), \(point.y - start.y)"
            show(lift)
        case .scale(var lift, let handle):
            lift.frame = handle.frame(lift.frame, draggedTo: point, isRegular: isRegular)
            dragLabel = "\(lift.frame.width) × \(lift.frame.height)"
            show(lift)
        default: break
        }
    }

    func endSelecting() {
        switch action {
        case .marquee(let start, let hadSelection):
            noteSelectedTile()
            // A tap next to a selection removes it. Without one, it takes the whole tile.
            guard selection == nil, dragLabel == nil, !hadSelection, let sheet, let spot = selectable.place(start.x, start.y) else { return }
            selection = PixelMask(sheet.area(ofTile: sheet.tile(at: spot)).intersection(sheet.bounds))
            noteSelectedTile()
        case .lasso:
            // A tap is no loop.
            selection = lassoPath.count > 2 ? PixelMask(lasso: lassoPath, in: selectable.area) : nil
            lassoPath = []
            noteSelectedTile()
        case .move(_, let start) where shownLift == nil && drawingTool == .wand:
            selectColor(at: start)
        case .move: if let lift = shownLift { put(lift, .move) }
        case .scale: if let lift = shownLift { put(lift, .scale) }
        default: break
        }
    }

    /// Whoever selects something chooses the tile below it as well, or the first one of several.
    private func noteSelectedTile() {
        guard focus == nil, let sheet, let area = selection?.bounds else { return }
        let tile = selectedTiles?.corner ?? sheet.tile(at: PixelPoint(x: (area.x + area.maxX) / 2, y: (area.y + area.maxY) / 2))
        if tile != lastTile, sheet.contains(tile: tile) { lastTile = tile }
    }

    /// The part of the sheet that can be selected right now.
    private var selectable: PixelRegion {
        let area = sheet.map { sheet in focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds } ?? PixelRect(x: 0, y: 0, width: 0, height: 0)
        return PixelRegion(area: area, wraps: focus != nil && isRepeating)
    }

    private func isInside(_ point: PixelPoint, _ area: PixelRect) -> Bool {
        area.contains(point.x, point.y) || selectable.place(point.x, point.y).map { area.contains($0.x, $0.y) } ?? false
    }

    // MARK: Floating pixels

    /// The selected pixels, lifted off their layer. Pixels that float already keep all their detail.
    private func floating(_ selection: PixelMask, in image: PixelImage) -> Lift {
        if let known = lifts[image.revision], known.selection == selection, known.matches(sheet?.glow?.image, in: selectable) { return known }
        let lift = Lift(selection, from: image, glow: sheet?.glow?.image)
        lifts[image.revision] = lift
        return lift
    }

    private func show(_ lift: Lift) {
        shownLift = lift
        selection = lift.selection
        show(lift.result(in: selectable))
        if let place, let glow = lift.glow(in: selectable) { live?.sheets[place.sheet].updateGlow { $0 = glow } }
    }

    /// Puts the pixels down for now. They stay selected and can be picked up again.
    private func put(_ lift: Lift, _ name: StepName) {
        show(lift)
        shownLift = nil
        commit(name)
        selection = lift.selection
        noteSelectedTile()
        if let revision = layer?.image.revision { lifts[revision] = lift }
    }

    private func editLift(_ name: StepName, _ body: (inout Lift) -> Void) {
        guard let selection, let image = layer?.image, isDrawable else { return }
        var lift = floating(selection, in: image)
        body(&lift)
        put(lift, name)
    }

    // MARK: Actions

    func flipSelection(horizontally: Bool) { editLift(.flip) { $0.flip(horizontally: horizontally) } }
    func turnSelection() { editLift(.turn) { $0.turn() } }
    func moveSelection(x: Int, y: Int) { editLift(.move) { $0.frame = $0.frame.moved(x: x, y: y) } }

    /// How far a copy goes: right beside the original, or as far as there is room. Nil when everything is selected.
    private var wayOfCopy: PixelPoint? {
        guard let frame = selection?.bounds else { return nil }
        let area = selectable.area
        let ways = [
            PixelPoint(x: min(frame.width, area.maxX - frame.maxX), y: 0), PixelPoint(x: -min(frame.width, frame.x - area.x), y: 0),
            PixelPoint(x: 0, y: min(frame.height, area.maxY - frame.maxY)), PixelPoint(x: 0, y: -min(frame.height, frame.y - area.y))
        ]
        return ways.first { abs($0.x) == frame.width || abs($0.y) == frame.height } ?? ways.filter { $0.x != 0 || $0.y != 0 }.max { abs($0.x) + abs($0.y) < abs($1.x) + abs($1.y) }
    }

    var canDuplicate: Bool { wayOfCopy != nil }

    /// Leaves a copy beside the original, ready to be moved on. It takes nothing away until it is put down.
    func duplicateSelection() {
        guard let selection, let image = layer?.image, checkLayer(layer), let way = wayOfCopy else { return }
        var copy = floating(selection, in: image)
        copy.base = image
        if let glow = copy.glow { copy.glow = (sheet?.glow?.image ?? glow.base, glow.image) }
        copy.frame = copy.frame.moved(x: way.x, y: way.y)
        put(copy, .duplicate)
    }

    func scaleSelection(by factor: Int) {
        editLift(.scale) { $0.frame = PixelRect(x: $0.frame.x, y: $0.frame.y, width: $0.frame.width * factor, height: $0.frame.height * factor) }
    }

    func selectAll() {
        guard let sheet else { return }
        if !tool.selects { tool = .select }
        selection = PixelMask(focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds)
    }

    func deselect() { selection = nil }

    /// Pixels that float are taken away without harming what is below them.
    func deleteSelection() {
        if let selection {
            guard let place, let image = layer?.image, isDrawable else { return }
            let lift = floating(selection, in: image)
            editor.change(.delete) { project in
                project.sheets[place.sheet].layers[place.layer].image = lift.base
                if let glow = lift.glow { project.sheets[place.sheet].updateGlow { $0 = glow.base } }
                project.sheets[place.sheet].dropLostGlow()
            }
        } else if focus != nil {
            clearTile()
        }
    }

    // MARK: Clipboard

    private static let pictureType = "public.png"
    /// The light of a copied picture, which no other app knows about.
    private static let glowType = "no.hideout.tile3d.glow"

    /// Copies the selection, or the whole tile or sheet the way it looks.
    func copySelection() {
        guard let sheet, let layer else { return }
        let area = focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds
        let image = selection.map(layer.image.cut) ?? sheet.composite.cropped(to: area)
        var item = [Self.pictureType: image.pngData]
        if let glow = sheet.glow?.image { item[Self.glowType] = (selection.map { Lift($0, from: layer.image, glow: glow).glow!.image } ?? glow.cropped(to: area)).pngData }
        UIPasteboard.general.setItems([item])
        editor.notice = Editor.Notice(text: "Copied", symbol: "doc.on.doc")
    }

    func cutSelection() {
        guard selection != nil else { return }
        copySelection()
        deleteSelection()
    }

    /// Puts the copied picture on the sheet, ready to be moved.
    func paste() {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.pictureType) ?? UIPasteboard.general.image?.pngData(),
              let image = PixelImage(data: data) else { return }
        place(image, glow: UIPasteboard.general.data(forPasteboardType: Self.glowType).flatMap(PixelImage.init(data:)))
    }

    /// Lands on the given tile, or else on the one in focus, at the selection or in the middle of the view.
    func place(_ image: PixelImage, glow light: PixelImage? = nil, on target: PixelPoint? = nil) {
        guard let sheet, let base = layer?.image, checkLayer(layer) else { return }
        if target != nil, focus == nil { selection = nil }
        let tile = focus ?? target ?? selection.map { sheet.tile(at: PixelPoint(x: $0.bounds.x, y: $0.bounds.y)) } ?? visibleTile
        let corner = focus == nil ? selection.map { PixelPoint(x: $0.bounds.x, y: $0.bounds.y) } : nil
        let area = sheet.workArea(ofTile: tile), origin = corner ?? PixelPoint(x: area.x, y: area.y)
        tool = .select
        var glow: (base: PixelImage, image: PixelImage)?
        if light != nil || sheet.glow != nil {
            glow = (sheet.glow?.image ?? PixelImage(width: sheet.width, height: sheet.height), light ?? PixelImage(width: image.width, height: image.height))
        }
        put(Lift(
            base: base, image: image, mask: PixelMask(image.bounds),
            frame: PixelRect(x: origin.x, y: origin.y, width: image.width, height: image.height), glow: glow), .paste)
    }
}
