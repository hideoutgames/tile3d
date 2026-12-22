import UIKit
import simd

/// Where the finger is on the model.
struct ModelTouch {
    /// A touch that has not decided yet between painting and picking a color.
    var waiting: CanvasTouch?
    var holdTimer: Task<Void, Never>?
    /// The latest place of the finger, and of its reflection.
    var location = CGPoint.zero
    var spots: [SurfaceSpot?] = [nil, nil]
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

    init(_ face: Face) { (sheet, area) = (face.sheet, face.pixelArea) }
}

/// Drawing right on the model.
extension PixelController {
    private static let holdDelay = Duration.milliseconds(180)

    // MARK: Touches

    func tap(_ touch: CanvasTouch) {
        if isPicking {
            pickOnModel(touch)
            return endPicking(keeping: true)
        }
        if tool == .move, !touch.isPencil { return pickTile(touch) }
        startPainting(touch)
        endStroke()
    }

    /// A finger on the model paints, and one next to it turns the view. With the move tool it always turns the view.
    func canGrab(_ touch: CanvasTouch) -> Bool {
        guard tool != .move || isPicking else { return false }
        surface.update(editor.project)
        return surface.spot(touch.ray) != nil
    }

    var editsOnlyWhereGrabbed: Bool { true }
    var turnsWithTwoFingers: Bool { true }
    /// The view compass makes room for the sheet in the corner.
    var trailingInset: CGFloat { PixelStage.cornerSize.width + 12 }
    var bottomInset: CGFloat { isNarrow ? PixelStage.barHeight : 0 }

    /// Points out the tile below the finger on the small sheet, without changing anything.
    private func pickTile(_ touch: CanvasTouch) {
        surface.update(editor.project)
        guard let spot = surface.spot(touch.ray) else { return }
        if editor.activeSheet?.id != spot.sheet { editor.activeSheetID = spot.sheet }
        noteTile(at: spot.at.pixel)
    }

    private func noteTile(at pixel: PixelPoint) {
        guard let tile = sheet?.tile(at: pixel), tile != lastTile else { return }
        lastTile = tile
    }

    func beginStroke(_ touch: CanvasTouch) {
        if isPicking { return pickOnModel(touch) }
        modelTouch = ModelTouch(waiting: touch)
        guard !touch.isPencil else { return hasPencil = true }
        modelTouch.holdTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, modelTouch.waiting != nil else { return }
            modelTouch.waiting = nil
            isPicking = true
            pickOnModel(touch)
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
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
        if let spot = modelTouch.spots[0], let pixel = surfaceStroke?.place(of: spot) { noteTile(at: pixel) }
    }

    func endStroke() {
        modelTouch.holdTimer?.cancel()
        if isPicking { return endPicking(keeping: true) }
        if let start = modelTouch.waiting { startPainting(start) }
        guard let stroke = surfaceStroke else { return }
        let isNew = commit()
        guard isNew else { return }
        if drawingTool.usesColor { noteUse(of: color) }
        if !makesUnique { offerUniqueTiles(after: stroke) }
    }

    func cancelStroke() {
        modelTouch.holdTimer?.cancel()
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

    /// One hand, or two when everything is repeated on the other side of the model.
    private var hands: Range<Int> { 0..<(mirrorsHorizontally ? 2 : 1) }

    private func find(_ point: CGPoint, _ touch: CanvasTouch, hand: Int) -> SurfaceSpot? {
        let ray = touch.camera.ray(through: point, in: touch.size)
        return hand == 0 ? surface.spot(ray) : surface.reflection(ray)
    }

    private func startPainting(_ touch: CanvasTouch) {
        modelTouch.holdTimer?.cancel()
        modelTouch.waiting = nil
        offer = nil
        hovered = [:]
        surface.update(editor.project)
        guard adjustment == nil, let spot = surface.spot(touch.ray) else { return }
        if editor.activeSheet?.id != spot.sheet { editor.activeSheetID = spot.sheet }
        guard checkLayer(layer) else { return }
        let project = editor.project
        let layers = project.sheets.compactMap { sheet in
            sheet.drawingLayer(sheet.id == spot.sheet ? activeLayerID : nil).flatMap { $0.isVisible && !$0.isLocked ? (sheet.id, $0.id) : nil }
        }
        surfaceStroke = SurfaceStroke(
            project, ink: ink, tip: tip(pressure: touch.pressure), isThin: brushSize == 1,
            pixelLayers: Dictionary(uniqueKeysWithValues: layers), makesUnique: makesUnique)
        if !drawingTool.isFreehand { return fillOnModel(touch) }
        modelTouch.location = touch.location
        for hand in hands {
            modelTouch.spots[hand] = find(touch.location, touch, hand: hand)
            surfaceStroke?.add([modelTouch.spots[hand]], on: surface, hand: hand)
        }
        if let pixel = surfaceStroke?.place(of: spot) { noteTile(at: pixel) }
    }

    /// Fills the connected pixels of the face below the finger.
    private func fillOnModel(_ touch: CanvasTouch) {
        for hand in hands {
            guard let spot = find(touch.location, touch, hand: hand), let stroke = surfaceStroke,
                  stroke.marks[spot.face]?.contains(spot.at.pixel) != true,
                  let face = stroke.start.face(spot.face), let sheet = stroke.start.sheet(face.sheet),
                  let image = sheet.layerIndex(stroke.pixelLayers[sheet.id]).map({ sheet.layers[$0].image }) else { continue }
            let region = PixelRegion(area: face.pixelArea), pixel = spot.at.pixel
            let mask = drawingTool == .replace ? PixelMask(image[pixel.x, pixel.y], of: image, in: region) : PixelMask(connectedTo: pixel, of: image, in: region)
            guard let mask else { continue }
            surfaceStroke?.paint(FacePixels(faces: [spot.face], points: [spot.face: mask.points.filter(face.shows)]))
        }
    }

    private func pickOnModel(_ touch: CanvasTouch) {
        surface.update(editor.project)
        guard let spot = surface.spot(touch.ray) else { return loupe = nil }
        pick(at: spot.at.pixel, sheet: spot.sheet, location: touch.location)
    }

    // MARK: Unique tiles

    /// An offer that is passed over twice for the same tile does not come back for it.
    private static let patience = 2

    private func offerUniqueTiles(after stroke: SurfaceStroke) {
        let bystanders = stroke.bystanders(limit: 400)
        guard !bystanders.isEmpty else { return }
        let tiles = Set(stroke.marks.keys.compactMap { stroke.start.face($0).map(TileArea.init) })
        guard tiles.contains(where: { passedOffers[$0, default: 0] < Self.patience }) else { return }
        for tile in tiles { passedOffers[tile, default: 0] += 1 }
        offer = UniqueOffer(stroke: stroke, bystanders: bystanders, key: editor.project.pictureKey)
    }

    /// Repeats the last stroke on tiles that only the painted faces show, and gives all others their old look back.
    func acceptOffer() {
        guard let offer else { return }
        self.offer = nil
        guard offer.key == editor.project.pictureKey else { return }
        for face in offer.stroke.marks.keys {
            if let tile = offer.stroke.start.face(face).map(TileArea.init) { passedOffers[tile] = nil }
        }
        editor.change { $0.takePictures(from: offer.stroke.withUniqueTiles()) }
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
        surface.update(editor.project)
        var result: [FaceID: [PixelPoint]] = [:]
        for hand in hands {
            guard let spot = find(point, touch, hand: hand), let tree = surface.trees[spot.layer] else { continue }
            let tip = drawingTool.isFreehand && !isPicking ? BrushTip(size: brushSize, isRound: isRound) : BrushTip()
            for found in tree.pixels(under: tip, at: spot.at) where isInked(found.pixel) { result[FaceID(layer: spot.layer, face: found.face), default: []].append(found.pixel) }
        }
        return result
    }

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        let shown = Dictionary(uniqueKeysWithValues: shownProject.shownLayers.map { ($0.layer.id, (mesh: $0.layer.mesh, placement: $0.placement)) })
        for id in offer?.bystanders ?? [] {
            guard let (mesh, placement) = shown[id.layer] else { continue }
            frame.overlay.outline(mesh.positions(of: id.face).map { placement.transform(point: $0) }, frame.colors.selection.opacity(0.85), width: 2)
        }
        let fill: SIMD4<Float>? = drawingTool.usesColor && !isPicking ? SIMD4(Float(color.r), Float(color.g), Float(color.b), 255) / 255 : nil
        var border: [(face: FaceID, a: SIMD3<Float>, b: SIMD3<Float>)] = []
        // While its size changes, the brush shows in the middle of the view.
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        for (id, pixels) in isSizing ? footprint(at: middle, of: CanvasTouch(location: middle, size: size, camera: frame.camera)) : hovered {
            guard let (mesh, placement) = shown[id.layer] else { continue }
            let all = Set(pixels)
            for pixel in pixels {
                guard let corners = mesh.corners(of: pixel, on: id.face)?.map({ placement.transform(point: $0) }) else { continue }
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
                if let mesh = other.mesh(ofLayer: objects[object].layers[layer].id) { objects[object].layers[layer].mesh = mesh }
            }
        }
        for index in sheets.indices {
            guard let sheet = other.sheet(sheets[index].id) else { continue }
            (sheets[index].width, sheets[index].height) = (sheet.width, sheet.height)
            for layer in sheets[index].layers.indices {
                if let old = sheet.layerIndex(sheets[index].layers[layer].id) { sheets[index].layers[layer].image = sheet.layers[old].image }
            }
        }
    }

    /// Changes whenever a tile or the shape of the model changes.
    var pictureKey: [AnyHashable] {
        allLayers.flatMap { [AnyHashable($0.id), AnyHashable($0.mesh.revision)] } + sheets.flatMap(\.contentKey)
    }
}
