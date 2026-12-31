import SwiftUI
import simd

extension ModelingController {
    /// The place where a touch meets the model.
    struct Hit {
        var object: UUID
        var layer: UUID
        var mesh: Mesh
        /// What can be seen of the layer. Whoever looks for more tiles looks in here.
        var seen: SeenMesh
        var tile: TileHit
        var face: Int { tile.face }
        var distance: Float { tile.distance }
        var point: SIMD3<Float>
        /// The side of the face that the viewer sees.
        var normal: SIMD3<Float>

        init(_ layer: ModelLayer, _ seen: SeenMesh, of object: UUID, _ tile: TileHit, along ray: Ray) {
            (self.object, self.layer, mesh, self.seen, self.tile) = (object, layer.id, layer.mesh, seen, tile)
            point = ray.point(at: tile.distance)
            normal = layer.mesh.normal(of: tile.face)
            if dot(normal, ray.direction) > 0 { normal = -normal }
        }
    }

    /// Whether a collision is in hand. Tools only work on collisions then, and never on them otherwise.
    var editsCollision: Bool { editor.activeLayer?.isCollision == true }

    /// Things can stand on the tiles of a level, and it can be taken as a whole. Nothing else can be done with it here.
    func canReach(_ layer: ModelLayer) -> Bool {
        (layer.isEditable || layer.isReachable && (selectsObjects || tool == .stamp) || buildsOn(layer)) && layer.isCollision == editsCollision
            && editor.project.activeObject.isVisible && !editor.isolation.hides(layer.id, of: editor.project.activeObjectID)
    }

    /// Whether new tiles and shapes go on from the surface of a layer. Everything that people see is something to build on, also when it is locked,
    /// because nothing happens to it.
    func buildsOn(_ layer: ModelLayer) -> Bool { editor.mode == .model && tool.places && layer.isVisible && !layer.isFolder }

    /// Why nobody can change the tiles of the layer in hand. Nil when that is possible, and for folders, which have none.
    var obstacle: Editor.Notice? {
        guard let layer = editor.activeLayer, !layer.isFolder else { return nil }
        if !editor.project.activeObject.isVisible { return Editor.Notice(text: "This layer is hidden", symbol: "eye.slash") }
        return !layer.isMovable ? .cannotChange(layer) : layer.isMade ? .belongsToLevel : nil
    }

    /// The same for single points, edges and faces. A shape has to become ordinary tiles for that. Where somebody has to agree first, the action
    /// goes on afterwards.
    func canEdit(then action: @escaping () -> Void = {}) -> Bool { canChange() && editor.canEditTiles(of: Set([editor.activeLayer?.id].compactMap(\.self)), then: action) }

    /// Whether the tiles of the layer in hand can be changed. When they cannot, a note says why, because nothing else happens then.
    func canChange() -> Bool {
        guard let obstacle else { return true }
        editor.notice = obstacle
        return false
    }

    /// What can be seen of the layer in hand, or the part of it that somebody has chosen.
    var seenLayer: SeenMesh? {
        guard let layer = editor.activeLayer else { return nil }
        guard scope.heldLayer == layer.id else { return editor.isolation.seen(layer) }
        let outside = scope.hiddenTiles(of: layer.id, layer.mesh), hidden = editor.isolation.hiddenTiles(of: layer.id, layer.mesh)
        guard hidden.count == outside.count, hidden.contains(true) else { return scope.seen(layer) }
        let all = zip(outside, hidden).map { $0 || $1 }
        if let known = cache.narrowed, known.revision == layer.mesh.revision, known.isHidden == all { return known.seen }
        let seen = SeenMesh(layer.mesh, hiding: all)
        cache.narrowed = (layer.mesh.revision, all, seen)
        return seen
    }

    /// Lets points, edges and tiles only come from one part of a layer.
    func hold(_ tiles: Set<Int>, of layer: UUID) {
        editor.activateLayer(layer)
        clearSelection()
        guard let layer = editor.activeLayer, layer.isEditable else { return }
        if tiles.count < layer.mesh.faces.count { scope.hold(tiles, of: layer) }
    }

    /// Leaves out everything that is hidden right now.
    func seen(_ selection: ModelSelection) -> ModelSelection {
        guard editor.isolation.isActive || scope.isActive, let seen = seenLayer, seen.isPart else { return selection }
        var result = selection
        result.faces = selection.faces.filter(seen.contains(face:))
        result.points = selection.points.filter(seen.contains(point:))
        if !selection.edges.isEmpty { result.edges.formIntersection(seen.edges) }
        return result
    }

    /// The closest surface of the active object.
    func hit(_ touch: CanvasTouch) -> Hit? {
        let ray = touch.ray
        var best: (layer: ModelLayer, seen: SeenMesh, tile: TileHit)?
        // What a collision is built on can be the model, but a tool that changes surfaces must not touch that.
        for layer in editor.project.layers where canReach(layer) || editsCollision && buildsOn(layer) {
            let seen = editor.isolation.seen(layer)
            if let hit = seen.hit(ray), hit.shows(over: best?.tile) { best = (layer, seen, hit) }
        }
        return best.map { Hit($0.layer, $0.seen, of: editor.project.activeObjectID, $0.tile, along: ray) }
    }

    /// Tells where the tiles of a level can be changed when a finger has come to one of them. Returns whether it has.
    func meetsLevel(_ touch: CanvasTouch) -> Bool {
        guard !selectsObjects, !editsCollision, !tool.places, tool != .stamp else { return false }
        let ray = touch.ray, own = sceneHit(touch)?.distance ?? .infinity
        let isLevel = editor.visibleProject.objects.contains { object in
            object.isVisible && object.layers.contains { $0.level != nil && $0.isVisible && ($0.mesh.hit(ray)?.distance ?? .infinity) < own }
        }
        if isLevel { editor.notice = .belongsToLevel }
        return isLevel
    }

    /// A locked layer that a touch comes to before anything that the tool could change. It covers what is behind it. For selecting, locked
    /// things are out of the way, unless they are in hand.
    func lockedLayer(_ touch: CanvasTouch) -> ModelLayer? {
        guard !selectsObjects, !tool.places, tool != .stamp else { return nil }
        let active = editor.activeLayer?.id, locked = editor.visibleProject.objects.filter(\.isVisible).flatMap(\.layers).filter { layer in
            layer.isLocked && layer.isVisible && layer.isCollision == editsCollision && (tool != .select || layer.id == active)
        }
        guard !locked.isEmpty else { return nil }
        let ray = touch.ray, own = sceneHit(touch)?.distance ?? .infinity
        return locked.first { ($0.mesh.hit(ray)?.distance ?? .infinity) < own }
    }

    /// Says so when a finger has come to locked tiles. Returns whether it has.
    func meetsLocked(_ touch: CanvasTouch) -> Bool {
        guard let layer = lockedLayer(touch) else { return false }
        editor.notice = .cannotChange(layer)
        return true
    }

    // MARK: State

    func clearSelection() {
        repeatableMove = nil
        isSelectionUsed = false
        if !selection.isEmpty { selection = ModelSelection() }
    }

    /// Notes what belongs to the current version of the model.
    func remember() {
        guard !takesWhole, let revision = editor.activeLayer?.mesh.revision else { return }
        knownSelections.set(selection, for: revision)
        if let placedShape { knownShapes.set(placedShape, for: revision) }
    }

    func convertSelection(from old: ElementKind) {
        guard !selection.isEmpty else { return }
        if selection.isWhole { return selection = wholeObject(as: elementKind) }
        guard let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return }
        let points = selectedVertices(in: mesh)
        var next = ModelSelection()
        switch elementKind {
        case .point: next.points = points
        case .edge: next.edges = Set(cache.edges(of: seen).filter { points.contains($0.a) && points.contains($0.b) })
        case .face: next.faces = Set(mesh.faces.indices.filter { mesh.faces[$0].indices.allSatisfy(points.contains) })
        case .object:
            next.faces = seen.connected(to: Set(mesh.faces(using: points)))
            // All of its parts are the same as the whole thing.
            if !editsCollision, next.faces.count == mesh.faces.count { next = wholeObject(as: .object) }
        }
        selection = self.seen(next)
    }

    func selectedVertices(in mesh: Mesh) -> Set<Int> { selection.vertices(in: mesh) }

    var selectionBounds: BoundingBox? {
        if takesWhole { return objectBounds }
        guard !selection.isEmpty, let mesh = editor.activeLayer?.mesh else { return nil }
        return mesh.bounds(of: selectedVertices(in: mesh))
    }

    /// The selected tiles as a mesh of their own.
    var selectedMesh: Mesh? {
        guard !selection.faces.isEmpty else { return nil }
        return editor.activeLayer?.mesh.extracting(selection.faces)
    }

    // MARK: Tapping

    func select(_ touch: CanvasTouch) {
        if elementKind == .object, !editsCollision { return sceneHit(touch).map(goInside) ?? clearSelection() }
        // Taps gather things until something is done with them. After that, a tap starts over.
        var next = isSelectionUsed ? ModelSelection() : selection
        var hit = hit(touch)
        if let other = sceneHit(touch), other.object != editor.project.activeObjectID, !isNearSelectable(touch, blockedAt: other.distance) {
            enter(other)
            (hit, next) = (other, ModelSelection())
        }
        if let hit, hit.layer != editor.activeLayer?.id {
            next = ModelSelection()
            editor.activeLayerID = hit.layer
        } else if let hit, scope.isActive, seenLayer?.contains(face: hit.face) == false, elementKind == .face || !isNearSelectable(touch, blockedAt: hit.distance) {
            // Another part that is touched is in hand from then on, like another layer would be.
            hold(hit.seen.connected(to: hit.face), of: hit.layer)
            next = ModelSelection()
        } else if hit == nil, scope.isActive, selection.isEmpty {
            // Beside everything, there is no part that could be meant.
            scope.end()
        }
        switch elementKind {
        case .face:
            guard let hit else { return clearSelection() }
            if isSecondTap(on: [hit.layer, hit.face] as [AnyHashable]) {
                next.faces.formUnion(hit.seen.connected(to: hit.face))
            } else {
                let picture = hit.mesh.picture(around: hit.face, on: editor.project.sheets).filter(hit.seen.contains(face:))
                if next.faces.isSuperset(of: picture) { next.faces.subtract(picture) } else { next.faces.formUnion(picture) }
            }
            if next.faces.contains(hit.face) { editor.activeSheetID = hit.mesh.faces[hit.face].sheet }
        case .edge:
            guard let seen = seenLayer, let edge = nearestEdge(touch, blockedAt: hit?.distance) else { return clearSelection() }
            if isSecondTap(on: edge) { next.edges.formUnion(seen.edgeLoop(through: edge)) } else { next.edges.formSymmetricDifference([edge]) }
        case .point:
            guard let mesh = editor.activeLayer?.mesh, let seen = seenLayer, let point = nearestPoint(touch, blockedAt: hit?.distance) else { return clearSelection() }
            if isSecondTap(on: point) {
                next.points.formUnion(mesh.vertices(of: seen.connected(to: Set(mesh.faces(using: [point])))))
            } else {
                next.points.formSymmetricDifference([point])
            }
        case .object:
            guard let hit else { return clearSelection() }
            next = ModelSelection(faces: hit.seen.connected(to: hit.face))
        }
        repeatableMove = nil
        isSelectionUsed = false
        selection = next
    }

    /// Whether the finger is meant for a point or an edge of the active object, although something else is behind it.
    private func isNearSelectable(_ touch: CanvasTouch, blockedAt blocked: Float) -> Bool {
        switch elementKind {
        case .point: nearestPoint(touch, blockedAt: blocked) != nil
        case .edge: nearestEdge(touch, blockedAt: blocked) != nil
        case .face, .object: false
        }
    }

    private func isSecondTap(on element: AnyHashable) -> Bool {
        let isSecond = lastTap.map { $0.element == element && Date.now.timeIntervalSince($0.time) < 0.35 } ?? false
        lastTap = isSecond ? nil : (element, .now)
        if isSecond { joinsSelections = true }
        return isSecond
    }

    /// Something close to a finger: how far it is from there on the screen, and how far from the camera.
    private struct Near<Thing> {
        var thing: Thing
        var gap: CGFloat
        var depth: Float

        init(_ thing: Thing, _ gap: CGFloat, _ place: SIMD3<Float>, _ touch: CanvasTouch) {
            (self.thing, self.gap, depth) = (thing, gap, dot(place - touch.ray.origin, touch.ray.direction))
        }
    }

    /// What a finger means of everything that is close to it. Of two that are about as close, that is the one in front. Things behind the model
    /// give way to all others, and a finger has to be right on them.
    private func meant<Thing>(_ near: [Near<Thing>], blockedAt blocked: Float?) -> Thing? {
        guard let front = near.map(\.depth).min() else { return nil }
        var best: (thing: Thing, score: CGFloat)?
        for next in near {
            let isCovered = next.depth > (blocked ?? .infinity) + tileLength * 0.3
            guard !isCovered || selectsThrough && next.gap < 16 else { continue }
            let score = isCovered ? next.gap * 1.5 + 12 : next.gap + CGFloat(min((next.depth - front) / tileLength, 1)) * 6
            if score < best?.score ?? .infinity { best = (next.thing, score) }
        }
        return best?.thing
    }

    private func nearestPoint(_ touch: CanvasTouch, blockedAt blocked: Float?) -> Int? {
        guard obstacle == nil, let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return nil }
        var near: [Near<Int>] = []
        for (index, vertex) in mesh.vertices.enumerated() where seen.contains(point: index) {
            guard let place = touch.camera.project(vertex.position, in: touch.size) else { continue }
            let gap = hypot(place.x - touch.location.x, place.y - touch.location.y)
            if gap < 28 { near.append(Near(index, gap, vertex.position, touch)) }
        }
        return meant(near, blockedAt: blocked)
    }

    private func nearestEdge(_ touch: CanvasTouch, blockedAt blocked: Float?) -> Edge? {
        guard obstacle == nil, let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return nil }
        let places = mesh.vertices.map { touch.camera.project($0.position, in: touch.size) }
        var near: [Near<Edge>] = []
        for edge in cache.edges(of: seen) {
            guard let a = places[edge.a], let b = places[edge.b] else { continue }
            let along = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length = max(along.x * along.x + along.y * along.y, 0.001)
            let share = min(max(((touch.location.x - a.x) * along.x + (touch.location.y - a.y) * along.y) / length, 0), 1)
            let gap = hypot(a.x + along.x * share - touch.location.x, a.y + along.y * share - touch.location.y)
            if gap < 24 { near.append(Near(edge, gap, simd_mix(mesh.position(edge.a), mesh.position(edge.b), SIMD3(repeating: Float(share))), touch)) }
        }
        return meant(near, blockedAt: blocked)
    }

    // MARK: Dragging a box

    func beginSelecting(_ touch: CanvasTouch) {
        if let gizmo = handles(touch.camera, touch.size), let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size) {
            return movesOrigin ? beginOrigin(handle, gizmo, touch) : beginTransforming(handle, gizmo, touch)
        }
        // What is only there in part cannot be taken as a whole.
        let hasHidden = !editor.isolation.showsAll(ofObject: editor.project.activeObjectID)
        boxTakesParts = takesParts || editsCollision || hasHidden
        if selectsObjects, editsCollision || hasHidden {
            selection = ModelSelection()
        } else if selectsObjects {
            objectSpots = objectSpots(touch)
            // A box always takes whole objects.
            stroke = .marquee(from: touch.location, to: touch.location, kept: ModelSelection(objects: selection.objects, layers: selection.layers), map: nil)
            return
        }
        // Parts only come from the layer in hand.
        guard canChange() else { return }
        let map = selectsThrough ? nil : ScreenMap(visibleLayers, active: editor.activeLayer?.id, camera: touch.camera, size: touch.size)
        stroke = .marquee(from: touch.location, to: touch.location, kept: isSelectionUsed ? ModelSelection() : selection, map: map)
    }

    func moveMarquee(from: CGPoint, kept: ModelSelection, map: ScreenMap?, _ touch: CanvasTouch) {
        let to = touch.location
        stroke = .marquee(from: from, to: to, kept: kept, map: map)
        let area = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
        if elementKind == .object, !boxTakesParts { return selectObjects(in: area, keeping: kept) }
        guard let layer = editor.activeLayer, layer.isEditable, let seen = seenLayer else { return }
        let mesh = layer.mesh
        func isInside(_ point: SIMD3<Float>) -> Bool {
            guard let place = touch.camera.project(point, in: touch.size), area.contains(place) else { return false }
            return map?.isVisible(point) ?? true
        }
        var next = kept
        switch elementKind {
        case .face:
            next.faces.formUnion(map.map { seen.whole($0.faces(in: area, of: seen.mesh.faces.count)) } ?? Set(mesh.faces.indices.filter { seen.contains(face: $0) && isInside(mesh.center(of: $0)) }))
        case .point: next.points.formUnion(mesh.vertices.indices.filter { seen.contains(point: $0) && isInside(mesh.position($0)) })
        case .edge:
            next.edges.formUnion(cache.edges(of: seen).filter { isInside((mesh.position($0.a) + mesh.position($0.b)) / 2) })
        case .object: next.faces.formUnion(parts(of: seen, in: mesh, area, touch))
        }
        guard next != selection else { return }
        repeatableMove = nil
        isSelectionUsed = false
        selection = next
    }

    // MARK: Commands

    /// Selects tiles of the active layer, whatever tool was active before.
    func select(faces: Set<Int>) {
        tool = .select
        elementKind = .face
        scope.end()
        repeatableMove = nil
        isSelectionUsed = false
        selection = ModelSelection(faces: faces)
    }

    /// Selects all points, edges or faces of the layer or the part in hand. A tap on the canvas begins anew after that, so nobody has to take
    /// everything else out again to go on with a single one.
    func takeContents() {
        guard tool == .select, elementKind != .object, canChange() else { return }
        selectAll()
        isSelectionUsed = true
    }

    func selectAll() {
        guard let seen = seenLayer, elementKind == .object && !editsCollision || canChange() else { return }
        tool = .select
        repeatableMove = nil
        isSelectionUsed = false
        switch elementKind {
        case .face: selection = ModelSelection(faces: seen.faces)
        case .edge: selection = ModelSelection(edges: Set(seen.edges))
        case .point: selection = ModelSelection(points: seen.points)
        case .object: if editsCollision { selection = ModelSelection(faces: seen.faces) } else { selectAllObjects() }
        }
    }

    func invertSelection() {
        guard let seen = seenLayer, elementKind == .object && !editsCollision || canChange() else { return }
        switch elementKind {
        case .face: selection.faces = seen.faces.subtracting(selection.faces)
        case .edge: selection.edges = Set(seen.edges).subtracting(selection.edges)
        case .point: selection.points = seen.points.subtracting(selection.points)
        case .object where editsCollision: selection = ModelSelection(faces: selection.layers.isEmpty ? seen.faces.subtracting(selection.faces) : [])
        case .object:
            let old = selection
            selectAllObjects()
            selection = ModelSelection(
                faces: selection.faces.subtracting(old.faces), objects: selection.objects.subtracting(old.objects), layers: selection.layers.subtracting(old.layers))
            followSelection()
        }
        repeatableMove = nil
        isSelectionUsed = false
    }

    func selectConnected() {
        guard let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return }
        let faces = seen.connected(to: Set(mesh.faces(using: selectedVertices(in: mesh))))
        switch elementKind {
        case .face: selection.faces.formUnion(faces)
        case .edge: selection.edges.formUnion(faces.flatMap { mesh.faces[$0].edges })
        case .point: selection.points.formUnion(mesh.vertices(of: faces))
        case .object: break
        }
        isSelectionUsed = false
    }

    /// Extends the selection all around the model. For tiles, asking again takes the other direction.
    func selectLoop() {
        guard let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return }
        isSelectionUsed = false
        if elementKind == .edge {
            for edge in selection.edges where edge.b < mesh.vertices.count { selection.edges.formUnion(seen.edgeLoop(through: edge)) }
            return
        }
        for face in selection.faces where mesh.faces[face].count == 4 {
            let axes = Mesh.surfaceAxes(normal: mesh.normal(of: face))
            let side = mesh.position(mesh.faces[face][1]) - mesh.position(mesh.faces[face][0])
            // The side that runs up and down leads to the neighbor on the left or right.
            let upright = abs(dot(side, axes.right)) > abs(dot(side, axes.up)) ? 1 : 0
            let level = seen.faceLoop(through: face, corner: upright)
            selection.faces.formUnion(level.isSubset(of: selection.faces) ? seen.faceLoop(through: face, corner: 1 - upright) : level)
        }
    }

    func selectSameTile() { extendFaces { $0.sameTile(as: $1) } }
    func selectSameFacing() { extendFaces { $0.sameFacing(as: $1) } }
    func selectFlatArea() { extendFaces { $0.flatArea(around: $1) } }

    private func extendFaces(_ more: (SeenMesh, Int) -> Set<Int>) {
        guard let seen = seenLayer else { return }
        var result = selection.faces
        for face in selection.faces.sorted() where !result.isSuperset(of: more(seen, face)) { result.formUnion(more(seen, face)) }
        selection.faces = result
        isSelectionUsed = false
    }
}
