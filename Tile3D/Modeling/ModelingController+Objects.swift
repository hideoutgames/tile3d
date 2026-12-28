import SwiftUI
import simd

typealias BoundingBox = (min: SIMD3<Float>, max: SIMD3<Float>)

/// What it takes to draw objects or layers as selected.
struct ObjectShape {
    let key: [Revision]
    let points: [SIMD3<Float>]
    let bounds: BoundingBox?
    let contours: [Contour]

    init(key: [Revision], meshes: [Mesh]) {
        let points = meshes.flatMap { $0.vertices.map(\.position) }
        (self.key, self.points) = (key, points)
        bounds = points.first.map { (points.reduce($0, simd_min), points.reduce($0, simd_max)) }
        contours = meshes.map(Contour.init)
    }
}

/// The origin of objects on its way to another place.
struct OriginStroke {
    /// A place that holds on to the origin.
    struct Target {
        var place: SIMD3<Float>
        var spot: CGPoint
        /// The corner of a cube often covers its middle, and then the middle is what someone looks for.
        var isMiddle: Bool
    }

    var handle: TransformGizmo.Handle
    var gizmo: TransformGizmo
    var start: Ray
    /// From the finger to the middle of the handles.
    var offset: CGPoint
    var targets: [Target]
}

/// Whole objects and whole layers: selecting them, moving them and the point that they turn around.
extension ModelingController {
    var selectsObjects: Bool { tool == .select && takesWhole }

    // MARK: Reaching other objects

    /// The closest surface of the whole scene.
    func sceneHit(_ touch: CanvasTouch) -> Hit? {
        let own = hit(touch), ray = touch.ray
        if editsCollision, !tool.places { return own }
        guard let other = editor.otherObject(hitBy: ray) else { return own }
        let hit = Hit(other.layer, editor.isolation.seen(other.layer, of: other.id), of: other.id, other.tile, along: ray)
        guard let own else { return hit }
        // Objects are drawn one after the other as well.
        let isLater = editor.project.objectIndex(other.id) ?? 0 > editor.project.objectIndex(own.object) ?? 0
        return (isLater ? other.tile.shows(over: own.tile) : !own.tile.shows(over: other.tile)) ? hit : own
    }

    /// Goes on with the object that was touched.
    func enter(_ hit: Hit) {
        guard hit.object != editor.project.activeObjectID else { return }
        editor.activate(hit.object)
        editor.activeLayerID = hit.layer
        editor.notice = Editor.Notice(text: LocalizedStringResource(stringLiteral: editor.project.activeObject.name), symbol: "cube")
    }

    /// Layers of the whole scene that can be seen, for finding out what hides what.
    var visibleLayers: [ModelLayer] {
        let project = editor.visibleProject
        if editsCollision { return project.layers.filter { $0.isVisible && $0.isCollision } }
        return project.objects.filter(\.isVisible).flatMap { $0.layers.filter(\.isShown) }
    }

    // MARK: Selecting

    /// Objects that can be selected, with what can be seen of them. Locked things stay out of the way.
    private var reachableObjects: [SceneObject] { editor.visibleProject.objects.filter { $0.isVisible && $0.layers.contains { $0.isReachable && !$0.isCollision && !$0.mesh.isEmpty } } }
    private var chosenObjects: [SceneObject] { editor.project.objects.filter { selection.objects.contains($0.id) } }
    private var chosenLayers: [ModelLayer] { editor.project.layers.filter { selection.layers.contains($0.id) } }

    /// Layers that a drag moves one by one. Objects move as one thing.
    var movedLayers: Set<UUID> { selection.layers.isEmpty ? [] : editor.project.movable(selection.layers) }

    func tapObject(_ touch: CanvasTouch) {
        // A tap on a handle asks for its numbers. Handles are drawn on top, so they win over whatever is behind them.
        if let gizmo = objectGizmo(touch.camera, touch.size),
           let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size, isTap: true) {
            // Those are for the objects themselves.
            if !movesOrigin { prepare(handle, gizmo, touch.camera) }
            return
        }
        guard let hit = sceneHit(touch) else {
            // With nothing selected, there is no button that shows how things are.
            movesOrigin = false
            return clearSelection()
        }
        if movesOrigin, !selection.isEmpty {
            // Only the handles move the origin. Parts have none, so a tap on the same thing does not go inside of it.
            if !selection.objects.contains(hit.object), !selection.layers.contains(hit.layer) { select(objects: [hit.object]) }
            return
        }
        if editsCollision {
            // Inside of a collision, the next thing to take is one of its shapes.
            selection = ModelSelection()
            select(touch)
        } else {
            goInside(hit)
        }
    }

    /// Selects whole objects, whatever tool was active before.
    func select(objects: Set<UUID>) {
        if selection.isEmpty { movesOrigin = false }
        for id in objects { editor.isolation.show(.object(id)) }
        tool = .select
        elementKind = .object
        selection = ModelSelection(objects: objects)
        followSelection()
    }

    /// Selects layers of one object as a whole, whatever tool was active before.
    func select(layers: Set<UUID>) {
        // The one in hand stays in hand when it is one of them.
        guard let object = layers.first.flatMap(editor.project.object(ofLayer:)),
              let first = layers.first(where: { $0 == editor.activeLayer?.id }) ?? object.layers.last(where: { layers.contains($0.id) })?.id else { return }
        if selection.isEmpty { movesOrigin = false }
        for id in layers { editor.isolation.show(.layer(id)) }
        tool = .select
        elementKind = .object
        if object.id != editor.project.activeObjectID { editor.activate(object.id) }
        editor.activeLayerID = first
        if editsCollision { settings.showsCollisions = true }
        guard selection.layers != layers else { return }
        selection = ModelSelection(layers: layers)
        guard layers.count == 1, let name = object.layers.first(where: { $0.id == first })?.name else { return }
        editor.notice = Editor.Notice(text: LocalizedStringResource(stringLiteral: name), symbol: "square.3.layers.3d")
    }

    /// Where the points of each object are on the screen, for dragging a box over them.
    func objectSpots(_ touch: CanvasTouch) -> [UUID: [CGPoint]] {
        Dictionary(uniqueKeysWithValues: reachableObjects.map { object in
            (object.id, object.layers.filter { $0.isReachable && !$0.isCollision }.flatMap { $0.mesh.vertices.compactMap { touch.camera.project($0.position, in: touch.size) } })
        })
    }

    /// Objects count when most of them is in the box.
    func selectObjects(in area: CGRect, keeping kept: ModelSelection) {
        var next = kept
        for (id, spots) in objectSpots where !spots.isEmpty && spots.count(where: area.contains) * 2 >= spots.count { next.objects.insert(id) }
        if next != selection { selection = next }
    }

    func selectAllObjects() {
        let objects = reachableObjects, whole = objects.map(\.id).filter(editor.isolation.showsAll(ofObject:))
        selection = whole.isEmpty && !objects.isEmpty ? everythingInHand : ModelSelection(objects: Set(whole))
        followSelection()
    }

    /// The active object, or else the parts of it of which nothing is hidden: whole layers, or tiles of the layer in hand.
    private var everythingInHand: ModelSelection {
        let isolation = editor.isolation!, layers = editor.visibleProject.layers.filter { $0.isReachable && !$0.isCollision && !$0.mesh.isEmpty }.map(\.id)
        if isolation.showsAll(ofObject: editor.project.activeObjectID) { return ModelSelection(objects: [editor.project.activeObjectID]) }
        return layers.allSatisfy(isolation.showsAll(ofLayer:)) ? ModelSelection(layers: Set(layers)) : ModelSelection(faces: seenLayer?.faces ?? [])
    }

    /// Work goes on with one of the objects that were selected.
    func followSelection() {
        guard elementKind == .object, !selection.objects.isEmpty, !selection.objects.contains(editor.project.activeObjectID),
              let next = chosenObjects.first?.id else { return }
        let chosen = selection
        editor.activate(next)
        selection = chosen
    }

    /// Everything of the active object, for going on with all of its points at once.
    func wholeObject(as kind: ElementKind) -> ModelSelection {
        if editor.activeLayer.map({ !$0.isEditable || $0.mesh.isEmpty }) ?? true, let layer = editor.visibleProject.layers.first(where: { $0.isEditable && !$0.mesh.isEmpty }) {
            editor.activeLayerID = layer.id
        }
        guard let seen = seenLayer, kind == .object || obstacle == nil else { return ModelSelection() }
        return switch kind {
        case .point: ModelSelection(points: seen.points)
        case .edge: ModelSelection(edges: Set(seen.edges))
        case .face: ModelSelection(faces: seen.faces)
        case .object: seen.mesh.isEmpty ? ModelSelection() : everythingInHand
        }
    }

    /// Called when layers were changed in the list. Points and tiles may be different ones now, but whole things stay selected.
    func layersChanged() {
        if selectsObjects { validateObjects() } else { clearSelection() }
        // A shape that nobody can change any more is done.
        if obstacle != nil { draft = nil }
    }

    /// Keeps what still exists. When another object took over, that one is selected.
    func validateObjects() {
        let project = editor.project, active = project.activeObjectID, layers = Set(project.layers.map(\.id))
        var next = ModelSelection(objects: selection.objects.filter { project.objectIndex($0) != nil }, layers: selection.layers.intersection(layers))
        // Taking back a copy goes back to what it was made from.
        if next.layers.isEmpty, !selection.layers.isEmpty { next.layers = copiedLayers.intersection(layers) }
        if tool == .select, active != knownObject, next.layers.isEmpty, !next.objects.contains(active), editor.isolation.showsAll(ofObject: active) { next.objects = [active] }
        knownObject = active
        objectMove = nil
        movedOrigin = nil
        if next != selection { selection = next }
    }

    // MARK: Handles

    /// What is known about the selected objects or layers until one of them changes.
    private var objectShape: ObjectShape {
        let moved = movedLayers
        // Only what can be seen gets an outline. Hiding a layer changes the key as well.
        let project = editor.visibleProject, chosen = project.objects.filter { selection.objects.contains($0.id) }
        // The outline goes around what everybody sees.
        let meshes = (moved.isEmpty ? chosen.flatMap { $0.layers.filter(\.isShown) } : project.layers.filter { moved.contains($0.id) }).map {
            editor.isolation.showsAll(ofLayer: $0.id) ? $0.shape(pixel: project.pixelLength) : $0.mesh
        }
        let key = meshes.map(\.revision)
        if let known = cache.objectShape, known.key == key { return known }
        let shape = ObjectShape(key: key, meshes: meshes)
        cache.objectShape = shape
        return shape
    }

    var objectBounds: BoundingBox? { objectShape.bounds }
    var objectContours: [Contour] { objectShape.contours }

    /// The point that sticks out farthest in some direction.
    private func tip(_ direction: SIMD3<Float>) -> SIMD3<Float>? { objectShape.points.max { dot($0, direction) < dot($1, direction) } }

    /// The point that the selected objects or layers turn around. Several share the middle between their origins.
    var objectOrigin: SIMD3<Float>? {
        if let movedOrigin { return movedOrigin }
        let origins = chosenObjects.map(\.origin) + chosenLayers.compactMap(\.foot)
        guard let first = origins.first, origins.contains(where: { simd_distance($0, first) > 1e-4 }) else { return origins.first }
        return (origins.reduce(.zero, +) / Float(origins.count)).snapped(to: 1 / Float(editor.project.pixelsPerUnit))
    }

    func objectGizmo(_ camera: OrbitCamera, _ size: CGSize) -> TransformGizmo? {
        guard selectsObjects, let origin = objectOrigin, let bounds = objectBounds else { return nil }
        var gizmo = TransformGizmo(center: origin, extent: bounds.max - bounds.min, isWhole: true, tips: TransformGizmo.tipDirections(camera).compactMap(tip))
        gizmo.onlyMoves = movesOrigin
        let isInSight = camera.project(origin, in: size).map(CGRect(origin: .zero, size: size).insetBy(dx: 24, dy: 24).contains) ?? false
        if !movesOrigin, !isInSight {
            // Objects can still be moved when their origin is far away, but not turned around something that nobody sees.
            gizmo.center = (bounds.min + bounds.max) / 2
            gizmo.onlyMoves = true
        }
        return gizmo
    }

    // MARK: Origin

    func beginOrigin(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ touch: CanvasTouch) {
        let middle = touch.camera.project(gizmo.center, in: touch.size) ?? touch.location
        movedOrigin = gizmo.center
        stroke = .origin(OriginStroke(
            handle: handle, gizmo: gizmo, start: touch.ray, offset: CGPoint(x: middle.x - touch.location.x, y: middle.y - touch.location.y),
            targets: originTargets(touch)))
    }

    /// Middles, origins of other objects and all points that can be seen.
    private func originTargets(_ touch: CanvasTouch) -> [OriginStroke.Target] {
        var targets: [OriginStroke.Target] = []
        func add(_ place: SIMD3<Float>, isMiddle: Bool) {
            if let spot = touch.camera.project(place, in: touch.size) { targets.append(OriginStroke.Target(place: place, spot: spot, isMiddle: isMiddle)) }
        }
        for object in editor.visibleProject.objects where object.isVisible {
            if let bounds = object.bounds { add((bounds.min + bounds.max) / 2, isMiddle: true) }
            if !selection.objects.contains(object.id), !object.isEmpty { add(object.origin, isMiddle: true) }
        }
        let layers = visibleLayers, map = ScreenMap(layers, active: nil, camera: touch.camera, size: touch.size)
        for layer in layers { for vertex in layer.mesh.vertices where map.isVisible(vertex.position) { add(vertex.position, isMiddle: false) } }
        return targets
    }

    private func nearest(to spot: CGPoint, in targets: [OriginStroke.Target]) -> SIMD3<Float>? {
        var best: (place: SIMD3<Float>, gap: CGFloat)?
        for target in targets {
            let gap = hypot(target.spot.x - spot.x, target.spot.y - spot.y) - (target.isMiddle ? 14 : 0)
            if gap < best?.gap ?? 16 { best = (target.place, gap) }
        }
        return best?.place
    }

    /// Half a cell is as good as a whole one here, because the middle of things often lies there.
    private var originStep: Float { settings.snapsToTile && snapStep > 0 ? snapStep / 2 : snapStep }

    func moveOrigin(_ moving: OriginStroke, _ touch: CanvasTouch) {
        let spot = CGPoint(x: touch.location.x + moving.offset.x, y: touch.location.y + moving.offset.y), start = moving.gizmo.center
        if moving.handle == .slide, let place = nearest(to: spot, in: moving.targets) {
            movedOrigin = place
        } else {
            let way = moving.gizmo.change(moving.handle, from: moving.start, to: touch.ray, camera: touch.camera, step: 0, turn: 0).change.translation
            var place = start
            for axis in 0..<3 where way[axis] != 0 { place[axis] = (start + way).snapped(to: originStep)[axis] }
            movedOrigin = place
        }
        let way = movedOrigin! - start
        dragLabel = (0..<3).filter { abs(way[$0]) > 1e-4 }.map { "\(["X", "Y", "Z"][$0]) \(pixels(way[$0]))" }.joined(separator: "  ")
    }

    func finishOrigin() {
        guard let place = movedOrigin else { return }
        movedOrigin = nil
        setOrigin { _ in place }
    }

    /// Moves the origin of objects, and of layers the point that they turn around.
    func setOrigin(_ place: (BoundingBox?) -> SIMD3<Float>?) {
        let objects = chosenObjects.compactMap { object in place(object.bounds).map { (object.id, $0) } }.filter { id, place in chosenObjects.contains { $0.id == id && $0.origin != place } }
        let layers = chosenLayers.compactMap { layer in place(layer.mesh.bounds).map { (layer.id, $0) } }.filter { id, place in chosenLayers.contains { $0.id == id && $0.pivot != place } }
        guard !objects.isEmpty || !layers.isEmpty else { return }
        for object in chosenObjects { if let place = objects.first(where: { $0.0 == object.id })?.1 { editor.mirror.keepPlace(of: object, origin: place) } }
        editor.change(StepName("Move Origin", "scope")) { project in
            for (id, place) in objects { project.updateObject(id) { $0.origin = place } }
            for (id, place) in layers { if let index = project.layerIndex(id) { project.layers[index].pivot = place } }
        }
    }

    func moveOriginToMiddle() { setOrigin { $0.map { ($0.min + $0.max) / 2 } } }
    func moveOriginToBottom() { setOrigin { $0.map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) } } }

    /// A new object stands where its first part was placed. The first one of a scene belongs to the middle of the scene, as
    /// long as it is built around it.
    func settleOrigin() {
        let project = editor.project, object = project.activeObject
        // Shapes of a collision come to an object that has its place already.
        guard !editsCollision else { return }
        let isOnlyDraft = draft?.base.isEmpty == true && object.pictureLayers.count { !$0.mesh.isEmpty } == 1
        guard editor.projectBeforeChange.activeObject.isEmpty || isOnlyDraft, let bounds = object.bounds else { return }
        var place = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.min.y, (bounds.min.z + bounds.max.z) / 2)
        if project.objects.count == 1, all(bounds.min .<= tileLength), all(bounds.max .>= -tileLength) { place = .zero }
        // What is built on both sides of a mirror stands in its middle, but never inside of itself.
        for axis in mirror?.axes ?? [] where axis != 1 { place[axis] = mirror!.place[axis] }
        guard place != object.origin else { return }
        editor.mirror.keepPlace(of: object, origin: place)
        editor.updateObject(object.id) { $0.origin = place }
    }

    // MARK: Actions

    func duplicateWhole(linked: Bool = false) {
        if !selection.layers.isEmpty {
            let copies = editor.duplicateLayers(selection.layers)
            guard !copies.isEmpty else { return }
            copiedLayers = selection.layers
            select(layers: copies)
        } else if !selection.objects.isEmpty {
            selection = ModelSelection(objects: editor.duplicateObjects(selection.objects, linked: linked))
        }
    }

    /// Edges and points are no things of their own, and a collision has no tiles.
    var canCopy: Bool { !selection.objects.isEmpty || !selection.layers.isEmpty || !selection.faces.isEmpty && !editsCollision }
    var canDuplicate: Bool { canCopy || !selection.faces.isEmpty }
    var canPaste: Bool { pasteNeeds == nil }
    var pasteNeeds: LocalizedStringResource? {
        switch ClipboardWatch.shared.content {
        case .objects, .layers: nil
        case .tiles: editsCollision ? "Can’t paste tiles into a collision" : nil
        case .cells: "Can’t paste level tiles here"
        case nil: "Copy something first"
        }
    }

    func copySelection() {
        guard canCopy else { return }
        if !selection.layers.isEmpty {
            editor.copyLayers(selection.layers)
        } else if !selection.objects.isEmpty {
            editor.copyObjects(selection.objects)
        } else if let layer = editor.activeLayer {
            editor.copyTiles(selection.faces, ofLayer: layer.id)
        }
    }

    /// Adds what is on the clipboard: objects to the scene, layers to the active object, and tiles to the active layer. A picture becomes one
    /// to build from.
    func paste() {
        switch Clipboard.content {
        case .objects:
            let pasted = editor.pasteObjects()
            if !pasted.isEmpty { select(objects: pasted) }
        case .layers:
            let pasted = editor.pasteLayers()
            if !pasted.isEmpty { select(layers: pasted) }
        case .tiles: pasteTiles()
        case .cells: break
        case nil: editor.references.paste()
        }
    }

    /// Tiles are joined with their neighbors as soon as they are moved. Before that, they would pull them along.
    private func pasteTiles() {
        guard canPaste else { return }
        let asParts = elementKind == .object
        inOneStep(.paste) {
            let pasted = editor.pasteTiles(withTwinsAcross: mirror)
            guard !pasted.isEmpty, let layer = editor.activeLayer else { return }
            if asParts { select(parts: pasted, of: layer.id) } else { select(faces: pasted) }
        }
    }

    func deleteWhole() {
        guard !selection.isEmpty else { return }
        if !selection.layers.isEmpty, movedLayers.isEmpty { return editor.notice = .cannotChange(chosenLayers.first) }
        if selection.layers.isEmpty { editor.deleteObjects(selection.objects) } else { editor.deleteLayers(selection.layers) }
        // Nothing is selected afterward, so that deleting once more does no harm.
        selection = ModelSelection()
    }

    /// Swaps two sides of whole objects or layers around their origin.
    func flipWhole(axis: Int) {
        guard let origin = objectOrigin else { return }
        var scale = SIMD3<Float>.one
        scale[axis] = -1
        let matrix = simd_float4x4.around(origin, simd_float4x4(scale: scale))
        if selection.layers.isEmpty { editor.transformObjects(selection.objects, by: matrix) } else { editor.transformLayers(selection.layers, by: matrix) }
    }

    func moveLayerToNewObject() {
        guard let layer = selection.layers.first else { return }
        editor.moveLayerToNewObject(layer)
        select(objects: [editor.project.activeObjectID])
    }

    /// Makes one object out of several.
    func joinObjects() {
        let ids = chosenObjects.map(\.id)
        guard ids.count > 1 else { return }
        editor.change(.join) { $0.joinObjects(ids) }
        editor.validate()
        selection = ModelSelection(objects: [editor.project.activeObjectID])
    }

    /// Makes an object of its own out of the selected tiles, which stands where they were.
    func moveSelectionToNewObject() {
        guard let layer = editor.activeLayer, let index = editor.project.layerIndex(layer.id), !selection.faces.isEmpty else { return }
        let faces = everywhere.faces
        var mesh = layer.mesh.extracting(faces)
        guard let bounds = mesh.bounds else { return }
        mesh.edit { vertices, faces in
            // Bones stay with the old object.
            for index in vertices.indices { vertices[index] = Vertex(position: vertices[index].position) }
            for index in faces.indices { faces[index].bone = -1 }
        }
        editor.change(.newObject) { project in
            var object = SceneObject.empty(named: project.freeObjectName())
            object.origin = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.min.y, (bounds.min.z + bounds.max.z) / 2)
            object.layers[0].mesh = mesh
            project.layers[index].mesh.removeFaces(faces)
            project.add(object)
        }
        editor.activeLayerID = nil
        editor.validate()
        select(objects: [editor.project.activeObjectID])
    }
}
