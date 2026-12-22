import SwiftUI
import simd

typealias BoundingBox = (min: SIMD3<Float>, max: SIMD3<Float>)

/// What it takes to draw objects as selected.
struct ObjectShape {
    let key: [Revision]
    let points: [SIMD3<Float>]
    let bounds: BoundingBox?
    let contours: [Contour]

    init(key: [Revision], layers: [ModelLayer]) {
        let points = layers.flatMap { $0.mesh.vertices.map(\.position) }
        (self.key, self.points) = (key, points)
        bounds = points.first.map { (points.reduce($0, simd_min), points.reduce($0, simd_max)) }
        contours = layers.filter(\.isVisible).map { Contour($0.mesh) }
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

/// Whole objects: selecting them, moving them and the point that they turn around.
extension ModelingController {
    var selectsObjects: Bool { tool == .select && elementKind == .object }

    // MARK: Reaching other objects

    /// The closest surface of the whole scene.
    func sceneHit(_ touch: CanvasTouch) -> Hit? {
        let own = hit(touch), ray = touch.ray
        guard let other = editor.otherObject(hitBy: ray), other.distance < (own?.distance ?? .infinity) - 1e-4 else { return own }
        return Hit(other.layer, of: other.id, face: other.face, at: other.distance, along: ray)
    }

    /// Goes on with the object that was touched.
    func enter(_ hit: Hit) {
        guard hit.object != editor.project.activeObjectID else { return }
        editor.activate(hit.object)
        editor.activeLayerID = hit.layer
        editor.notice = Editor.Notice(text: LocalizedStringResource(stringLiteral: editor.project.activeObject.name), symbol: "cube")
    }

    /// Layers of the whole scene that can be seen, for finding out what hides what.
    var visibleLayers: [ModelLayer] { editor.project.objects.filter(\.isVisible).flatMap { $0.layers.filter(\.isVisible) } }

    // MARK: Selecting

    /// Objects that can be selected. Locked things stay out of the way.
    private var reachableObjects: [SceneObject] { editor.project.objects.filter { $0.isVisible && $0.layers.contains { $0.isEditable && !$0.mesh.isEmpty } } }
    private var chosenObjects: [SceneObject] { editor.project.objects.filter { selection.objects.contains($0.id) } }

    func tapObject(_ touch: CanvasTouch) {
        if movesOrigin, !selection.objects.isEmpty { return placeOrigin(at: touch) }
        let hit = sceneHit(touch)
        // A tap on a handle asks for its numbers, unless another object is meant.
        if hit.map({ selection.objects.contains($0.object) }) ?? true, let gizmo = objectGizmo(touch.camera, touch.size),
           let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size) {
            return prepare(handle, gizmo, touch.camera)
        }
        guard let hit else { return clearSelection() }
        editor.activate(hit.object)
        selection = ModelSelection(objects: [hit.object])
    }

    /// Where the points of each object are on the screen, for dragging a box over them.
    func objectSpots(_ touch: CanvasTouch) -> [UUID: [CGPoint]] {
        Dictionary(uniqueKeysWithValues: reachableObjects.map { object in
            (object.id, object.layers.filter(\.isEditable).flatMap { $0.mesh.vertices.compactMap { touch.camera.project($0.position, in: touch.size) } })
        })
    }

    /// Objects count when most of them is in the box.
    func selectObjects(in area: CGRect, keeping kept: ModelSelection) {
        var next = kept
        for (id, spots) in objectSpots where !spots.isEmpty && spots.count(where: area.contains) * 2 >= spots.count { next.objects.insert(id) }
        if next != selection { selection = next }
    }

    func selectAllObjects() {
        selection = ModelSelection(objects: Set(reachableObjects.map(\.id)))
        followSelection()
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
        if editor.activeLayer.map({ !$0.isEditable || $0.mesh.isEmpty }) ?? true, let layer = editor.project.layers.first(where: { $0.isEditable && !$0.mesh.isEmpty }) {
            editor.activeLayerID = layer.id
        }
        guard let mesh = editor.activeLayer?.mesh else { return ModelSelection() }
        return switch kind {
        case .point: ModelSelection(points: Set(mesh.vertices.indices))
        case .edge: ModelSelection(edges: Set(mesh.uniqueEdges))
        case .face: ModelSelection(faces: Set(mesh.faces.indices))
        case .object: ModelSelection(objects: mesh.isEmpty ? [] : [editor.project.activeObjectID])
        }
    }

    /// Keeps what still exists. When another object took over, that one is selected.
    func validateObjects() {
        let project = editor.project, active = project.activeObjectID
        var next = ModelSelection(objects: selection.objects.filter { project.objectIndex($0) != nil })
        if tool == .select, active != knownObject, !next.objects.contains(active) { next.objects = [active] }
        knownObject = active
        objectMove = nil
        movedOrigin = nil
        if next != selection { selection = next }
    }

    // MARK: Handles

    /// What is known about the selected objects until one of them changes.
    private var objectShape: ObjectShape {
        let layers = chosenObjects.flatMap(\.layers), key = layers.map(\.mesh.revision)
        if let known = cache.objectShape, known.key == key { return known }
        let shape = ObjectShape(key: key, layers: layers)
        cache.objectShape = shape
        return shape
    }

    var objectBounds: BoundingBox? { objectShape.bounds }
    var objectContours: [Contour] { objectShape.contours }

    /// The point that sticks out farthest in some direction.
    private func tip(_ direction: SIMD3<Float>) -> SIMD3<Float>? { objectShape.points.max { dot($0, direction) < dot($1, direction) } }

    /// The point that the selected objects turn around. Several share the middle between their origins.
    var objectOrigin: SIMD3<Float>? {
        if let movedOrigin { return movedOrigin }
        let origins = chosenObjects.map(\.origin)
        guard let first = origins.first, origins.contains(where: { simd_distance($0, first) > 1e-4 }) else { return origins.first }
        return (origins.reduce(.zero, +) / Float(origins.count)).snapped(to: 1 / Float(editor.project.pixelsPerUnit))
    }

    func objectGizmo(_ camera: OrbitCamera, _ size: CGSize) -> TransformGizmo? {
        guard selectsObjects, let origin = objectOrigin, let bounds = objectBounds else { return nil }
        var gizmo = TransformGizmo(center: origin, extent: bounds.max - bounds.min, isWhole: true, tip: tip(TransformGizmo.tipDirection(camera)))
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
        for object in editor.project.objects where object.isVisible {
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

    /// Half a tile is as good as a whole one here, because the middle of things often lies there.
    private var originStep: Float { settings.snapsToTile && snapStep > 0 ? tileLength / 2 : snapStep }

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

    /// Puts the origin on the point or the surface that was tapped.
    private func placeOrigin(at touch: CanvasTouch) {
        let floor = WorkPlane().hit(touch.ray)
        guard let place = nearest(to: touch.location, in: originTargets(touch)) ?? (sceneHit(touch)?.point ?? floor)?.snapped(to: originStep) else { return }
        setOrigin { _ in place }
    }

    private func setOrigin(_ place: (SceneObject) -> SIMD3<Float>?) {
        let places = chosenObjects.compactMap { object in place(object).map { (object.id, $0) } }
        guard chosenObjects.contains(where: { object in places.contains { $0.0 == object.id && $0.1 != object.origin } }) else { return }
        editor.change { project in for (id, place) in places { project.updateObject(id) { $0.origin = place } } }
    }

    func moveOriginToMiddle() { setOrigin { $0.bounds.map { ($0.min + $0.max) / 2 } } }
    func moveOriginToBottom() { setOrigin { $0.bounds.map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) } } }

    /// A new object stands where its first part was placed. The first one of a scene belongs to the middle of the scene, as
    /// long as it is built around it.
    func settleOrigin() {
        let project = editor.project, object = project.activeObject
        let isOnlyDraft = draft?.base.isEmpty == true && object.layers.count { !$0.mesh.isEmpty } == 1
        guard editor.projectBeforeChange.activeObject.isEmpty || isOnlyDraft, let bounds = object.bounds else { return }
        var place = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.min.y, (bounds.min.z + bounds.max.z) / 2)
        if project.objects.count == 1, all(bounds.min .<= tileLength), all(bounds.max .>= -tileLength) { place = .zero }
        if place != object.origin { editor.updateObject(object.id) { $0.origin = place } }
    }

    // MARK: Actions

    func duplicateObjects() {
        guard !selection.objects.isEmpty else { return }
        selection = ModelSelection(objects: editor.duplicateObjects(selection.objects))
    }

    func copyObjects() { if !selection.objects.isEmpty { editor.copyObjects(selection.objects) } }

    func pasteObjects() {
        let pasted = editor.pasteObjects()
        if !pasted.isEmpty { select(objects: pasted) }
    }

    /// Selects whole objects, whatever tool was active before.
    func select(objects: Set<UUID>) {
        tool = .select
        elementKind = .object
        selection = ModelSelection(objects: objects)
    }

    func deleteObjects() {
        guard !selection.objects.isEmpty else { return }
        editor.deleteObjects(selection.objects)
        // Nothing is selected afterward, so that deleting once more does no harm.
        selection = ModelSelection()
    }

    func mirrorObjects(axis: Int) {
        guard let origin = objectOrigin else { return }
        var scale = SIMD3<Float>.one
        scale[axis] = -1
        editor.transformObjects(selection.objects, by: .around(origin, simd_float4x4(scale: scale)))
    }

    /// Makes one object out of several.
    func joinObjects() {
        let ids = chosenObjects.map(\.id)
        guard ids.count > 1 else { return }
        editor.change { $0.joinObjects(ids) }
        editor.validate()
        selection = ModelSelection(objects: [editor.project.activeObjectID])
    }

    /// Makes an object of its own out of the selected tiles, which stands where they were.
    func moveSelectionToNewObject() {
        guard let layer = editor.activeLayer, let index = editor.project.layerIndex(layer.id), !selection.faces.isEmpty else { return }
        let faces = selection.faces
        var mesh = layer.mesh.extracting(faces)
        guard let bounds = mesh.bounds else { return }
        mesh.edit { vertices, faces in
            // Bones stay with the old object.
            for index in vertices.indices { vertices[index] = Vertex(position: vertices[index].position) }
            for index in faces.indices { faces[index].bone = -1 }
        }
        editor.change { project in
            var object = SceneObject.empty(named: project.freeObjectName())
            object.origin = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.min.y, (bounds.min.z + bounds.max.z) / 2)
            object.layers[0].mesh = mesh
            project.layers[index].mesh.removeFaces(faces)
            project.add(object)
        }
        editor.activeLayerID = nil
        editor.validate()
        elementKind = .object
        selection = ModelSelection(objects: [editor.project.activeObjectID])
    }
}
