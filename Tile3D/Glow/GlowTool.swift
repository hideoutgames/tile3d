import Foundation

/// What the glow tool does with whatever it touches.
enum GlowEffect {
    case light
    /// Something that shines gets the motion that was chosen, if it has another one.
    case animate
    case putOut
}

/// A touch with the glow tool on the flat sheet. As long as it stays on one pixel it is a tap, and lights everything that belongs together.
struct GlowTouch {
    let start: PixelPoint
    /// Depends on what it began on.
    let effect: GlowEffect
    /// What a tap reaches, on every side of the mirror.
    let tapped: [PixelMask]
    /// The brush, and everything that it has covered since the finger moved.
    var stroke: PixelStroke?
    var covered: PixelImage
}

/// Letting pixels shine by themselves.
extension PixelController {
    var glowLevel: UInt8 { UInt8((min(max(glowStrength, 0), 1) * 255).rounded()) }

    func glowInk(_ effect: GlowEffect) -> Ink {
        switch effect {
        case .light: Ink(effect: .set(.glow(glowLevel, glowMotion)))
        case .animate: Ink(effect: .animate(glowMotion))
        case .putOut: Ink(effect: .erase)
        }
    }

    /// What a touch does that begins on a pixel. A second one on the same light puts it out.
    func glowEffect(at point: PixelPoint, on sheet: Sheet) -> GlowEffect {
        guard let light = sheet.glow?.image[point.x, point.y], light.a > 0 else { return .light }
        return light.lightMotion == glowMotion ? .putOut : .animate
    }

    /// Everything around a pixel that a tap reaches: what looks like one thing, or what shines already.
    ///
    /// Tiles are things of their own, even when they lie next to each other on the sheet. Something that moves gives off light in all of
    /// its pictures, because it would flicker otherwise. The first mask is the one with the pixel.
    func glowMasks(around point: PixelPoint, on sheet: Sheet, in region: PixelRegion) -> [PixelMask] {
        let image = sheet.composite, glow = sheet.glow?.image, own = sheet.isUnwrapped ? sheet.bounds : sheet.workArea(ofTile: sheet.tile(at: point))
        let isLit = sheet.glow(at: point) > 0
        func shines(_ x: Int, _ y: Int) -> Bool { (glow?[x, y].a ?? 0) > 0 }
        func mask(around point: PixelPoint, in region: PixelRegion) -> PixelMask? {
            isLit ? PixelMask(connectedTo: [point], inside: region, of: image.bounds, where: shines) : PixelMask(connectedShadesOf: point, in: image, region: region)
        }
        /// Parts that have come off, such as sparks, belong to the rest of something that moves.
        func whole(_ thing: PixelMask, in area: PixelRect, like start: PixelPoint) -> PixelMask? {
            let found = thing.found(in: area, of: image, like: image[start.x, start.y])
            return isLit ? found.flatMap { PixelMask(connectedTo: $0.points, inside: PixelRegion(area: area), of: image.bounds, where: shines) } : found
        }
        var region = region
        region.area = region.area.intersection(own)
        // A selection means exactly what is in it. Only the pictures of a ready made motion still follow their tile.
        guard let (index, frame) = sheet.picture(at: own), case let tile = sheet.moving[index], region.mask == nil || frame == 0 && tile.motion != nil else {
            return mask(around: point, in: region).map { [$0] } ?? []
        }

        if tile.motion != nil {
            // These pictures take their light from the tile itself, so a tap on any of them counts there.
            let sources = sheet.sources(of: tile), place = (point.y - own.y) * tile.width + point.x - own.x
            func origin(_ source: Int) -> PixelPoint { PixelPoint(x: tile.area.x + source % tile.width, y: tile.area.y + source / tile.width) }
            region.area = tile.area
            guard frame < sources.count, sources[frame][place] >= 0, case let start = origin(sources[frame][place]), let thing = mask(around: start, in: region),
                  let light = region.mask == nil ? whole(thing, in: tile.area, like: start) : thing else { return [] }
            var masks = zip(tile.areas, sources).compactMap { area, sources in
                PixelMask(area, bits: sources.map { source in source >= 0 && light.contains(origin(source).x, origin(source).y) })
            }
            if let first = masks.firstIndex(where: { $0.contains(point.x, point.y) }) { masks.swapAt(0, first) }
            return masks
        }
        guard let thing = mask(around: point, in: region) else { return [] }
        return ([own] + tile.areas.filter { $0 != own }).compactMap { whole(thing, in: $0, like: point) }
    }

    // MARK: On the flat sheet

    /// A finger that only taps sees the light at once. The Pencil may still begin a stroke, so its light waits until it moves or lifts.
    func beginGlowing(at point: PixelPoint, isTap: Bool) {
        guard let sheet else { return }
        guard let spot = region(from: point).place(point.x, point.y) else {
            if selection != nil { editor.notice = Editor.Notice(text: "Outside the selection", symbol: "rectangle.dashed") }
            return
        }
        note(spot, on: sheet)
        var masks: [PixelMask] = []
        for copy in symmetry.copies(of: spot) where !masks.contains(where: { $0.contains(copy.x, copy.y) }) {
            masks += glowMasks(around: copy, on: sheet, in: region(from: copy))
        }
        let touch = GlowTouch(start: point, effect: glowEffect(at: spot, on: sheet), tapped: masks, covered: PixelImage(width: sheet.width, height: sheet.height))
        action = .glow(touch)
        if isTap { showTap(touch) }
    }

    private func showTap(_ touch: GlowTouch) {
        guard let index = editor.project.sheetIndex(sheet?.id) else { return }
        if touch.tapped.isEmpty { editor.notice = Editor.Notice(text: "Empty pixels can’t glow", symbol: "lightbulb.slash") }
        live = editor.project
        for mask in touch.tapped { apply(touch.effect, to: mask, on: &live!.sheets[index]) }
    }

    /// What a tap does with everything that it reaches.
    func apply(_ effect: GlowEffect, to mask: PixelMask, on sheet: inout Sheet) {
        guard sheet.glow != nil || effect == .light else { return }
        let ink = glowInk(effect)
        sheet.updateGlow { $0.recolor(mask) { x, y, old in ink.result(over: old, x: x, y: y) } }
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
        let colors = sheet.composite, old = sheet.glow?.image, covered = touch.covered, width = sheet.width
        // Whoever draws a line over light that moves in another way draws new light.
        let light = touch.effect == .putOut ? RGBA.clear : .glow(glowLevel, glowMotion)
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
    func beginGlowing(on spot: SurfaceSpot, pressure: Float, isTap: Bool) {
        var project = editor.project
        for index in project.sheets.indices { project.sheets[index].updateGlow { _ in } }
        let pictures = project.sheets.compactMap { sheet in sheet.glow.map { (sheet.id, $0.id) } }
        let effect = project.sheet(spot.sheet).map { glowEffect(at: spot.at.pixel, on: $0) } ?? .light
        surfaceStroke = SurfaceStroke(
            project, ink: glowInk(effect == .animate && !isTap ? .light : effect), tip: tip(pressure: pressure), isThin: brushSize == 1, detail: knownDetail,
            pixelLayers: Dictionary(uniqueKeysWithValues: pictures), makesUnique: makesUnique)
    }

    /// The same as a tap on the flat sheet, in the tile that a face shows.
    func tapGlow(at spot: SurfaceSpot) {
        guard let stroke = surfaceStroke, stroke.marks[spot.face]?.contains(spot.at.pixel) != true, let face = stroke.start.face(spot.face),
              let sheet = stroke.start.sheet(face.sheet) else { return }
        let pixel = spot.at.pixel
        // The pieces of a texture are things of their own as well.
        let piece = sheet.isUnwrapped ? editor.textureLooks.piece(at: pixel, of: sheet, in: stroke.start) : nil
        let masks = glowMasks(around: pixel, on: sheet, in: PixelRegion(area: sheet.bounds, mask: piece))
        guard let mask = masks.first else { return }
        surfaceStroke?.paint(FacePixels(faces: [spot.face], points: [spot.face: mask.points]), onAllPictures: false)
        for other in masks.dropFirst() {
            guard let place = sheet.picture(at: other.bounds) else { continue }
            surfaceStroke?.paint(other.points, onPicture: place.frame, of: spot.face)
        }
    }

    // MARK: Brightness

    /// Remembers what has been lit just now, because the slider changes that.
    func noteGlow(since before: Project) {
        lastGlow = editor.project.sheets.compactMap { sheet in
            guard let glow = sheet.glow?.image else { return nil }
            // Tiles of their own may have made the sheet longer, but never wider.
            let new = glow.pixels, old = before.sheet(sheet.id)?.glow?.image.pixels ?? []
            let bits = new.indices.map { new[$0].a > 0 && ($0 >= old.count || new[$0] != old[$0]) }
            return PixelMask(glow.bounds, bits: bits).map { (sheet.id, $0) }
        }
    }

    /// Whether something that was lit last still shines.
    private var canDim: Bool {
        lastGlow.contains { id, mask in
            guard let glow = editor.project.sheet(id)?.glow?.image else { return false }
            let area = mask.bounds
            return (area.y..<area.maxY).contains { y in (area.x..<area.maxX).contains { mask.contains($0, y) && glow[$0, y].a > 0 } }
        }
    }

    /// The whole way of the slider is one step to undo.
    func beginDimming() { if canDim { editor.beginChange(.glow) } }

    func endDimming() {
        let isSame = zip(editor.project.sheets, editor.projectBeforeChange.sheets).allSatisfy { $0.glow?.image.revision == $1.glow?.image.revision }
        if isSame { editor.cancelChange() } else { editor.endChange() }
    }

    /// Changes how bright the things are that were lit last, and everything that gets lit from now on.
    func dim(to strength: Float) {
        glowStrength = strength
        let level = glowLevel
        relight { .glow(level, $0.lightMotion) }
    }

    /// The same for how they move. Whoever has not lit anything yet can give the motion to any light.
    func moveLight(_ motion: LightMotion?) {
        guard motion != glowMotion else { return }
        glowMotion = motion
        guard canDim else { return editor.notice = Editor.Notice(text: motion == nil ? "Tap a light to keep it steady" : "Tap a light to let it move", symbol: LightMotion.symbol) }
        relight { .glow($0.a, motion) }
    }

    private func relight(_ change: (RGBA) -> RGBA) {
        guard canDim else { return }
        editor.change(.glow) { project in
            for (id, mask) in lastGlow {
                guard let index = project.sheetIndex(id), project.sheets[index].glow != nil else { continue }
                project.sheets[index].updateGlow { $0.recolor(mask) { _, _, old in old.a > 0 ? change(old) : old } }
            }
        }
        // Tiles of their own get the same light as well.
        guard var offer else { return }
        offer.stroke.ink = glowInk(.light)
        offer.key = editor.project.pictureKey
        self.offer = offer
    }
}
