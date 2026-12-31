import Foundation

/// What the finger is doing on the flat sheet.
enum PixelAction {
    case none
    case freehand(PixelStroke)
    case fill
    case glow(GlowTouch)
    case shape(PixelShape, start: PixelPoint, end: PixelPoint, drawn: PixelRect)
    case gradient(start: PixelPoint, mask: PixelMask)
    case marquee(start: PixelPoint, hadSelection: Bool)
    case lasso
    case move(Lift, start: PixelPoint)
    case scale(Lift, SelectionHandle)
}

/// Drawing on the flat sheet.
extension PixelController {
    var ink: Ink {
        let effect: Ink.Effect = switch drawingTool {
        case .eraser: .erase
        case .dither: .dither(color, level: ditherLevel)
        case .lighten: .shade(PaletteSteps(editor.project.palette), lighter: true)
        case .darken: .shade(PaletteSteps(editor.project.palette), lighter: false)
        default: .color(color)
        }
        return Ink(effect: effect, locksAlpha: layer?.locksAlpha ?? false)
    }

    /// Whether the tool changes a pixel at all. The dither tool leaves gaps.
    func isInked(_ point: PixelPoint) -> Bool { drawingTool != .dither || isPicking || Ink.isDithered(point.x, point.y, level: ditherLevel) }

    func tip(pressure: Float = 1) -> BrushTip {
        let size = usesPressure ? max(1, Int((Float(brushSize) * pressure).rounded())) : brushSize
        return BrushTip(size: size, isRound: isRound)
    }

    /// Where a stroke that starts at a point may draw.
    func region(from point: PixelPoint) -> PixelRegion {
        guard let sheet else { return PixelRegion(area: PixelRect(x: 0, y: 0, width: 0, height: 0)) }
        if sheet.isUnwrapped { return textureRegion(from: point, on: sheet) }
        if let focus { return PixelRegion(area: sheet.workArea(ofTile: focus), mask: selection, wraps: isRepeating) }
        let area = staysInTile ? symmetry.widened(sheet.area(ofTile: sheet.tile(at: point))).intersection(sheet.bounds) : sheet.bounds
        return PixelRegion(area: area, mask: selection)
    }

    /// On a texture, only what a face shows can be drawn on. Everything beside that would be lost.
    private func textureRegion(from point: PixelPoint, on sheet: Sheet) -> PixelRegion {
        let looks = editor.textureLooks, project = editor.project
        let open = staysInTile ? looks.piece(at: point, of: sheet, in: project) : looks.shownPixels(of: sheet, in: project)
        guard let open, let mask = selection.map({ $0.intersection(open) }) ?? open else { return PixelRegion(area: PixelRect(x: 0, y: 0, width: 0, height: 0)) }
        return PixelRegion(area: mask.bounds, mask: mask)
    }

    func begin(at point: PixelPoint, pressure: Float = 1, isTap: Bool = false) {
        // Nobody can hit a pixel that moves, so the first touch only stops it.
        if playsPictures { return playsPictures = false }
        let tool = drawingTool
        // Colors that are being adjusted have to be kept or dropped first.
        guard adjustment == nil, let image = layer?.image, let sheet else { return }
        if tool.selects { return beginSelecting(at: point) }
        if tool == .glow { return beginGlowing(at: point, isTap: isTap) }
        guard checkLayer(layer) else { return }
        let region = region(from: point)
        if let place = region.place(point.x, point.y) {
            note(place, on: sheet)
            if layer?.locksAlpha == true, image[place.x, place.y].a == 0 {
                editor.notice = Editor.Notice(text: "Empty pixels are protected", symbol: "checkerboard.shield")
            }
        } else if selection != nil {
            editor.notice = Editor.Notice(text: "Outside the selection", symbol: "rectangle.dashed")
        }
        live = editor.project
        if tool.isFreehand {
            action = .freehand(PixelStroke(base: image, region: region, ink: ink, tip: tip(pressure: pressure), isThin: brushSize == 1, symmetry: symmetry))
            move(to: point, pressure: pressure)
        } else if let shape = tool.shape {
            action = .shape(shape, start: point, end: point, drawn: PixelRect(x: 0, y: 0, width: 0, height: 0))
            drawShape(to: point, isRegular: false)
        } else if tool == .gradient {
            guard let mask = PixelMask(connectedTo: point, of: image, in: region) else { return dropDrawing() }
            action = .gradient(start: point, mask: mask)
        } else {
            action = .fill
            fill(at: point)
        }
    }

    /// Continues to another pixel. A second finger makes shapes regular.
    func move(to point: PixelPoint, pressure: Float = 1, isRegular: Bool = false) {
        switch action {
        case .none: break
        case .freehand(var stroke):
            guard let place, stroke.last != point else { return }
            // With only one owner left, the stroke can grow without being copied first.
            action = .none
            stroke.tip = tip(pressure: pressure)
            stroke.add(point, to: &live!.sheets[place.sheet].layers[place.layer].image)
            action = .freehand(stroke)
        case .fill: fill(at: point)
        case .glow(let touch): moveGlowing(touch, to: point, pressure: pressure)
        case .shape: drawShape(to: point, isRegular: isRegular)
        case .gradient(let start, let mask): drawGradient(from: start, to: point, in: mask)
        case .marquee, .lasso, .move, .scale: continueSelecting(to: point, isRegular: isRegular)
        }
    }

    func end() {
        defer {
            action = .none
            dragLabel = nil
        }
        switch action {
        case .none: return
        case .marquee, .lasso, .move, .scale: endSelecting()
        case .glow(let touch): endGlowing(touch)
        default: if commit(), drawingTool.usesColor { noteUse(of: color) }
        }
    }

    func cancel() {
        if case .move(let lift, _) = action { selection = lift.selection }
        if case .scale(let lift, _) = action { selection = lift.selection }
        if adjustment == nil { dropDrawing() }
        endPicking(keeping: false)
    }

    // MARK: Fills

    private func fill(at point: PixelPoint) {
        guard let place else { return }
        let region = region(from: point), image = live?.sheets[place.sheet].layers[place.layer].image
        guard let image, let spot = region.place(point.x, point.y) else { return }
        let old = image[spot.x, spot.y], ink = ink
        guard ink.result(over: old, x: spot.x, y: spot.y) != old else { return }
        let mask = drawingTool == .replace ? PixelMask(old, of: image, in: region) : PixelMask(connectedTo: spot, of: image, in: region)
        if symmetry.isActive, drawingTool == .fill {
            for copy in symmetry.copies(of: spot).dropFirst() where mask?.contains(copy.x, copy.y) == false {
                paint(PixelMask(connectedTo: copy, of: image, in: region), ink)
            }
        }
        paint(mask, ink)
    }

    private func paint(_ mask: PixelMask?, _ ink: Ink) {
        guard let place, let mask else { return }
        live?.sheets[place.sheet].layers[place.layer].image.recolor(mask) { x, y, old in ink.result(over: old, x: x, y: y) }
    }

    // MARK: Shapes

    private func drawShape(to end: PixelPoint, isRegular: Bool) {
        guard case .shape(let shape, let start, _, let drawn) = action, let place, let base = layer?.image else { return }
        let end = isRegular ? PixelImage.regularEnd(of: shape, from: start, to: end) : end
        let points = PixelImage.outline(of: shape, from: start, to: end, filled: isShapeFilled)
        let tip = shape == .line || !isShapeFilled ? tip() : BrushTip()
        live!.sheets[place.sheet].layers[place.layer].image.restore(drawn, from: base)
        let area = live!.sheets[place.sheet].layers[place.layer].image.stamp(points, tip: tip, ink: ink, symmetry: symmetry, over: base, in: region(from: start))
        action = .shape(shape, start: start, end: end, drawn: area)
        let size = PixelRect(from: start, to: end)
        dragLabel = "\(size.width) × \(size.height)"
    }

    private func drawGradient(from start: PixelPoint, to end: PixelPoint, in mask: PixelMask) {
        guard let place, let base = layer?.image else { return }
        let blend = blend
        let dx = Double(end.x - start.x), dy = Double(end.y - start.y), length = max(dx * dx + dy * dy, 0.25)
        let isDithered = isGradientDithered, locksAlpha = layer?.locksAlpha ?? false
        live?.sheets[place.sheet].layers[place.layer].image.recolor(mask, over: base) { x, y, old in
            let value = (Double(x - start.x) * dx + Double(y - start.y) * dy) / length
            let color = blend.color(at: value, x: x, y: y, isDithered: isDithered)
            return Ink(effect: .color(color), locksAlpha: locksAlpha).result(over: old, x: x, y: y)
        }
    }

    // MARK: Outline

    /// Draws a line in the current color around everything in the selection or tile.
    func outlineShapes() {
        guard let edge = surroundings else { return }
        let color = color
        editImage(StepName("Outline", Symbols.outline)) { $0.recolor(edge) { _, _, _ in color } }
        noteUse(of: color)
    }

    /// Whether there is a shape with empty pixels around it. A tile that is painted from edge to edge has no room for an outline.
    var canOutline: Bool { surroundings != nil }

    /// The empty pixels right next to everything that is drawn in the edited area.
    private var surroundings: PixelMask? {
        guard let layer, !layer.locksAlpha, let area = editedArea else { return nil }
        let image = layer.image
        var region = region(from: PixelPoint(x: area.bounds.x, y: area.bounds.y))
        if let sheet, sheet.isUnwrapped {
            let shown = editor.textureLooks.shownPixels(of: sheet, in: editor.project)
            region = PixelRegion(area: area.bounds, mask: selection.map { selection in shown.flatMap(selection.intersection) } ?? shown)
        } else {
            region.mask = selection
            if focus == nil, selection == nil { region.area = area.bounds }
        }
        return PixelMask(aroundShapesOf: image, in: region)
    }

    /// What actions without a finger apply to: the selection, the tile in focus or the whole sheet.
    var editedArea: PixelMask? {
        guard let sheet else { return nil }
        if let selection { return selection.intersection(sheet.bounds) }
        return PixelMask(paintsOnModel ? sheet.bounds : focus.map(sheet.workArea(ofTile:)) ?? sheet.bounds)
    }
}
