import SwiftUI
import simd

extension ModelingController {
    // MARK: Actions

    /// Runs several changes as one step that can be undone.
    func inOneStep(_ body: () -> Void) {
        editor.beginChange()
        body()
        editor.endChange()
        remember()
        isSelectionUsed = true
    }

    func deleteSelection() {
        if draft != nil { return removeDraft() }
        if selectsObjects { return deleteObjects() }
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

    /// Leaves a copy in the same place, ready to be dragged away. The next copies can go on the way that one was moved.
    func duplicateSelection() {
        if selectsObjects { return duplicateObjects() }
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty else { return }
        var copy = mesh.extracting(selection.faces)
        let first = mesh.faces.count, move = settings.repeatsMovement ? repeatableMove ?? .identity : .identity
        copy.updateVertices(copy.vertices.indices) { _, vertex in vertex.position = move.transform(point: vertex.position) }
        inOneStep {
            editor.changeMesh { $0.append(copy) }
            selection = ModelSelection(faces: Set(first..<first + copy.faces.count))
            // A copy that has not gone anywhere would melt into the original.
            if move != .identity { weldSelection() }
        }
        repeatableMove = move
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
        if isDrawing { return cache.borderEdges }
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

    func weldSelection() {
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
