import UIKit
import simd

/// Working with whole layers of the active object, the way one works with whole objects.
extension Editor {
    /// Whether the list of the scene selects objects and layers as a whole, instead of only going on with them.
    var selectsWhole: Bool { mode == .model && modeling.tool == .select && modeling.elementKind == .object }
    private var hasWhole: Bool { mode == .model && modeling.selectsObjects }

    /// Whether the list marks an object or a layer: the one that is selected as a whole, or else the layer in hand.
    func isMarked(_ id: UUID) -> Bool {
        hasWhole ? modeling.selection.objects.contains(id) || modeling.selection.layers.contains(id) : id == activeLayer?.id
    }

    /// Whether everything in a folder is selected.
    func isFolderMarked(_ id: UUID) -> Bool {
        guard hasWhole, !modeling.selection.objects.isEmpty else { return false }
        let inside = project.objects(inFolder: id)
        return !inside.isEmpty && modeling.selection.objects.isSuperset(of: inside)
    }

    /// The row that the list keeps in sight.
    var markedRow: Project.OutlineRow.Item? {
        guard hasWhole else {
            if mode == .level, let shape = levels.heldShape, let layer = project.object(ofLayer: shape.layer)?.layers.first(where: { $0.id == shape.layer }),
               let part = parts(of: layer).firstIndex(where: { $0.first.map(shape.faces.contains) ?? false }) { return .part(layer.id, part) }
            guard let layer = activeLayer else { return nil }
            if mode == .model, let face = modeling.takesParts ? modeling.selection.faces.min() : modeling.scope.heldLayer == layer.id ? modeling.seenLayer?.faces.min() : nil,
               let part = parts(of: layer).firstIndex(where: { $0.contains(face) }) { return .part(layer.id, part) }
            return .layer(layer.id)
        }
        // Of several, that is the one in hand, or the list would go to another one with every row that joins them.
        let layers = modeling.selection.layers
        if !layers.isEmpty { return .layer(activeLayer.flatMap { layers.contains($0.id) ? $0.id : nil } ?? project.layers.last { layers.contains($0.id) }?.id ?? layers.first!) }
        return modeling.selection.objects.contains(project.activeObjectID) ? .object(project.activeObjectID) : nil
    }

    // MARK: Parts

    /// The tiles of every part of a layer that stands on its own.
    func parts(of layer: ModelLayer) -> [[Int]] {
        // Nobody can take a level apart.
        if layer.isMade { return [] }
        if let known = knownParts[layer.id], known.revision == layer.mesh.revision { return known.parts }
        // In the middle of a drag nobody looks at the list, and large layers have a lot to count.
        if projectBeforeChange.activeObjectID == project.activeObjectID, modeling.isDrawing, let known = knownParts[layer.id] { return known.parts }
        let parts = layer.mesh.pieces
        knownParts[layer.id] = (layer.mesh.revision, parts)
        return parts
    }

    /// Hides a part, or shows it again. That only changes what people see while they work, because parts have no name that could be saved.
    func togglePart(_ number: Int, of layer: ModelLayer) {
        if !layer.isVisible { return toggleLayer(layer.id) }
        guard !isolation.hides(part: number, of: layer) else { return isolation.show(.part(layer.id, number)) }
        let isHeld = modeling.scope.heldLayer == layer.id && isPartMarked(number, of: layer)
        isolation.hide(part: number, of: layer.id)
        // What nobody sees is not in hand any more, and something with a hidden part cannot be taken as a whole.
        if isHeld { modeling.scope.end() }
        if modeling.selection.layers.contains(layer.id) || modeling.selection.objects.contains(where: { $0 == project.object(ofLayer: layer.id)?.id }) {
            modeling.clearSelection()
        } else if layer.id == activeLayer?.id {
            modeling.selection = modeling.seen(modeling.selection)
        }
    }

    /// Whether a part of a layer is in hand, and not all of it.
    func hasMarkedPart(_ layer: ModelLayer) -> Bool {
        guard mode == .model, layer.id == activeLayer?.id else { return false }
        return modeling.takesParts && !modeling.selection.faces.isEmpty || modeling.scope.heldLayer == layer.id
    }

    func isPartMarked(_ number: Int, of layer: ModelLayer) -> Bool {
        if mode == .level {
            guard let shape = levels.heldShape, shape.layer == layer.id, case let parts = parts(of: layer), parts.indices.contains(number) else { return false }
            return parts[number].first.map(shape.faces.contains) ?? false
        }
        if mode == .model, modeling.scope.heldLayer == layer.id, case let parts = parts(of: layer), parts.indices.contains(number) {
            let outside = modeling.scope.hiddenTiles(of: layer.id, layer.mesh)
            return parts[number].first.map { outside.indices.contains($0) && !outside[$0] } ?? false
        }
        guard mode == .model, modeling.takesParts, layer.id == activeLayer?.id, case let parts = parts(of: layer), parts.indices.contains(number) else { return false }
        // They are only taken as a whole, but hidden tiles stay out of it.
        let isHidden = isolation.hiddenTiles(of: layer.id, layer.mesh)
        return parts[number].first { isHidden.isEmpty || !isHidden[$0] }.map(modeling.selection.faces.contains) ?? false
    }

    /// Goes on with a part that was chosen in the list. Only Model can take it as a whole, and Level the shapes of a collision.
    func selectPart(_ number: Int, of id: UUID) {
        guard let layer = project.object(ofLayer: id)?.layers.first(where: { $0.id == id }), case let parts = parts(of: layer), parts.indices.contains(number) else { return }
        // With points, edges or tiles in hand, it goes on with those of this part.
        if mode == .model, layer.isEditable, !layer.isCollision, modeling.tool == .select, modeling.elementKind != .object { return modeling.hold(Set(parts[number]), of: id) }
        // Where nothing can be changed, only the layer is taken in hand.
        guard mode != .model || !layer.isMovable else { return modeling.select(parts: Set(parts[number]), of: id) }
        activateLayer(id)
        if mode == .level, levels.tool.isCollision, layer.isEditable { levels.hold(LevelController.HeldShape(layer: id, faces: Set(parts[number]))) }
        if mode == .model { _ = modeling.canChange() }
    }

    /// Moves parts of a layer into another one, or into a new layer of a folder or an object.
    func moveParts(_ numbers: [Int], of id: UUID, to target: Project.OutlineRow.Item) {
        guard let layer = project.object(ofLayer: id)?.layers.first(where: { $0.id == id }), case let parts = parts(of: layer), numbers.allSatisfy(parts.indices.contains) else { return }
        let tiles = Set(numbers.flatMap { parts[$0] }), mesh = layer.mesh.extracting(tiles), home = project.object(ofLayer: id)?.id
        var place: (layer: UUID, first: Int)?
        change(.reorder) { project in
            guard let home, let goal = project.object(ofLayer: target.id) ?? project.objects.first(where: { $0.id == target.id }) else { return }
            var part = mesh
            // Bones belong to an object.
            if goal.id != home { part.removeWeights() }
            project.within(home) { project in if let index = project.layerIndex(id) { project.layers[index].mesh.removeFaces(tiles) } }
            project.within(goal.id) { project in
                if let index = project.layerIndex(target.id), !project.layers[index].isFolder {
                    place = (target.id, project.layers[index].mesh.faces.count)
                    return project.layers[index].mesh.append(part)
                }
                var new = ModelLayer(name: project.freeLayerName(like: layer.name), mesh: part)
                (new.collision, new.ignoresBones, new.modifiers, new.parent) = (layer.collision, layer.ignoresBones, layer.modifiers, project.layerIndex(target.id).map { project.layers[$0].id })
                project.layers.append(new)
                place = (new.id, 0)
            }
        }
        guard let place else { return }
        modeling.clearSelection()
        activateLayer(place.layer)
        if mode == .model { modeling.select(parts: Set(place.first..<place.first + mesh.faces.count), of: place.layer) }
    }

    /// Moves, turns or scales layers and everything that follows them, in one undoable step.
    func transformLayers(_ ids: Set<UUID>, by matrix: simd_float4x4, _ name: StepName = .move) {
        guard matrix != .identity, !project.movable(ids).isEmpty else { return }
        change(name) { $0.transformLayers(ids, by: matrix) }
    }

    /// Makes copies that go on the way the last one was moved, and returns their ids.
    func duplicateLayers(_ ids: Set<UUID>) -> Set<UUID> {
        var copies: Set<UUID> = []
        change(.duplicate) { project in
            for id in project.layers.map(\.id) where ids.contains(id) {
                if let copy = project.copyLayer(id, repeatsMovement: CanvasSettings.shared.repeatsMovement) { copies.insert(copy) }
            }
        }
        return copies
    }

    func deleteLayers(_ ids: Set<UUID>) {
        guard !project.movable(ids).isEmpty else { return }
        change(.delete) { $0.removeLayers(ids) }
        validate()
    }

    /// Makes an object of its own out of a layer and everything that follows it.
    func moveLayerToNewObject(_ id: UUID) {
        guard let layer = project.layerIndex(id).map({ project.layers[$0] }) else { return }
        change(.newObject) { project in
            var object = SceneObject(name: project.freeObjectName(like: layer.name), origin: layer.foot ?? .zero, layers: [])
            object.stance = layer.stance
            project.add(object)
            project.moveLayer(id, toObject: object.id, under: nil, above: nil)
        }
        activeLayerID = id
        validate()
    }

    // MARK: Clipboard

    func copyLayers(_ ids: Set<UUID>) {
        let copy = project.extracting(layers: ids)
        if !copy.layers.isEmpty { putOnClipboard(copy, as: .layers) }
    }

    var canPasteLayers: Bool { Clipboard.content == .layers }

    /// Adds the copied layers to the active object and returns their ids. They appear where they were, or one tile beside
    /// it when that place is taken.
    func pasteLayers() -> Set<UUID> {
        guard let copied = Clipboard.take(.layers) else { return [] }
        var pasted: Set<UUID> = []
        change(.paste) { project in
            guard var next = project.adoptObjects(of: copied).first else { return }
            let places = project.layers.compactMap(\.mesh.bounds), step = activeSheet.map(project.tileLength) ?? 1
            while let bounds = next.bounds, places.contains(where: { $0.min == bounds.min && $0.max == bounds.max }) {
                next.transform(by: simd_float4x4(translation: .right * step))
            }
            pasted = project.insertLayers(of: next, above: activeLayer?.id)
        }
        return pasted
    }
}
