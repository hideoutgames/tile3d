import SwiftUI
import simd

extension LevelController {
    /// Takes all cells of a rectangle, counted in cells of the grid.
    struct BoxStroke {
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        var height: Float
        var kept: Set<SIMD2<Int>>
    }

    /// Moves the selected cells.
    struct MoveStroke {
        /// Nil when the cells themselves follow the finger.
        var handle: Gizmo.Handle?
        var ray: Ray
        var gizmo: Gizmo
        var cell: SIMD2<Int>
        var height: Float
        var lift: LevelLift
    }

    /// Moves a model.
    struct CarryStroke {
        var piece: PlacedObject
        /// From the finger to the middle of what the model stands on.
        var grip: SIMD3<Float>
        /// The place on the ground where the finger was last.
        var spot: SIMD3<Float>
    }

    enum Grip { case handle(Gizmo.Handle), cells, model }

    // MARK: Menu

    /// What a finger can do that rests on the level.
    func menu(_ touch: CanvasTouch) -> UIMenu? {
        func action(_ title: LocalizedStringResource, _ symbol: String, isDestructive: Bool = false, _ body: @escaping () -> Void) -> UIAction {
            UIAction(title: String(localized: title), image: UIImage(systemName: symbol), attributes: isDestructive ? .destructive : []) { _ in body() }
        }
        if tool.isCollision { return shapeMenu(touch) }
        if let model = model(at: touch) {
            tool = .select
            hold(model)
            return UIMenu(children: [
                action("Turn", "rotate.right") { [weak self] in self?.turnModel() },
                action("Duplicate", "plus.square.on.square") { [weak self] in self?.duplicateModel() },
                action("Delete", "trash", isDestructive: true) { [weak self] in self?.deleteModel() }
            ])
        }
        guard let hit = thing(at: touch), let number = hit.layer, let id = layer?.id, let object = object?.levelStack(around: id) else { return nil }
        let map = ground.stack.maps[number], cell = map[hit.cell]
        var paint = map.paint(hit.part == .picture ? cell.picture : cell.solid != 0 && cell.top != 0 ? cell.top : cell.floor)
        if case .side(let side, let step) = hit.part { paint = map.sidePaint(at: hit.cell, side, step) }
        var actions: [UIMenuElement] = []
        if let paint { actions.append(action("Pick Tile", "eyedropper") { [weak self] in self?.pick(paint) }) }
        actions.append(action("Select Connected", "point.3.connected.trianglepath.dotted") { [weak self] in
            guard let self else { return }
            tool = .select
            editor.activeLayerID = object.ids[number]
            selection = map.region(.connected, around: hit.cell)
        })
        if cell.solid != 0, cell.solid != LevelCell.steps(cell.height) {
            actions.append(action("Close Opening", "rectangle.portrait") { [weak self] in
                guard let self else { return }
                editor.activeLayerID = object.ids[number]
                closeOpening(hit, in: map)
            })
        }
        return UIMenu(children: actions)
    }

    /// Goes on drawing with a tile that is in the level already.
    private func pick(_ paint: LevelPaint) {
        guard let sheet = editor.project.sheet(paint.sheet) else { return }
        let size = sheet.tileSize
        editor.showSheet(sheet.id)
        if target == nil || tool == .select { tool = latestTools.first { if case .tile = $0 { true } else { false } } ?? .tile(.free) }
        choose { brush in
            brush = TileBrush(area: PixelRect(
                x: min(paint.x / size, sheet.columns - 1), y: min(paint.y / size, sheet.rows - 1), width: max(paint.width * paint.size / size, 1), height: max(paint.height * paint.size / size, 1)))
            if paint.turn >= 4 { brush.flipHorizontally() }
            for _ in 0..<paint.turn % 4 { brush.turn() }
        }
    }

    // MARK: Tapping

    func select(_ touch: CanvasTouch) {
        if let model = model(at: touch) { return hold(model) }
        held = nil
        takeLevel()
        enterLevel(touch)
        guard let hit = thing(at: touch), hit.layer != nil else { return clearSelection() }
        takeLayer(hit)
        guard let map, !map[hit.cell].isEmpty else { return clearSelection() }
        // Taps gather cells until something is done with them. After that, a tap starts over.
        var next = isSelectionUsed ? [] : selection
        let place = gridCell(hit.cell), cells = place.cells(.zero).filter { !map[$0].isEmpty }
        if let lastTap, lastTap.cell == place.corner, Date.now.timeIntervalSince(lastTap.time) < 0.4 {
            next.formUnion(map.region(.connected, around: hit.cell))
        } else if next.isSuperset(of: cells) {
            next.subtract(cells)
        } else {
            next.formUnion(cells)
        }
        lastTap = (place.corner, .now)
        isSelectionUsed = false
        lift = nil
        selection = next
    }

    /// Something that stands in the level, closer to the finger than any tile of a level.
    func model(at touch: CanvasTouch) -> UUID? {
        let ray = touch.ray
        var best: (id: UUID, distance: Float)?, ground = Float.infinity
        for object in editor.visibleProject.objects where object.isVisible {
            for layer in object.layers where layer.isShown && (object.isLevel || !layer.isLocked) {
                guard let distance = layer.mesh.hit(ray)?.distance else { continue }
                if object.isLevel { ground = min(ground, distance) } else if distance < best?.distance ?? .infinity { best = (object.id, distance) }
            }
        }
        return best.flatMap { $0.distance < ground + 1e-3 ? $0.id : nil }
    }

    /// Takes a model in hand, here and in the list of the scene. The first tap means the whole folder that it is in, and the next one goes inside.
    private func hold(_ id: UUID) {
        let folder = editor.folder(around: id) { !editor.project.hasLevel(inFolder: $0) }
        clearSelection()
        editor.activate(id)
        held = id
        editor.heldFolder = folder
    }

    func grip(at touch: CanvasTouch) -> Grip? {
        if held != nil { return model(at: touch).map(heldModels.contains) == true ? .model : nil }
        guard !selection.isEmpty else { return nil }
        // On the map, the cells themselves are easier to take than any handle.
        if isMapInFront { return [hit(touch), thing(at: touch)].contains { $0.map { selection.contains($0.cell) } == true } ? .cells : nil }
        return gizmo?.handle(at: touch.location, camera: touch.camera, size: touch.size).map(Grip.handle)
    }

    /// Arrows for moving the selected cells, and for raising them.
    var gizmo: Gizmo? {
        guard !isMapInFront, held == nil, let bounds = selectionBounds else { return nil }
        let matrix = ground.stack.fromGrid, axes = [SIMD3<Float>.right, .up, .forward].map { matrix.transform(direction: $0).normalizedOrZero }
        return Gizmo(mode: .move, center: SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.max.y, (bounds.min.z + bounds.max.z) / 2), axes: axes, showsPlanes: false)
    }

    // MARK: Dragging

    func beginSelecting(_ touch: CanvasTouch) {
        switch grip(at: touch) {
        case .model: beginCarrying(touch)
        case .handle(let handle): beginMoving(handle, touch)
        case .cells: beginMoving(nil, touch)
        case nil:
            held = nil
            takeLevel()
            enterLevel(touch)
            guard let hit = hit(touch), layer != nil else { return clearSelection() }
            takeLayer(hit)
            let kept = isSelectionUsed ? [] : selection
            (isSelectionUsed, lift) = (false, nil)
            let place = hit.cell.divided(by: span)
            stroke = .box(BoxStroke(first: place, last: place, height: hit.point.y, kept: kept))
            selectBox()
        }
    }

    private func beginMoving(_ handle: Gizmo.Handle?, _ touch: CanvasTouch) {
        guard let layer, let map else { return }
        guard layer.isMovable else { return editor.notice = .cannotChange(layer) }
        // An arrow can be in front of the sky, where no cell is.
        let hit = handle == nil ? hit(touch) : nil
        guard handle != nil || hit != nil else { return }
        var lift = lift ?? LevelLift(selection, of: map)
        (lift.wall, lift.slopes) = (brush(wall)?.picture, raisesSlopes)
        editor.beginChange(.move)
        stroke = .move(MoveStroke(
            handle: handle, ray: touch.ray, gizmo: gizmo ?? Gizmo(mode: .move, center: .zero), cell: hit?.cell ?? .zero, height: hit?.point.y ?? 0, lift: lift))
    }

    func moveSelecting(_ touch: CanvasTouch) {
        switch stroke {
        case .box(var box):
            guard let place = ground.stack.cell(touch.ray, at: box.height)?.divided(by: span), place != box.last else { return }
            box.last = place
            stroke = .box(box)
            selectBox()
        case .move(let move):
            var lift = move.lift
            if let handle = move.handle {
                let stack = ground.stack, way = move.gizmo.change(handle, from: move.ray, to: touch.ray, camera: touch.camera, step: 0).translation
                func steps(_ axis: Int, _ length: Float) -> Int { Int((dot(way, move.gizmo.axes[axis]) / length).rounded(.toNearestOrAwayFromZero)) }
                let cell = stack.cellLength * Float(span)
                lift.way = lift.way &+ SIMD2(steps(0, cell), steps(2, cell)) &* span
                lift.rise += steps(1, stack.stepLength * heightStep) * Self.parts(heightStep)
            } else if let place = ground.stack.cell(touch.ray, at: move.height) {
                lift.way = lift.way &+ (place.divided(by: span) &- move.cell.divided(by: span)) &* span
            }
            guard lift.way != self.lift?.way || lift.rise != self.lift?.rise else { return }
            show(lift)
            let (way, rise) = (lift.way &- move.lift.way, lift.rise - move.lift.rise)
            dragLabel = rise != 0 ? "\(rise > 0 ? "+" : "−")\(Fraction.write(Double(abs(rise)) / Double(LevelCell.parts)))" : "\(tiles(way.x)), \(tiles(way.y))"
        case .carry(let carry): move(carry, touch)
        default: break
        }
    }

    /// Puts lifted cells where they are now. They stay in hand, so that they can go on without leaving anything behind.
    func show(_ next: LevelLift, _ name: StepName = .move) {
        let bases = bases
        change(name) { $0 = next.level(on: bases) }
        selection = next.places
        lift = next
    }

    private func selectBox() {
        guard case .box(let box) = stroke, let map else { return }
        let low = pointwiseMin(box.first, box.last) &* span, high = (pointwiseMax(box.first, box.last) &+ 1) &* span &- 1
        var next = box.kept
        map.forEachCell { place, _ in if all(place .>= low), all(place .<= high) { next.insert(place) } }
        selection = next
        dragLabel = "\(tiles(high.x - low.x + 1)) × \(tiles(high.y - low.y + 1))"
    }

    func endSelecting() {
        switch stroke {
        case .move:
            isSelectionUsed = true
            let (moved, places) = (lift, selection)
            finishChange()
            // The history has just looked at everything once more.
            (lift, selection) = (moved, places)
        case .carry: endCarrying()
        default: break
        }
    }

    // MARK: Cells

    /// How high the selected cells are in steps, or nil when they differ or lean.
    var selectedHeight: Float? {
        guard let map, let first = selection.first.flatMap({ map[$0].level }) else { return nil }
        return selection.allSatisfy { map[$0].level == first } ? first : nil
    }

    /// Changes the selected cells in one step, and keeps them in hand.
    private func changeSelection(_ name: StepName, _ body: (inout LevelLift) -> Void) {
        guard let layer, layer.isMovable, let map, !selection.isEmpty else { return }
        var next = lift ?? LevelLift(selection, of: map)
        (next.wall, next.slopes) = (brush(wall)?.picture, raisesSlopes)
        body(&next)
        show(next, name)
        isSelectionUsed = true
    }

    func raiseSelection(by steps: Float) { changeSelection(StepName("Height", "arrow.up.and.down")) { $0.rise += Self.parts(steps) } }

    /// Gives all selected cells the same height, however they were.
    func setHeightOfSelection(_ height: Float) {
        guard let layer, layer.isMovable, !selection.isEmpty else { return }
        if let selectedHeight { return selectedHeight == height ? () : raiseSelection(by: height - selectedHeight) }
        let places = selection, side = brush(wall)?.picture, slopes = raisesSlopes, bases = bases
        change(StepName("Height", "arrow.up.and.down")) { map in
            let number = side.map { map.number(of: $0) } ?? 0
            if slopes { return map.lean(places, to: .level(Self.parts(height)), side: number, on: bases) }
            map.update(places) { _, cell in
                guard cell.exists else { return }
                cell.setPeak(Self.parts(height))
                (cell.slope, cell.rise, cell.lift) = (nil, .zero, 0)
                if cell.side == 0, cell.peak != 0 { cell.side = number }
            }
        }
        (lift, isSelectionUsed) = (nil, true)
    }

    func turnSelection() { changeSelection(.turn) { $0.turn() } }

    /// Copies the selected cells, and puts the copy down right beside them.
    func duplicateSelection() {
        guard let map, !selection.isEmpty else { return }
        var copy = LevelLift(selection, of: map, isCopy: true)
        copy.way = SIMD2((copy.size.x + span - 1) / span * span, 0)
        show(copy, .duplicate)
        isSelectionUsed = true
    }

    func deleteCells() {
        let cells = selection
        guard !cells.isEmpty, layer?.isMovable == true else { return }
        clearSelection()
        change(.delete) { $0.update(cells) { $1 = LevelCell() } }
    }

    /// Gives the selected cells the tile that was just chosen.
    func paintSelection() {
        guard tool == .select, !selection.isEmpty, let brush = brush(floor), let first = selection.min(by: { ($0.y, $0.x) < ($1.y, $1.x) }) else { return }
        noteTile(floor)
        let places = selection, low = places.reduce(first, pointwiseMin), high = places.reduce(first, pointwiseMax)
        change(LevelTool.tile(.free).stepName()) { map in
            for place in places {
                guard let paint = brush.paint(SIMD2(place.x - low.x, high.y - place.y), at: place) else { continue }
                let number = map.number(of: paint)
                map.update([place]) { if $1.solid != 0 { $1.top = number } else { $1.floor = number } }
            }
        }
        (lift, isSelectionUsed) = (nil, true)
    }

    func selectConnected() {
        guard let map else { return }
        var found: Set<SIMD2<Int>> = []
        for place in selection where !found.contains(place) { found.formUnion(map.region(.connected, around: place)) }
        (selection, lift) = (selection.union(found), nil)
    }

    func selectSameTile() {
        guard let map else { return }
        var seen: Set<UInt16> = []
        selection = selection.reduce(into: selection) { result, place in
            let cell = map[place]
            if seen.insert(cell.solid != 0 && cell.top != 0 ? cell.top : cell.floor).inserted { result.formUnion(map.region(.sameTile, around: place)) }
        }
        lift = nil
    }

    func selectAll() {
        guard takeLevel(), let map else { return }
        (held, lift) = (nil, nil)
        tool = .select
        var next: Set<SIMD2<Int>> = []
        map.forEachCell { place, _ in next.insert(place) }
        selection = next
    }

    // MARK: Models

    private func objects(_ ids: Set<UUID>) -> [SceneObject] { editor.project.objects.filter { ids.contains($0.id) } }

    private func piece(of objects: [SceneObject]) -> PlacedObject? {
        guard let first = objects.first else { return nil }
        var project = editor.project
        (project.objects, project.activeObjectID) = (objects, first.id)
        for index in project.objects.indices { project.objects[index].isVisible = true }
        return PlacedObject(project, pixelsPerUnit: project.pixelsPerUnit)
    }

    /// How far a model has to move to stand in whole cells around a place in the scene, on whatever is there.
    func offset(of piece: PlacedObject, to spot: SIMD3<Float>, ignoring ignored: Set<UUID> = []) -> SIMD3<Float> {
        let stack = ground.stack, origin = stack.maps[0].placement.matrix.translation, isUpright = stack.maps[0].placement.matrix.directions == matrix_identity_float3x3
        var offset = piece.offset(to: spot - origin, cell: isUpright ? editor.gridLength : 0, pixel: 1 / Float(editor.project.pixelsPerUnit)) + origin
        // The cells that it came to may be higher or lower than where the finger is.
        let middle = (piece.low + piece.high) / 2 + offset, above = SIMD3(middle.x, spot.y + stack.tileLength * 0.75, middle.z)
        if let floor = editor.visibleProject.ground(Ray(origin: above, direction: -.up), ignoring: ignored) { offset.y = floor.y - piece.low.y }
        return offset
    }

    private func beginCarrying(_ touch: CanvasTouch) {
        guard let piece = piece(of: objects(heldModels)), let spot = spot(touch, height: piece.low.y) else { return }
        let foot = SIMD3((piece.low.x + piece.high.x) / 2, piece.low.y, (piece.low.z + piece.high.z) / 2)
        stroke = .carry(CarryStroke(piece: piece, grip: SIMD3(foot.x - spot.x, 0, foot.z - spot.z), spot: spot))
        carried = .identity
    }

    /// The place below a finger that a model can stand on. In front of a wall, that is a place at the same height as before.
    private func spot(_ touch: CanvasTouch, height: Float) -> SIMD3<Float>? {
        if held != nil, let place = editor.visibleProject.ground(touch.ray, ignoring: heldModels) { return place }
        return touch.ray.distance(toPlaneAt: SIMD3(0, height, 0), normal: .up).map(touch.ray.point)
    }

    private func move(_ carry: CarryStroke, _ touch: CanvasTouch) {
        guard held != nil, let spot = spot(touch, height: carry.spot.y), simd_distance(spot, carry.spot) < 1000 else { return }
        var next = carry
        next.spot = spot
        stroke = .carry(next)
        carried = simd_float4x4(translation: offset(of: carry.piece, to: spot + carry.grip, ignoring: heldModels))
    }

    private func endCarrying() {
        guard held != nil, let way = carried else { return }
        carried = nil
        editor.transformObjects(heldModels, by: way)
    }

    /// A quarter turn clockwise, seen from above. The model stays in its cells.
    func turnModel() {
        let models = heldModels
        guard let piece = piece(of: objects(models)) else { return }
        let foot = SIMD3((piece.low.x + piece.high.x) / 2, piece.low.y, (piece.low.z + piece.high.z) / 2)
        let turn = simd_float4x4.around(foot, simd_float4x4(simd_quatf(angle: -.pi / 2, axis: .up)))
        var turned = objects(models)
        for index in turned.indices { turned[index].transform(by: turn) }
        guard let next = self.piece(of: turned) else { return }
        editor.transformObjects(models, by: simd_float4x4(translation: offset(of: next, to: foot, ignoring: models)) * turn, .turn)
    }

    /// A copy right beside the model.
    func duplicateModel() {
        let models = heldModels, folder = models.count > 1 ? editor.heldFolder : nil
        guard let piece = piece(of: objects(models)) else { return }
        let cell = editor.gridLength, width = max((piece.size.x / cell - 0.01).rounded(.up), 1) * cell
        editor.beginChange(.duplicate)
        defer { editor.endChange() }
        let copies = folder.map { editor.duplicateFolder($0, linked: true).map(editor.project.contents) ?? [] } ?? editor.duplicateObjects(models, linked: true)
        guard let piece = self.piece(of: objects(copies)), let copy = objects(copies).first?.id else { return }
        let foot = SIMD3((piece.low.x + piece.high.x) / 2 + width, piece.low.y, (piece.low.z + piece.high.z) / 2)
        editor.transformObjects(copies, by: simd_float4x4(translation: offset(of: piece, to: foot, ignoring: copies)))
        hold(copy)
    }

    func deleteModel() {
        let models = heldModels, folder = models.count > 1 ? editor.heldFolder : nil
        guard !models.isEmpty else { return }
        takeLevel()
        held = nil
        if let folder { editor.deleteFolder(folder) } else { editor.deleteObjects(models) }
        takeLevel()
    }

    /// Goes on with what has just come from the library or from a file.
    func take(_ models: Set<UUID>) -> Set<UUID> {
        tool = .select
        guard let first = editor.project.objects.first(where: { models.contains($0.id) }) else { return models }
        guard first.isLevel, let layer = first.layers.first(where: { $0.level != nil }) else {
            hold(first.id)
            return models
        }
        held = nil
        clearSelection()
        editor.activateLayer(layer.id)
        // Whoever goes on with a level needs its tiles.
        editor.showSheet(editor.project.mostUsedSheet(ofLayers: editor.project.layerIDs(ofObjects: [first.id])))
        frameMap()
        if let bounds = first.bounds { editor.withCameraAnimation { $0.frame(bounds) } }
        return models
    }

    func duplicateSelected() { if tool.isCollision { duplicateShape() } else if held != nil { duplicateModel() } else { duplicateSelection() } }

    /// Deletes whatever is selected.
    func deleteSelection() { if tool.isCollision { deleteShape() } else if held != nil { deleteModel() } else { deleteCells() } }
}
