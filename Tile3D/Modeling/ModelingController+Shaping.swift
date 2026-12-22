import SwiftUI
import simd

extension ModelingController {
    // MARK: Handles

    /// The handles of the selection, or nil when there is nothing to take hold of.
    var gizmo: TransformGizmo? {
        guard tool == .select, !selection.isEmpty, let layer = editor.activeLayer, layer.isEditable else { return nil }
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

    func beginShaping(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ touch: CanvasTouch) {
        guard let mesh = editor.activeLayer?.mesh else { return }
        editor.beginChange()
        currentMove = .identity
        if case .pull(let index) = handle {
            stroke = .pull(index, gizmo, start: touch.ray, meshPull(mesh))
        } else {
            let points = selectedVertices(in: mesh)
            var faces = mesh.faces(using: points)
            // Tiles that move or turn as a whole keep their shape.
            if case .stretch = handle {} else { faces.removeAll { mesh.faces[$0].indices.allSatisfy(points.contains) } }
            stroke = .gizmo(handle, gizmo, start: touch.ray, base: mesh, points: points.sorted(), faces: faces)
        }
    }

    func transform(_ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, from start: Ray, base: Mesh, points: [Int], faces: [Int], _ touch: CanvasTouch) {
        // Blocky building turns in blocky steps.
        let turn: Float = snapStep == 0 ? 0 : settings.snapsToTile ? .pi / 4 : .pi / 12
        let (change, center) = gizmo.change(handle, from: start, to: touch.ray, camera: touch.camera, step: snapStep, turn: turn)
        let step = snapStep, isSinglePoint = points.count == 1
        var mesh = base
        mesh.updateVertices(points) { _, vertex in
            vertex.position = change.apply(to: vertex.position, around: center, axes: [.right, .up, .forward])
            // A single point lands on the grid itself, wherever it was before.
            guard isSinglePoint else { return }
            for axis in 0..<3 where change.translation[axis] != 0 { vertex.position[axis] = vertex.position.snapped(to: step)[axis] }
        }
        mesh.chooseDiagonals(of: faces)
        editor.changeMesh { $0 = mesh }
        currentMove = simd_float4x4(translation: center + change.translation) * simd_float4x4(simd_quatf(angle: change.angle, axis: change.axis))
            * simd_float4x4(scale: change.scale) * simd_float4x4(translation: -center)
        dragLabel = label(for: change, handle, extent: gizmo.extent)
    }

    private func label(for change: Gizmo.Change, _ handle: TransformGizmo.Handle, extent: SIMD3<Float>) -> String {
        switch handle {
        case .move, .slide, .pull:
            let parts = (0..<3).filter { abs(change.translation[$0]) > 1e-5 }
            guard !parts.isEmpty else { return pixels(0) }
            return parts.map { "\(["X", "Y", "Z"][$0]) \(pixels(change.translation[$0]))" }.joined(separator: "  ")
        case .turn:
            return Measurement(value: Double(change.angle * 180 / .pi), unit: UnitAngle.degrees)
                .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .stretch(let axis): return pixels(extent[axis] * change.scale[axis])
        }
    }

    // MARK: Pulling

    func drag(_ pull: MeshPull, _ index: Int, _ gizmo: TransformGizmo, from start: Ray, _ touch: CanvasTouch) {
        let distance = settled(gizmo.distance(ofPull: index, from: start, to: touch.ray)), offset = gizmo.pulls[index] * distance
        guard offset != currentMove.translation else { return }
        apply(pull, by: offset)
        currentMove = simd_float4x4(translation: offset)
        dragLabel = pixels(distance)
    }

    private func meshPull(_ mesh: Mesh) -> MeshPull {
        selection.faces.isEmpty
            ? MeshPull(mesh, edges: selection.edges, tile: tileLength) : MeshPull(mesh, faces: selection.faces, tile: tileLength)
    }

    private func apply(_ pull: MeshPull, by offset: SIMD3<Float>) {
        let result = pull.moved(by: offset)
        editor.changeMesh { $0 = result.mesh }
        selection = ModelSelection(faces: result.faces, edges: result.edges)
    }

    /// Pulls the selection out by one tile.
    func extrude() {
        guard let direction = gizmo?.pulls.first, let mesh = editor.activeLayer?.mesh else { return }
        inOneStep { apply(meshPull(mesh), by: direction * tileLength) }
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

    func finishShaping() {
        if case .gizmo = stroke { weldSelection() }
        isSelectionUsed = true
        if let move = repeatableMove { repeatableMove = currentMove * move }
        currentMove = .identity
    }

    // MARK: Actions

    /// Runs several changes as one step that can be undone.
    private func inOneStep(_ body: () -> Void) {
        editor.beginChange()
        body()
        editor.endChange()
        remember()
        isSelectionUsed = true
    }

    func deleteSelection() {
        if draft != nil { return removeDraft() }
        guard !selection.isEmpty else { return }
        let selection = selection
        editor.changeMesh { mesh in
            if !selection.faces.isEmpty { mesh.removeFaces(selection.faces) }
            if !selection.points.isEmpty { mesh.removeVertices(selection.points) }
            if !selection.edges.isEmpty {
                mesh.removeFaces(Set(mesh.faces.indices.filter { !selection.edges.isDisjoint(with: mesh.faces[$0].edges) }))
            }
        }
        clearSelection()
    }

    /// Leaves a copy in the same place, ready to be dragged away.
    func duplicateSelection() {
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty else { return }
        let copy = mesh.extracting(selection.faces)
        editor.changeMesh { $0.append(copy) }
        selection.faces = Set(mesh.faces.count..<mesh.faces.count + copy.faces.count)
        repeatableMove = .identity
    }

    var canRepeat: Bool { repeatableMove.map { $0 != .identity } ?? false && !selection.faces.isEmpty }

    /// Copies the selection once more and moves the copy the way the last one went.
    func repeatCopy() {
        guard let move = repeatableMove, let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty else { return }
        var copy = mesh.extracting(selection.faces)
        copy.updateVertices(copy.vertices.indices) { _, vertex in vertex.position = move.transform(point: vertex.position) }
        let first = mesh.faces.count
        inOneStep {
            editor.changeMesh { $0.append(copy) }
            selection.faces = Set(first..<first + copy.faces.count)
            weldSelection()
        }
    }

    func flipSelection() {
        let faces = selection.faces
        editor.changeMesh { $0.flip(faces) }
        remember()
    }

    /// Mirrors the selected tiles across an axis through their middle.
    func mirrorSelection(axis: Int) {
        guard let bounds = selectionBounds, let mesh = editor.activeLayer?.mesh else { return }
        let middle = (bounds.min + bounds.max) / 2, points = selectedVertices(in: mesh), faces = selection.faces
        inOneStep {
            editor.changeMesh { mesh in
                mesh.updateVertices(points) { _, vertex in vertex.position[axis] = 2 * middle[axis] - vertex.position[axis] }
                mesh.flip(faces)
            }
            weldSelection()
        }
    }

    /// Joins the selected points in their middle.
    func mergeSelection() {
        guard let bounds = selectionBounds, let mesh = editor.activeLayer?.mesh else { return }
        let points = selectedVertices(in: mesh)
        let middle = ((bounds.min + bounds.max) / 2).snapped(to: pixelStep)
        inOneStep {
            editor.changeMesh { mesh in
                let faces = mesh.faces(using: points)
                mesh.updateVertices(points) { _, vertex in vertex.position = middle }
                mesh.chooseDiagonals(of: faces)
            }
            weldSelection()
        }
    }

    /// Moves every selected point to the nearest grid step.
    func snapSelection() {
        guard let mesh = editor.activeLayer?.mesh else { return }
        let step = snapStep > 0 ? snapStep : 1 / Float(editor.project.pixelsPerUnit), points = selectedVertices(in: mesh)
        inOneStep {
            editor.changeMesh { $0.updateVertices(points) { _, vertex in vertex.position = vertex.position.snapped(to: step) } }
            weldSelection()
        }
    }

    /// Moves the selected points into one plane.
    func flattenSelection() {
        guard let bounds = selectionBounds, let mesh = editor.activeLayer?.mesh else { return }
        let points = selectedVertices(in: mesh), extent = bounds.max - bounds.min
        var normal = selection.faces.reduce(SIMD3<Float>.zero) { $0 + mesh.normal(of: $1) }.normalizedOrZero
        if normal == .zero { normal = extent.x == extent.min() ? .right : extent.y == extent.min() ? .up : .forward }
        var place = points.reduce(SIMD3<Float>.zero) { $0 + mesh.position($1) } / Float(points.count)
        // Nearly straight becomes straight, at a height that lies on the grid.
        for axis in [SIMD3<Float>.right, .up, .forward] where abs(dot(normal, axis)) > 0.85 { (normal, place) = (axis, place.snapped(to: pixelStep)) }
        inOneStep {
            editor.changeMesh { mesh in
                mesh.flatten(points, at: place, normal: normal)
                mesh.chooseDiagonals(of: mesh.faces(using: points))
            }
            weldSelection()
        }
    }

    // MARK: Edges

    /// Selected edges with a tile on one side only. Stays the same during a stroke, when nobody can use it.
    private var borderEdges: [Edge] {
        guard let mesh = editor.activeLayer?.mesh, elementKind == .edge, selection.edges.count < 512 else { return [] }
        if case .none = stroke {} else { return cache.borderEdges }
        let table = cache.edgeTable(of: mesh)
        cache.borderEdges = selection.edges.filter { table.uses(of: $0).count == 1 }
        return cache.borderEdges
    }

    var canFill: Bool { !borderEdges.isEmpty }
    var canBridge: Bool { borderEdges.count > 1 && borderEdges.count == selection.edges.count }
    var canBevel: Bool { selection.edges.count > borderEdges.count }

    /// Closes the holes that the selected edges belong to.
    func fillSelection() {
        let borders = borderEdges.sorted { ($0.a, $0.b) < ($1.a, $1.b) }, tile = tileLength
        var made: Set<Int> = []
        inOneStep {
            editor.changeMesh { mesh in
                for edge in borders { if let hole = mesh.hole(at: edge) { made.formUnion(mesh.fill(hole, tile: tile)) } }
            }
        }
        if !made.isEmpty { selectNewFaces(made) }
    }

    /// Connects two lines of outer edges with tiles.
    func bridgeSelection() {
        let edges = selection.edges, tile = tileLength
        var made: Set<Int> = []
        inOneStep { editor.changeMesh { made = $0.bridge(edges, tile: tile) } }
        if !made.isEmpty { selectNewFaces(made) }
    }

    func bevelSelection() {
        let edges = selection.edges, pixel = 1 / Float(editor.project.pixelsPerUnit)
        let amount = max((tileLength / 4 / pixel).rounded(), 1) * pixel
        editor.changeMesh { $0.bevel(edges, by: amount) }
        selection = ModelSelection()
    }

    private func selectNewFaces(_ faces: Set<Int>) {
        selection = ModelSelection()
        elementKind = .face
        selection.faces = faces
    }

    // MARK: Layers and points

    func moveSelectionToNewLayer() {
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty, let index = editor.project.layerIndex(editor.activeLayer?.id) else { return }
        let faces = selection.faces
        var layer = ModelLayer(name: String(localized: "Layer \(editor.project.layers.count + 1)"))
        layer.mesh = mesh.extracting(faces)
        editor.change { project in
            project.layers[index].mesh.removeFaces(faces)
            project.layers.insert(layer, at: index + 1)
        }
        editor.activeLayerID = layer.id
        selection = ModelSelection(faces: Set(layer.mesh.faces.indices))
    }

    private func weldSelection() {
        let old = selection
        var map: (vertices: [Int], faces: [Int?]) = ([], [])
        editor.changeMesh { map = $0.weld() }
        guard !map.vertices.isEmpty else { return }
        var next = ModelSelection()
        next.faces = Set(old.faces.compactMap { map.faces[$0] })
        next.points = Set(old.points.map { map.vertices[$0] }.filter { $0 >= 0 })
        next.edges = Set(old.edges.compactMap { edge in
            let a = map.vertices[edge.a], b = map.vertices[edge.b]
            return a >= 0 && b >= 0 && a != b ? Edge(a, b) : nil
        })
        selection = next
    }
}

private extension Float {
    func rounded(to step: Float) -> Float { (self / step).rounded() * step }
}
