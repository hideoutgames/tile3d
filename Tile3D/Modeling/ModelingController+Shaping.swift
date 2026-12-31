import SwiftUI
import simd

extension ModelingController {
    // MARK: Actions

    /// Runs several changes as one step that can be undone. If they change nothing, there is no step.
    func inOneStep(_ name: StepName? = nil, _ body: () -> Void) {
        editor.beginChange(name)
        body()
        endChange()
        remember()
        isSelectionUsed = true
    }

    func deleteSelection() {
        if draft != nil { return removeDraft() }
        if selectsObjects { return deleteWhole() }
        guard !selection.isEmpty, canEdit(then: { self.deleteSelection() }), let layer = editor.activeLayer else { return }
        // Tiles that nobody can see stay, although they may share a point.
        let tiles = touchedTiles.subtracting(hiddenTiles(of: layer.mesh, layer: layer.id)), all = everywhere, mirror = mirror
        editor.changeMesh(.delete) { mesh in
            guard all.faces.isEmpty else { return mesh.removeFaces(tiles) }
            // Without a point, those around it are joined. The same goes for edges that nothing but themselves needs, such as a cut that goes all around.
            let points = all.points.isEmpty ? mesh.points(onlyOn: all.edges, among: tiles) : all.points
            let rest = all.points.isEmpty ? tiles.filter { face in mesh.faces[face].edges.contains { all.edges.contains($0) && !points.contains($0.a) && !points.contains($0.b) } } : []
            guard !rest.isEmpty else { return mesh.dissolve(points, among: tiles, mirror: mirror) }
            mesh.removeFaces(tiles)
        }
        clearSelection()
    }

    /// The tiles that the selection is about, on all sides of the mirror: selected ones, and those that use a selected edge or point.
    var touchedTiles: Set<Int> {
        guard let mesh = editor.activeLayer?.mesh else { return [] }
        let selection = everywhere
        var result = selection.faces
        if !selection.points.isEmpty { result.formUnion(mesh.faces(using: selection.points)) }
        if !selection.edges.isEmpty { result.formUnion(mesh.faces.indices.filter { !selection.edges.isDisjoint(with: mesh.faces[$0].edges) }) }
        return result
    }

    /// Leaves a copy in the same place, ready to be dragged away. The next copies can go on the way that one was moved. Copies of objects are linked.
    func duplicateSelection() {
        if selectsObjects { return duplicateWhole() }
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty, canEdit(then: { self.duplicateSelection() }) else { return }
        var copy = mesh.extracting(selection.faces)
        let first = mesh.faces.count, move = settings.repeatsMovement ? repeatableMove ?? .identity : .identity
        copy.updateVertices(copy.vertices.indices) { _, vertex in vertex.position = move.transform(point: vertex.position) }
        // A copy that is still in its place gets a twin as soon as it is moved.
        let others = move == .identity ? nil : mirror.map { copy.missing(across: $0, bones: bones) }
        inOneStep(.duplicate) {
            editor.changeMesh {
                $0.append(copy)
                if let others { $0.append(others) }
            }
            selection = ModelSelection(faces: Set(first..<first + copy.faces.count))
            // A copy that has not gone anywhere would melt into the original.
            if move != .identity { weldSelection() }
        }
        repeatableMove = move
    }

    /// Turns the selected tiles over, so that they face the other way.
    func turnOverSelection() {
        guard canEdit(then: { self.turnOverSelection() }) else { return }
        let faces = everywhere.faces
        editor.changeMesh(StepName("Turn Over", "arrow.up.arrow.down")) { $0.flip(faces) }
        remember()
    }

    /// Swaps two sides of the selected tiles around their middle. Tiles beside them stay as they are.
    func flipSelection(axis: Int) {
        guard canEdit(then: { self.flipSelection(axis: axis) }), let mesh = editor.activeLayer?.mesh else { return }
        let faces = leading.faces, part = mesh.extracting(faces), old = everywhere.faces
        guard let bounds = part.bounds else { return }
        let copy = part.reflected(Reflection(across: [axis], at: (bounds.min + bounds.max) / 2)), others = mirror.map { copy.missing(across: $0, bones: bones) }
        inOneStep(.flip) {
            var first = 0
            editor.changeMesh { mesh in
                mesh.removeFaces(old)
                first = mesh.faces.count
                mesh.append(copy)
                if let others { mesh.append(others) }
            }
            selection = ModelSelection(faces: Set(first..<first + copy.faces.count))
            weldSelection()
        }
    }

    /// Joins the selected points in their middle. With points on the mirror among them, that is where they meet.
    func mergeSelection() {
        guard canEdit(then: { self.mergeSelection() }), let bounds = selectionBounds, let mesh = editor.activeLayer?.mesh else { return }
        var middle = ((bounds.min + bounds.max) / 2).snapped(to: pixelStep)
        for axis in mirror?.axes ?? [] {
            let sides = selectedVertices(in: mesh).map { mesh.position($0)[axis] - mirror!.place[axis] }
            if sides.contains(where: { abs($0) < Mirror.reach }) || sides.min()! * sides.max()! < 0 { middle[axis] = mirror!.place[axis] }
        }
        inOneStep(.merge) {
            moveSelection { _ in middle }
            weldSelection()
        }
    }

    /// Moves every selected point to the nearest grid step.
    func snapSelection() {
        guard canEdit(then: { self.snapSelection() }) else { return }
        let step = snapStep > 0 ? snapStep : 1 / Float(editor.project.pixelsPerUnit)
        inOneStep(StepName("Snap to Grid", "grid")) {
            moveSelection({ $0.snapped(to: step) }, keepsShape: true)
            weldSelection()
        }
    }

    /// Moves the selected points into one plane.
    func flattenSelection() {
        guard canEdit(then: { self.flattenSelection() }), let mesh = editor.activeLayer?.mesh else { return }
        // Other sides of the mirror get a plane of their own.
        let selection = leading, points = selection.vertices(in: mesh)
        guard let bounds = mesh.bounds(of: points) else { return }
        let extent = bounds.max - bounds.min
        var normal = selection.faces.reduce(SIMD3<Float>.zero) { $0 + mesh.normal(of: $1) }.normalizedOrZero
        if normal == .zero { normal = extent.x == extent.min() ? .right : extent.y == extent.min() ? .up : .forward }
        var place = points.reduce(SIMD3<Float>.zero) { $0 + mesh.position($1) } / Float(points.count)
        // Nearly straight becomes straight, at a height that lies on the grid.
        for axis in [SIMD3<Float>.right, .up, .forward] where abs(dot(normal, axis)) > 0.85 { (normal, place) = (axis, place.snapped(to: pixelStep)) }
        inOneStep(StepName("Flatten", "arrow.down.to.line")) {
            moveSelection { $0 - normal * dot($0 - place, normal) }
            weldSelection()
        }
    }

    // MARK: Edges

    /// Selected edges with a tile on one side only. Stays the same during a stroke, when nobody can use it.
    var borderEdges: [Edge] {
        guard let mesh = editor.activeLayer?.mesh, elementKind == .edge, selection.edges.count < 512 else { return [] }
        if isDrawing { return cache.borderEdges }
        let table = cache.edgeTable(of: mesh)
        cache.borderEdges = selection.edges.filter { table.uses(of: $0).count == 1 }
        return cache.borderEdges
    }

    var canBridge: Bool {
        guard elementKind == .edge, 2..<512 ~= selection.edges.count else { return false }
        if borderEdges.count == selection.edges.count { return true }
        // Edges with tiles on both sides can be joined as well, such as the rims of two boxes, but not across a tile that is there already.
        guard !isDrawing, let mesh = editor.activeLayer?.mesh, case let lines = mesh.lines(of: selection.edges), lines.count == 2 else { return false }
        let table = cache.edgeTable(of: mesh), sides = lines.map { line in Set(zip(line, line.dropFirst()).flatMap { table.uses(of: Edge($0, $1)).map(\.face) }) }
        return sides[0].isDisjoint(with: sides[1])
    }
    var canBevel: Bool { selection.edges.count > borderEdges.count }

    /// Closes the holes that the selected edges belong to.
    func fillHoles() {
        func sorted(_ edges: some Sequence<Edge>) -> [Edge] { edges.sorted { ($0.a, $0.b) < ($1.a, $1.b) } }
        let borders = sorted(borderEdges), others = sorted(twins.edges), tile = tileLength, mirror = mirror
        var made: Set<Int> = []
        inOneStep(StepName("Fill", "square.fill")) {
            editor.changeMesh { mesh in
                for edge in borders { if let hole = mesh.hole(at: edge) { made.formUnion(mesh.fill(hole, tile: tile)) } }
                if let mirror { _ = mesh.addTwins(of: made, across: mirror, bones: bones) }
                // Holes with another shape are closed in their own way.
                for edge in others { if let hole = mesh.hole(at: edge) { mesh.fill(hole, tile: tile) } }
            }
        }
        if !made.isEmpty { select(new: made) }
    }

    /// Connects two lines of outer edges with tiles.
    func bridgeSelection() {
        guard canEdit(then: { self.bridgeSelection() }) else { return }
        let edges = selection.edges, tile = tileLength, mirror = mirror
        var made: Set<Int> = []
        inOneStep(StepName("Bridge", "point.topleft.down.to.point.bottomright.curvepath")) {
            editor.changeMesh { mesh in
                made = mesh.bridge(edges, tile: tile)
                if let mirror { _ = mesh.addTwins(of: made, across: mirror, bones: bones) }
            }
        }
        if !made.isEmpty { select(new: made) }
    }

    func bevelSelection() {
        guard canEdit(then: { self.bevelSelection() }) else { return }
        let edges = everywhere.edges, pixel = 1 / Float(editor.project.pixelsPerUnit)
        let amount = max((tileLength / 4 / pixel).rounded(), 1) * pixel
        let mirror = mirror
        editor.changeMesh(StepName("Bevel", "skew")) { $0.bevel(edges, by: amount, mirror: mirror) }
        selection = ModelSelection()
    }

    /// Takes new tiles in hand: as faces, or their edges or points for whoever works with those. The kind that somebody has chosen stays the same.
    func select(new faces: Set<Int>) {
        guard let mesh = editor.activeLayer?.mesh else { return }
        selection = switch elementKind {
        case .point: ModelSelection(points: Set(mesh.vertices(of: faces)))
        case .edge: ModelSelection(edges: Set(faces.flatMap { mesh.faces[$0].edges }))
        case .face, .object: ModelSelection(faces: faces)
        }
        // The next tap begins with something else.
        isSelectionUsed = true
    }

    // MARK: Layers and points

    /// Puts the selected tiles into a layer of their own. It is a neighbor of the one that they come from, and stays with it where both have to
    /// belong together: in a collision, with bones or keys, and in linked copies.
    func moveSelectionToNewLayer() {
        guard canEdit(then: { self.moveSelectionToNewLayer() }), let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty, let index = editor.project.layerIndex(editor.activeLayer?.id) else { return }
        let object = editor.project.activeObject
        if object.onlyLayer?.id == editor.activeLayer?.id, !editsCollision, !object.hasRig, object.clips.isEmpty, object.link == nil { return moveSelectionToNewObject() }
        let faces = everywhere.faces
        let name = editsCollision ? editor.project.freeLayerName(like: String(localized: "Collision")) : String(localized: "Layer \(editor.project.layers.count + 1)")
        var layer = ModelLayer(name: name)
        let old = editor.project.layers[index]
        (layer.collision, layer.ignoresBones, layer.modifiers, layer.texture) = (old.collision, old.ignoresBones, old.modifiers, old.texture)
        // It hangs on the one that it comes from, because only people make folders.
        layer.parent = object.onlyLayer?.id == old.id && !editsCollision ? old.id : old.parent
        layer.mesh = mesh.extracting(faces)
        editor.change(.newLayer) { project in
            project.layers[index].mesh.removeFaces(faces)
            project.layers.insert(layer, at: index + 1)
        }
        editor.activeLayerID = layer.id
        selection = ModelSelection(faces: Set(layer.mesh.faces.indices))
    }

    /// Lets what was just moved or made join whatever it meets. Parts that were moved as a whole stay on their own, and so does everything
    /// that nobody has touched.
    func weldSelection() {
        guard let mesh = editor.activeLayer?.mesh else { return }
        let old = selection, touched = everywhere.vertices(in: mesh).union(mesh.newPoints(since: meshBeforeChange))
        // Nobody sees hidden points, so nothing may hold on to them by accident.
        let hidden = seenLayer?.hiddenPoints ?? []
        var map: (vertices: [Int], faces: [Int?]) = ([], [])
        editor.changeMesh { map = $0.weld(keepsPartsApart: editsCollision || takesParts, only: touched, without: hidden) }
        guard !map.vertices.isEmpty else { return }
        selection = old.moved(vertices: map.vertices, faces: map.faces)
    }

    /// The active layer as it was before the step that is being made.
    private var meshBeforeChange: Mesh {
        let id = editor.activeLayer?.id
        return editor.projectBeforeChange.allLayers.first { $0.id == id }?.mesh ?? Mesh()
    }
}

extension ModelSelection {
    /// The same points, edges and tiles after they got other numbers. Those that are gone have none.
    func moved(vertices: [Int], faces: [Int?]) -> ModelSelection {
        var result = ModelSelection()
        result.faces = Set(self.faces.compactMap { faces[$0] })
        result.points = Set(points.map { vertices[$0] }.filter { $0 >= 0 })
        result.edges = Set(edges.compactMap { edge in
            let a = vertices[edge.a], b = vertices[edge.b]
            return a >= 0 && b >= 0 && a != b ? Edge(a, b) : nil
        })
        return result
    }
}

private nonisolated extension Mesh {
    /// Points at places where none was before.
    func newPoints(since old: Mesh) -> Set<Int> {
        guard revision != old.revision else { return [] }
        let known = Set(old.vertices.map(\.position))
        return Set(vertices.indices.filter { !known.contains(vertices[$0].position) })
    }
}
