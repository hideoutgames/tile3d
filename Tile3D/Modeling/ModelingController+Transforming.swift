import SwiftUI
import simd

/// Everything that is done with handles: dragging them, pulling something new out of the model, and typing how far.
extension ModelingController {
    // MARK: Handles

    /// The handles of selected parts, or nil when there is nothing to take hold of.
    var gizmo: TransformGizmo? {
        guard tool == .select, !takesWhole, !selection.isEmpty, let layer = editor.activeLayer, layer.isEditable else { return nil }
        let revision = layer.mesh.revision, isCopy = repeatableMove != nil
        if let known = cache.gizmo, known.version == selectionVersion, known.revision == revision, known.isCopy == isCopy { return known.gizmo }
        var gizmo: TransformGizmo?
        if let bounds = selectionBounds {
            // A new copy is there to be moved, not to be pulled out of something.
            gizmo = TransformGizmo(
                center: (bounds.min + bounds.max) / 2, extent: bounds.max - bounds.min, pulls: isCopy ? [] : pullDirections(in: layer.mesh))
        }
        cache.gizmo = (selectionVersion, revision, isCopy, gizmo)
        return gizmo
    }

    /// The handles of whatever is selected, as they are in a view.
    func handles(_ camera: OrbitCamera, _ size: CGSize) -> TransformGizmo? {
        guard var result = selectsObjects ? objectGizmo(camera, size) : gizmo else { return nil }
        if showsWays { (result.pulls, result.mainPulls, result.onlyPulls) = (ways.all, ways.main.count, true) } else if result.hasSize { result.mode = handleMode }
        return result
    }

    /// Whether there is anything to choose between. A single point can only be moved.
    var canChooseHandles: Bool {
        guard tool == .select else { return false }
        return selectsObjects ? !movesOrigin && objectBounds.map { ($0.max - $0.min).max() > 1e-3 } ?? false : gizmo?.hasSize ?? false
    }

    /// Where something new can grow: out of the surface for tiles. Outer edges continue their surface or raise a wall.
    private func pullDirections(in mesh: Mesh) -> [SIMD3<Float>] {
        /// Around a closed shape there is no common direction.
        func common(_ directions: [SIMD3<Float>]) -> [SIMD3<Float>] {
            let middle = directions.reduce(.zero, +).normalizedOrZero
            return middle != .zero && directions.allSatisfy { dot($0, middle) > 0.5 } ? [middle] : []
        }
        if !selection.faces.isEmpty { return common(selection.faces.filter { $0 < mesh.faces.count }.map { mesh.normal(of: $0) }) }
        guard !selection.edges.isEmpty else { return [] }
        let table = cache.edgeTable(of: mesh), owners = selection.edges.map { table.uses(of: $0) }
        guard owners.allSatisfy({ $0.count == 1 }) else { return [] }
        return common(selection.edges.map { mesh.outward(of: $0, in: table) }) + common(owners.map { mesh.normal(of: $0[0].face) })
    }

    /// The step for turning by hand, or 0 when nothing snaps.
    var turnStep: Float { snapStep > 0 ? Float(settings.turnDegrees) * .pi / 180 : 0 }

    // MARK: Dragging

    func transformation(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ camera: OrbitCamera) -> Transformation? {
        let subject: Transformation.Subject
        if selectsObjects {
            subject = .whole(selection)
        } else {
            guard let mesh = editor.activeLayer?.mesh else { return nil }
            if case .pull(let index) = handle {
                // Tiles that lie along the way stay where they are, and others go on from their edges.
                let way = gizmo.pulls[index], rim = showsWays ? mesh.rim(of: selection.faces, along: way, cache.edgeTable(of: mesh)) : nil
                subject = .pull(MirroredPull(
                    mesh, faces: rim == nil ? selection.faces : [], edges: rim ?? growingEdges, along: way, tile: tileLength, mirror: mirror,
                    cutouts: rim == nil ? mesh.cutouts(among: selection.faces, on: editor.project.sheets) : []))
            } else {
                var keepsShape = true
                if case .stretch = handle { keepsShape = false }
                // A copy that has not been moved yet lies on top of what it was made from, and gets its twin on the way.
                subject = .points(PointMove(mesh, selectedVertices(in: mesh), keepsShape: keepsShape, mirror: repeatableMove == .identity ? nil : mirror, clipping: clippedTileSizes))
            }
        }
        return Transformation(subject, handle, gizmo, camera, pixelsPerUnit: editor.project.pixelsPerUnit, earlier: repeatableMove)
    }

    func beginTransforming(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ touch: CanvasTouch) {
        guard selectsObjects || canEdit() else { return }
        var gizmo = gizmo
        if handle == .scale { gizmo.heldKnob = gizmo.scaleKnob(touch.camera, touch.size)?.place }
        guard let transformation = transformation(handle, gizmo, touch.camera) else { return }
        if !selectsObjects { editor.beginChange(transformation.stepName) }
        stroke = .transform(transformation, from: touch.ray)
    }

    func moveTransforming(_ transformation: Transformation, from start: Ray, _ touch: CanvasTouch) {
        var next = transformation
        if case .pull(let index) = next.handle {
            var distance = settled(next.gizmo.distance(ofPull: index, from: start, to: touch.ray))
            guard case .pull(let pull) = next.subject else { return }
            // Every way has an arrow of its own, so none of them goes back over what is there.
            if next.gizmo.onlyPulls, !pull.pullsFaces { distance = max(distance, 0) }
            next.change.translation = pull.held(next.gizmo.pulls[index] * distance)
        } else {
            next.follow(from: start, to: touch.ray, camera: touch.camera, step: snapStep, turn: turnStep)
        }
        // Between two steps nothing has to be built again.
        guard next.change != transformation.change else { return }
        stroke = .transform(next, from: start)
        show(next)
        dragLabel = next.label
    }

    /// Shows a change, starting from how things were before it.
    func show(_ transformation: Transformation) {
        switch transformation.subject {
        case .whole: objectMove = transformation.matrix
        case .points(let move):
            let change = transformation.change, center = transformation.center
            show(move, isNewCopy: transformation.earlier == .identity) { change.apply(to: $0, around: center, axes: [.right, .up, .forward]) }
        case .pull(let pull): apply(pull, by: transformation.change.translation)
        }
    }

    /// Shows points at another place. A copy that has not been moved yet gets its twin on the other side of the mirror now.
    func show(_ move: PointMove, isNewCopy: Bool, _ change: (SIMD3<Float>) -> SIMD3<Float>) {
        var mesh = move.moved(change)
        if isNewCopy, let mirror { mesh.append(mesh.extracting(selection.faces).missing(across: mirror, bones: bones)) }
        editor.changeMesh { $0 = mesh }
    }

    /// Points stay at their new place. The way is nil when they were not only moved.
    func settle(_ move: PointMove, by way: SIMD3<Float>?) {
        // Whoever moves the whole model moves its mirror as well.
        if move.points.count == move.mesh.vertices.count { editor.mirror.follow(way) }
        weldSelection()
        isSelectionUsed = true
    }

    /// Makes a change that is shown a step of its own.
    func finishTransforming(_ transformation: Transformation) {
        switch transformation.subject {
        case .whole(let things):
            (objectMove, cache.grownShapes) = (nil, nil)
            editor.transform(things, by: transformation.matrix, transformation.stepName)
        case .points, .pull:
            guard transformation.isApplied else { return editor.cancelChange() }
            if case .points(let move) = transformation.subject {
                let isMove = transformation.change == Gizmo.Change(translation: transformation.change.translation)
                settle(move, by: isMove ? transformation.change.translation : nil)
            }
            isSelectionUsed = true
            if let earlier = transformation.earlier { repeatableMove = transformation.matrix * earlier }
            editor.endChange()
        }
        guard transformation.isApplied else { return }
        lastTransformation = transformation
        lastTransformation?.step = editor.changeCount
    }

    // MARK: Typing

    /// The last change, for as long as nothing else has happened.
    var adjustableTransformation: Transformation? {
        guard tool == .select, !isDrawing, !movesOrigin, let last = lastTransformation, last.step == editor.changeCount else { return nil }
        return last
    }

    /// Asks for the numbers of a handle without dragging it.
    func prepare(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ camera: OrbitCamera) {
        lastTransformation = transformation(handle, gizmo, camera)
        lastTransformation?.step = editor.changeCount
    }

    /// Goes exactly as far as someone typed, and tells how far that was in the end. It replaces the change before, so that all of this stays
    /// one step.
    @discardableResult
    func setAmount(_ value: Double, at index: Int) -> Double {
        guard var next = adjustableTransformation else { return value }
        let old = next
        next.set(value, at: index)
        guard next.change != old.change else { return next.amounts[index].value }
        if old.isApplied { editor.takeBackLastChange() }
        if next.isApplied {
            if !selectsObjects { editor.beginChange(next.stepName) }
            show(next)
            finishTransforming(next)
            remember()
        }
        next.step = editor.changeCount
        lastTransformation = next
        return next.amounts[index].value
    }

    // MARK: Pulling

    private func apply(_ pull: MirroredPull, by offset: SIMD3<Float>) {
        let result = pull.moved(by: offset)
        /// Whoever has pulled at points goes on with points.
        func taken(_ faces: Set<Int>, _ edges: Set<Edge>) -> ModelSelection {
            elementKind == .point ? ModelSelection(points: Set(edges.flatMap { [$0.a, $0.b] })) : ModelSelection(faces: faces, edges: edges)
        }
        editor.changeMesh { $0 = result.mesh }
        // The same goes for tiles that others have gone on from.
        guard elementKind == .point || elementKind == .edge || pull.pullsFaces else { return selection = ModelSelection(faces: result.mesh.tiles(before: result.edges, along: pull.direction)) }
        selection = taken(result.faces, result.edges)
        cache.twins = (ModelingCache.TwinKey(version: selectionVersion, revision: result.mesh.revision, mirror: mirror), taken(result.otherFaces, result.otherEdges))
    }

    /// Snaps a distance, and holds on to whole tiles a little longer than to other steps.
    private func settled(_ distance: Float) -> Float {
        let step = snapStep, tile = tileLength
        guard step > 0 else { return distance }
        let near = (distance / tile).rounded() * tile, rest = distance - near
        if tile > step * 6 {
            if abs(rest) < step * 1.25 { return near }
            if abs(rest) < step * 3 { return near + (copysign(step * 0.5, rest) + (rest - copysign(step * 1.25, rest)) * 1.43).rounded(to: step) }
        }
        return near + rest.rounded(to: step)
    }
}

private extension Float {
    func rounded(to step: Float) -> Float { (self / step).rounded() * step }
}
