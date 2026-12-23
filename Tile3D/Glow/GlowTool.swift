import Foundation

/// A touch with the glow tool on the flat sheet. As long as it stays on one pixel it is a tap, and lights everything that belongs together.
struct GlowTouch {
    let start: PixelPoint
    /// It began on something that shines, so it takes light away.
    let putsOut: Bool
    /// What a tap reaches, on every side of the mirror.
    let tapped: [PixelMask]
    /// The brush, and everything that it has covered since the finger moved.
    var stroke: PixelStroke?
    var covered: PixelImage
}

/// Letting pixels shine by themselves.
extension PixelController {
    private var glowLevel: UInt8 { UInt8((min(max(glowStrength, 0), 1) * 255).rounded()) }

    func glowInk(putsOut: Bool) -> Ink { Ink(effect: putsOut ? .erase : .set(.glow(glowLevel))) }

    /// Everything around a pixel that a tap lights, or puts out: what looks like one thing, or what shines already.
    private func glowMask(around point: PixelPoint, on sheet: Sheet, in region: PixelRegion, putsOut: Bool) -> PixelMask? {
        guard putsOut, let glow = sheet.glow?.image else { return PixelMask(connectedShadesOf: point, in: sheet.composite, region: region) }
        return PixelMask(connectedTo: point, inside: region, of: glow.bounds) { glow[$0, $1].a > 0 }
    }

    // MARK: On the flat sheet

    /// A finger that only taps sees the light at once. The Pencil may still begin a stroke, so its light waits until it moves or lifts.
    func beginGlowing(at point: PixelPoint, isTap: Bool) {
        guard let sheet else { return }
        guard let spot = region(from: point).place(point.x, point.y) else {
            if selection != nil { editor.notice = Editor.Notice(text: "Outside the Selection", symbol: "rectangle.dashed") }
            return
        }
        if lastTile != sheet.tile(at: spot) { lastTile = sheet.tile(at: spot) }
        let putsOut = sheet.glow(at: spot) > 0
        var masks: [PixelMask] = []
        for copy in symmetry.copies(of: spot) where !masks.contains(where: { $0.contains(copy.x, copy.y) }) {
            // Tiles are things of their own, even when they lie next to each other on the sheet.
            var region = region(from: copy)
            region.area = region.area.intersection(sheet.area(ofTile: sheet.tile(at: copy)))
            if let mask = glowMask(around: copy, on: sheet, in: region, putsOut: putsOut) { masks.append(mask) }
        }
        let touch = GlowTouch(start: point, putsOut: putsOut, tapped: masks, covered: PixelImage(width: sheet.width, height: sheet.height))
        action = .glow(touch)
        if isTap { showTap(touch) }
    }

    private func showTap(_ touch: GlowTouch) {
        guard let index = editor.project.sheetIndex(sheet?.id) else { return }
        if touch.tapped.isEmpty { editor.notice = Editor.Notice(text: "Empty Pixels Cannot Shine", symbol: "lightbulb.slash") }
        live = editor.project
        for mask in touch.tapped { live?.sheets[index].setGlow(touch.putsOut ? 0 : glowLevel, of: mask) }
    }

    /// The first step to another pixel turns a tap into a stroke of the brush.
    func moveGlowing(_ touch: GlowTouch, to point: PixelPoint, pressure: Float) {
        guard let sheet, let index = editor.project.sheetIndex(sheet.id), touch.stroke != nil || point != touch.start else { return }
        var touch = touch
        // With only one owner left, the picture can grow without being copied first.
        action = .none
        let before = touch.covered.revision
        if touch.stroke == nil {
            live = editor.project
            touch.stroke = PixelStroke(
                base: touch.covered, region: region(from: touch.start), ink: Ink(effect: .set(.white)), tip: tip(pressure: pressure), isThin: brushSize == 1, symmetry: symmetry)
            touch.stroke?.add(touch.start, to: &touch.covered)
        }
        touch.stroke?.tip = tip(pressure: pressure)
        touch.stroke?.add(point, to: &touch.covered)
        defer { action = .glow(touch) }
        guard let area = touch.covered.area(changedSince: before), !area.isEmpty else { return }
        let colors = sheet.composite, old = sheet.glow?.image, covered = touch.covered, light = touch.putsOut ? RGBA.clear : .glow(glowLevel), width = sheet.width
        live?.sheets[index].updateGlow { glow in
            glow.edit(in: area) { out in
                for y in area.y..<area.maxY {
                    for x in area.x..<area.maxX { out[y * width + x] = covered[x, y].a > 0 && colors[x, y].a > 0 ? light : old?[x, y] ?? .clear }
                }
            }
        }
    }

    func endGlowing(_ touch: GlowTouch) {
        if touch.stroke == nil, live == nil { showTap(touch) }
        let before = editor.project
        if commit() { noteGlow(since: before) }
    }

    // MARK: On the model

    /// Light belongs to no layer, so it can be painted even when the active one is locked. Every sheet gets a dark picture to begin with.
    func beginGlowing(on spot: SurfaceSpot, pressure: Float) {
        var project = editor.project
        for index in project.sheets.indices { project.sheets[index].updateGlow { _ in } }
        let pictures = project.sheets.compactMap { sheet in sheet.glow.map { (sheet.id, $0.id) } }
        surfaceStroke = SurfaceStroke(
            project, ink: glowInk(putsOut: (project.sheet(spot.sheet)?.glow(at: spot.at.pixel) ?? 0) > 0), tip: tip(pressure: pressure), isThin: brushSize == 1,
            pixelLayers: Dictionary(uniqueKeysWithValues: pictures), makesUnique: makesUnique)
    }

    /// The same as a tap on the flat sheet, in the tile that a face shows.
    func tapGlow(at spot: SurfaceSpot) {
        guard let stroke = surfaceStroke, stroke.marks[spot.face]?.contains(spot.at.pixel) != true, let face = stroke.start.face(spot.face),
              let sheet = stroke.start.sheet(face.sheet) else { return }
        let tiles = sheet.tiles(touching: face.pixelArea), size = sheet.tileSize
        let area = PixelRect(x: tiles.x * size, y: tiles.y * size, width: tiles.width * size, height: tiles.height * size)
        guard let mask = glowMask(around: spot.at.pixel, on: sheet, in: PixelRegion(area: area), putsOut: sheet.glow(at: spot.at.pixel) > 0) else { return }
        surfaceStroke?.paint(FacePixels(faces: [spot.face], points: [spot.face: mask.points]))
    }

    // MARK: Brightness

    /// Remembers what has been lit just now, because the slider changes that.
    func noteGlow(since before: Project) {
        lastGlow = editor.project.sheets.compactMap { sheet in
            guard let glow = sheet.glow?.image else { return nil }
            // Tiles of their own may have made the sheet longer, but never wider.
            let new = glow.pixels, old = before.sheet(sheet.id)?.glow?.image.pixels ?? []
            let bits = new.indices.map { new[$0].a > 0 && ($0 >= old.count || new[$0].a != old[$0].a) }
            return PixelMask(glow.bounds, bits: bits).map { (sheet.id, $0) }
        }
    }

    /// Whether something that was lit last still shines.
    private var canDim: Bool {
        lastGlow.contains { id, mask in editor.project.sheet(id)?.glow.map { glow in mask.points.contains { glow.image[$0.x, $0.y].a > 0 } } ?? false }
    }

    /// The whole way of the slider is one step to undo.
    func beginDimming() { if canDim { editor.beginChange() } }

    func endDimming() {
        let isSame = zip(editor.project.sheets, editor.projectBeforeChange.sheets).allSatisfy { $0.glow?.image.revision == $1.glow?.image.revision }
        if isSame { editor.cancelChange() } else { editor.endChange() }
    }

    /// Changes how bright the things are that were lit last, and everything that gets lit from now on.
    func dim(to strength: Float) {
        glowStrength = strength
        guard canDim else { return }
        let light = RGBA.glow(glowLevel)
        editor.change { project in
            for (id, mask) in lastGlow {
                guard let index = project.sheetIndex(id), project.sheets[index].glow != nil else { continue }
                project.sheets[index].updateGlow { $0.recolor(mask) { _, _, old in old.a > 0 ? light : old } }
            }
        }
        // Tiles of their own get the new brightness as well.
        guard var offer else { return }
        offer.stroke.ink = glowInk(putsOut: false)
        offer.key = editor.project.pictureKey
        self.offer = offer
    }
}
