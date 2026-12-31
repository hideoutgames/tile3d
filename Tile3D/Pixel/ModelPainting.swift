import UIKit
import simd

/// Where the finger is on the model.
struct ModelTouch {
    /// A touch that has not decided yet between painting and picking a color.
    var waiting: CanvasTouch?
    var holdTimer: Task<Void, Never>?
    /// The latest place of the finger, and where it and its reflections met the model.
    var location = CGPoint.zero
    var spots: [Int: SurfaceSpot] = [:]
    /// Every way from the finger to the other sides of the mirror, for the object that is being painted.
    var reflections: [Reflection] = []
    /// The finger moves the mirror instead of painting.
    var movesMirror = false
    /// The color below a finger that rested without moving.
    var pickedColor: RGBA?
}

/// The offer to undo what a stroke did to other faces, by giving the painted ones tiles of their own.
struct UniqueOffer {
    var stroke: SurfaceStroke
    /// Faces that changed along with the painted ones.
    var bystanders: [FaceID]
    /// The state of the model that the offer is about.
    var key: [AnyHashable]
}

/// The part of a sheet that a face shows.
nonisolated struct TileArea: Hashable {
    var sheet: UUID
    var area: PixelRect

    init(sheet: UUID, area: PixelRect) { (self.sheet, self.area) = (sheet, area) }
    init(_ face: Face) { self.init(sheet: face.sheet, area: face.pixelArea) }
}

/// Drawing right on the model.
extension PixelController {
    private static let holdDelay = Duration.milliseconds(180)

    // MARK: Touches

    func tap(_ touch: CanvasTouch) {
        if editor.mirror.grabbed(touch, isTap: true) != nil { return editor.mirror.showsPanel = true }
        if isPicking {
            pickOnModel(touch)
            return endPicking(keeping: true)
        }
        if tool == .move, !touch.isPencil { return pickTile(touch) }
        startPainting(touch, isTap: true)
        endStroke()
    }

    /// A finger on the model paints, and one next to it turns the view. With the move tool it always turns the view.
    func canGrab(_ touch: CanvasTouch) -> Bool {
        if editor.mirror.grabbed(touch) != nil { return true }
        guard tool != .move || isPicking else { return false }
        updateSurface()
        return surface.spot(touch.ray) != nil || isPicking && editor.references.loupe(touch) != nil
    }

    /// Gets everything ready that can be seen, and leaves out what is hidden.
    func updateSurface() {
        let isolation = editor.isolation!
        surface.update(isolation.visible(editor.project, keepsLayersWhole: true)) { isolation.hiddenTiles(of: $0.id, $0.mesh) }
    }

    var editsOnlyWhereGrabbed: Bool { true }
    var turnsWithTwoFingers: Bool { true }
    /// The view compass makes room for the sheet in the corner.
    var trailingInset: CGFloat { PixelStage.cornerSize.width + 12 }
    var bottomInset: CGFloat { isNarrow ? PixelStage.barHeight * (offer == nil ? 1 : 2) : 0 }

    /// Points out the tile below the finger on the small sheet, without changing anything.
    private func pickTile(_ touch: CanvasTouch) {
        updateSurface()
        guard let spot = surface.spot(touch.ray) else { return }
        if editor.activeSheet?.id != spot.sheet { editor.activeSheetID = spot.sheet }
        noteTile(of: spot)
    }

    /// Marks the tile on the small sheet. A stroke may run on to other sheets, which do not show there.
    private func noteTile(of spot: SurfaceSpot) {
        guard let sheet, spot.sheet == sheet.id else { return }
        if sheet.isUnwrapped {
            if spot.face != lastFace { lastFace = spot.face }
            return
        }
        let tile = sheet.tile(at: surfaceStroke?.place(of: spot) ?? spot.at.pixel)
        if tile != lastTile { lastTile = tile }
    }

    func beginStroke(_ touch: CanvasTouch) {
        if let axis = editor.mirror.grabbed(touch) {
            modelTouch = ModelTouch(movesMirror: true)
            return editor.mirror.begin(axis, touch)
        }
        if editor.references.canPick(touch) { isPicking = true }
        if isPicking { return pickOnModel(touch) }
        modelTouch = ModelTouch(waiting: touch)
        guard !touch.isPencil else { return hasPencil = true }
        // Nobody needs a color to light a lamp.
        guard drawingTool != .glow else { return }
        modelTouch.holdTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, modelTouch.waiting != nil else { return }
            modelTouch.waiting = nil
            isPicking = true
            pickOnModel(touch)
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
        if modelTouch.movesMirror { return dragLabel = editor.mirror.move(touch) ?? dragLabel }
        if isPicking { return pickOnModel(touch) }
        if let start = modelTouch.waiting { startPainting(start) }
        // A stroke that began next to the model starts as soon as it gets there.
        guard surfaceStroke != nil else { return startPainting(touch) }
        if !drawingTool.isFreehand { return fillOnModel(touch) }
        surfaceStroke?.tip = tip(pressure: touch.pressure)
        let start = modelTouch.location
        for hand in hands {
            let path = surface.path(from: (start, modelTouch.spots[hand]), to: touch.location) { find($0, touch, hand: hand) }
            surfaceStroke?.add(path, on: surface, hand: hand)
            if let last = path.last { modelTouch.spots[hand] = last }
        }
        modelTouch.location = touch.location
        if let spot = modelTouch.spots[0] { noteTile(of: spot) }
    }

    func endStroke() {
        modelTouch.holdTimer?.cancel()
        if endMovingMirror() { return editor.mirror.end() }
        if isPicking { return endPicking(keeping: true) }
        if let start = modelTouch.waiting { startPainting(start, isTap: true) }
        guard let stroke = surfaceStroke else { return }
        let before = editor.project, isNew = commit()
        guard isNew else { return }
        if drawingTool.usesColor { noteUse(of: color) }
        if drawingTool == .glow { noteGlow(since: before) }
        if !makesUnique { offerUniqueTiles(after: stroke) }
    }

    private func endMovingMirror() -> Bool {
        guard modelTouch.movesMirror else { return false }
        modelTouch.movesMirror = false
        dragLabel = nil
        return true
    }

    func cancelStroke() {
        modelTouch.holdTimer?.cancel()
        if endMovingMirror() { return editor.mirror.cancel() }
        modelTouch = ModelTouch(pickedColor: loupe?.color)
        dropDrawing()
        endPicking(keeping: false)
    }

    /// Resting a finger on the model picks the color below it instead of showing a menu. A shorter rest is just a slow tap.
    func menu(_ touch: CanvasTouch) -> UIMenu? {
        if let picked = modelTouch.pickedColor { choose(picked) } else { tap(touch) }
        modelTouch.pickedColor = nil
        return nil
    }

    // MARK: Painting

    /// One hand for the finger, and one more for every other side of the mirror.
    private var hands: Range<Int> { 0..<modelTouch.reflections.count + 1 }

    /// Every object has a mirror of its own, so this has to know which one the finger is on.
    private func reflections(at spot: SurfaceSpot?) -> [Reflection] {
        guard editor.mirror.isOn, let object = spot.flatMap({ editor.project.object(ofLayer: $0.layer) }) else { return [] }
        return editor.mirror.mirror(of: object).reflections
    }

    private func find(_ point: CGPoint, _ touch: CanvasTouch, hand: Int) -> SurfaceSpot? {
        let ray = touch.camera.ray(through: point, in: touch.size)
        return hand == 0 ? surface.spot(ray) : surface.reflection(ray, modelTouch.reflections[hand - 1])
    }

    private func startPainting(_ touch: CanvasTouch, isTap: Bool = false) {
        modelTouch.holdTimer?.cancel()
        modelTouch.waiting = nil
        offer = nil
        hovered = [:]
        updateSurface()
        guard adjustment == nil, let spot = surface.spot(touch.ray) else { return }
        if editor.activeSheet?.id != spot.sheet { editor.activeSheetID = spot.sheet }
        guard drawingTool == .glow || checkLayer(layer), !makesUnique || editor.canEditTiles(of: [spot.layer]) else { return }
        modelTouch.reflections = reflections(at: spot)
        // The mirror that shows is the one of the object that is being painted.
        if editor.mirror.isOn, let object = editor.project.object(ofLayer: spot.layer) { editor.activate(object.id) }
        if drawingTool == .glow {
            beginGlowing(on: spot, pressure: touch.pressure, isTap: isTap)
            noteTile(of: spot)
            if isTap { return hands.forEach { if let spot = find(touch.location, touch, hand: $0) { tapGlow(at: spot) } } }
        } else {
            let project = editor.project
            let layers = project.sheets.compactMap { sheet in
                sheet.drawingLayer(sheet.id == spot.sheet ? activeLayerID : nil).flatMap { $0.isVisible && !$0.isLocked ? (sheet.id, $0.id) : nil }
            }
            surfaceStroke = SurfaceStroke(
                project, ink: ink, tip: tip(pressure: touch.pressure), isThin: brushSize == 1, detail: knownDetail,
                pixelLayers: Dictionary(uniqueKeysWithValues: layers), makesUnique: makesUnique)
        }
        if !drawingTool.isFreehand { return fillOnModel(touch) }
        modelTouch.location = touch.location
        for hand in hands {
            modelTouch.spots[hand] = find(touch.location, touch, hand: hand)
            surfaceStroke?.add([modelTouch.spots[hand]], on: surface, hand: hand)
        }
        noteTile(of: spot)
    }

    /// Fills the connected pixels of the face below the finger.
    private func fillOnModel(_ touch: CanvasTouch) {
        for hand in hands {
            guard let spot = find(touch.location, touch, hand: hand), let stroke = surfaceStroke,
                  stroke.marks[spot.face]?.contains(spot.at.pixel) != true,
                  let face = stroke.start.face(spot.face), let sheet = stroke.start.sheet(face.sheet),
                  let image = sheet.layerIndex(stroke.pixelLayers[sheet.id]).map({ sheet.layers[$0].image }) else { continue }
            if sheet.isUnwrapped {
                fillTexture(at: spot, of: image)
                continue
            }
            let region = PixelRegion(area: face.pixelArea), pixel = spot.at.pixel
            let mask = drawingTool == .replace ? PixelMask(image[pixel.x, pixel.y], of: image, in: region) : PixelMask(connectedTo: pixel, of: image, in: region)
            guard let mask else { continue }
            surfaceStroke?.paint(FacePixels(faces: [spot.face], points: [spot.face: mask.points.filter(face.shows)]), onAllPictures: false)
            fillOtherPictures(at: pixel, of: spot.face, showing: face, sheet: sheet, image: image)
        }
    }

    /// On a texture, a color runs on from face to face, up to the next edge of the model. Replacing a color does that on the whole layer.
    private func fillTexture(at spot: SurfaceSpot, of image: PixelImage) {
        guard let stroke = surfaceStroke, let tree = surface.trees[spot.layer] else { return }
        // A finger that moves on may still be inside of what it has filled.
        guard !stroke.marks.contains(where: { $1.contains(spot.at.pixel) && stroke.start.face($0)?.sheet == spot.sheet }) else { return }
        let color = image[spot.at.pixel.x, spot.at.pixel.y]
        let points = drawingTool == .replace ? tree.mesh.pixels(on: spot.sheet, of: image) { $0 == color } : tree.side(around: spot.at, in: image)
        surfaceStroke?.paint(FacePixels(faces: [spot.face], points: [spot.face: points]))
    }

    /// The same color may lie somewhere else in the other pictures of a moving tile.
    private func fillOtherPictures(at pixel: PixelPoint, of id: FaceID, showing face: Face, sheet: Sheet, image: PixelImage) {
        guard let tile = sheet.moving.first(where: { $0.motion == nil && $0.area.contains(pixel.x, pixel.y) }) else { return }
        for (index, way) in tile.ways.enumerated() {
            let place = pixel.moved(by: way), region = PixelRegion(area: face.pixelArea.moved(x: way.x, y: way.y))
            guard image[place.x, place.y] == image[pixel.x, pixel.y],
                  let mask = drawingTool == .replace ? PixelMask(image[place.x, place.y], of: image, in: region) : PixelMask(connectedTo: place, of: image, in: region) else { continue }
            surfaceStroke?.paint(mask.points.filter { face.shows($0.moved(by: PixelPoint(x: -way.x, y: -way.y))) }, onPicture: index + 1, of: id)
        }
    }

    private func pickOnModel(_ touch: CanvasTouch) {
        updateSurface()
        guard let spot = surface.spot(touch.ray) else { return loupe = editor.references.loupe(touch) }
        pick(at: spot.at.pixel, sheet: spot.sheet, location: touch.location)
    }

    // MARK: Unique tiles

    /// An offer that is passed over twice for the same tile does not come back for it.
    private static let patience = 2

    private func offerUniqueTiles(after stroke: SurfaceStroke) {
        let bystanders = stroke.bystanders(limit: 400)
        guard !bystanders.isEmpty else { return }
        // A texture as a whole is what copies have in common.
        let tiles = Set(stroke.marks.keys.compactMap { stroke.start.face($0) }.map { face in
            stroke.start.sheet(face.sheet).flatMap { $0.isUnwrapped ? TileArea(sheet: $0.id, area: $0.bounds) : nil } ?? TileArea(face)
        })
        guard tiles.contains(where: { passedOffers[$0, default: 0] < Self.patience }) else { return }
        for tile in tiles { passedOffers[tile, default: 0] += 1 }
        offer = UniqueOffer(stroke: stroke, bystanders: bystanders, key: editor.project.pictureKey)
    }

    /// Repeats the last stroke on tiles that only the painted faces show, and gives all others their old look back.
    func acceptOffer() {
        guard let offer, editor.canEditTiles(of: Set(offer.stroke.marks.keys.map(\.layer)), then: { (self.offer = offer, self.acceptOffer()).1 }) else { return }
        self.offer = nil
        guard offer.key == editor.project.pictureKey else { return }
        for face in offer.stroke.marks.keys {
            if let tile = offer.stroke.start.face(face).map(TileArea.init) { passedOffers[tile] = nil }
        }
        let before = editor.project
        editor.change(tool.stepName) { $0.takePictures(from: offer.stroke.withUniqueTiles()) }
        if drawingTool == .glow { noteGlow(since: before) }
    }

    // MARK: Hovering

    func hover(_ touch: CanvasTouch?) {
        guard let touch, surfaceStroke == nil, loupe == nil, tool != .move || hasPencil || isPicking else {
            if !hovered.isEmpty { hovered = [:] }
            return
        }
        let result = footprint(at: touch.location, of: touch)
        if result != hovered { hovered = result }
    }

    /// The pixels that a touch would change, on all faces that the brush reaches.
    private func footprint(at point: CGPoint, of touch: CanvasTouch) -> [FaceID: [PixelPoint]] {
        updateSurface()
        var result: [FaceID: [PixelPoint]] = [:]
        modelTouch.reflections = reflections(at: surface.spot(touch.camera.ray(through: point, in: touch.size)))
        for hand in hands {
            guard let spot = find(point, touch, hand: hand), let tree = surface.trees[spot.layer] else { continue }
            let tip = drawingTool.isFreehand && !isPicking ? BrushTip(size: brushSize(on: spot.sheet), isRound: isRound) : BrushTip()
            for found in tree.pixels(under: tip, at: spot.at) where isInked(found.pixel) { result[FaceID(layer: spot.layer, face: found.face), default: []].append(found.pixel) }
        }
        return result
    }

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        editor.mirror.draw(into: &frame, size: size, isBusy: surfaceStroke != nil, strength: 0.35)
        let isolation = editor.isolation!, shown = Dictionary(uniqueKeysWithValues: isolation.visible(shownProject, keepsLayersWhole: true).shownLayers.map { ($0.layer.id, $0.layer.mesh) })
        for id in offer?.bystanders ?? [] {
            guard let mesh = shown[id.layer], case let isHidden = isolation.hiddenTiles(of: id.layer, mesh), isHidden.isEmpty || !isHidden[id.face] else { continue }
            frame.overlay.outline(mesh.positions(of: id.face), frame.colors.selection.opacity(0.85), width: 2)
        }
        let fill: SIMD4<Float>? = drawingTool.usesColor && !isPicking ? SIMD4(Float(color.r), Float(color.g), Float(color.b), 255) / 255 : nil
        var border: [(face: FaceID, a: SIMD3<Float>, b: SIMD3<Float>)] = []
        // While its size changes, the brush shows in the middle of the view.
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        for (id, pixels) in isSizing ? footprint(at: middle, of: CanvasTouch(location: middle, size: size, camera: frame.camera)) : hovered {
            guard let mesh = shown[id.layer] else { continue }
            let all = Set(pixels)
            for pixel in pixels {
                guard let corners = mesh.corners(of: pixel, on: id.face) else { continue }
                if let fill { frame.overlay.fill(corners, fill) }
                // Only the sides around all pixels together.
                for (side, way) in [(0, -1), (1, 0), (0, 1), (-1, 0)].enumerated() where !all.contains(PixelPoint(x: pixel.x + way.0, y: pixel.y + way.1)) {
                    border.append((id, corners[side], corners[(side + 1) % 4]))
                }
            }
        }
        // Nothing separates two faces where the brush continues from one to the other.
        border = border.filter { side in
            !border.contains { $0.face != side.face && distance($0.a + $0.b, side.a + side.b) < 0.1 * distance(side.a, side.b) }
        }
        // The light line shows on dark tiles, and the dark one around it on light tiles.
        for side in border { frame.overlay.line(side.a, side.b, SIMD4(0, 0, 0, 0.5), width: 3.5) }
        for side in border { frame.overlay.line(side.a, side.b, .white, width: 1.5) }
    }
}

private nonisolated extension Project {
    /// Takes over the pictures and the shape, and leaves names and settings alone.
    mutating func takePictures(from other: Project) {
        for object in objects.indices {
            for layer in objects[object].layers.indices {
                guard let place = other.place(ofLayer: objects[object].layers[layer].id) else { continue }
                let new = other.objects[place.object].layers[place.layer]
                (objects[object].layers[layer].mesh, objects[object].layers[layer].texture) = (new.mesh, new.texture)
            }
        }
        // A copy may have got a texture of its own.
        for sheet in other.sheets where self.sheet(sheet.id) == nil { sheets.append(sheet) }
        for index in sheets.indices {
            guard let sheet = other.sheet(sheets[index].id) else { continue }
            (sheets[index].width, sheets[index].height) = (sheet.width, sheet.height)
            (sheets[index].moving, sheets[index].ownHeight) = (sheet.moving, sheet.ownHeight)
            sheets[index].updateBitmaps { layer in
                if let old = sheet.bitmaps.first(where: { $0.id == layer.id }) { layer.image = old.image }
            }
            sheets[index].glow = sheet.glow
            sheets[index].dropLostGlow()
        }
    }
}

nonisolated extension Project {
    /// Changes whenever a tile or the shape of the model changes.
    var pictureKey: [AnyHashable] {
        allLayers.flatMap { [AnyHashable($0.id), AnyHashable($0.mesh.revision)] } + sheets.flatMap(\.contentKey) + sheets.compactMap { $0.glow?.image.revision }
    }
}
