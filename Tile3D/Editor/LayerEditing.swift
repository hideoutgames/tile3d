import SwiftUI
import simd

/// What people do with whole layers, no matter which object they belong to. Every one of these is a single step to undo.
extension Editor {
    /// Continues with a layer, and with its object.
    func activateLayer(_ id: UUID) {
        guard let object = project.object(ofLayer: id) else { return }
        isolation.reach(.layer(id))
        if object.id != project.activeObject.id { activate(object.id) }
        if id != activeLayer?.id { modeling.clearSelection() }
        activeLayerID = id
        modeling.scope.end()
        if activeLayer?.isCollision == true, mode != .level { CanvasSettings.shared.showsCollisions = true }
        if mode == .animate { animation.select(.layer(id)) }
    }

    /// Continues with an object that was tapped on the canvas, and says which one it is.
    func continueWith(_ id: UUID) {
        activate(id)
        notice = Notice(text: "\(project.activeObject.name)", symbol: "cube")
    }

    /// Another object that a ray hits before it hits the active one.
    func object(inFrontOfActive ray: Ray) -> UUID? {
        guard let other = otherObject(hitBy: ray) else { return nil }
        let own = project.layers.filter(\.isShown).compactMap { $0.mesh.hit(ray)?.distance }.min() ?? .infinity
        return other.tile.distance < own ? other.id : nil
    }

    /// Changes the object of a layer, as if it was the active one.
    private func change(_ name: StepName, around id: UUID, _ body: (inout Project) -> Void) {
        guard let object = project.object(ofLayer: id)?.id else { return }
        change(name) { $0.within(object, body) }
        modeling.layersChanged()
    }

    func updateLayer(_ id: UUID, _ name: StepName = .scene, _ body: (inout ModelLayer) -> Void) {
        change(name, around: id) { project in
            if let index = project.layerIndex(id) { body(&project.layers[index]) }
        }
    }

    /// Shows or hides a layer together with everything that follows it.
    func toggleLayer(_ id: UUID) {
        change(.show, around: id) { project in
            guard let index = project.layerIndex(id) else { return }
            let isVisible = !project.layers[index].isVisible, group = project.followers(ofLayer: id).union([id])
            for index in project.layers.indices where group.contains(project.layers[index].id) { project.layers[index].isVisible = isVisible }
        }
    }

    /// The new layer goes above the active one and follows the same parent.
    func addLayer() {
        if mode == .level { return levels.addLayer() }
        var number = project.layers.count + 1
        let used = Set(project.layers.map(\.name))
        while used.contains(String(localized: "Layer \(number)")) { number += 1 }
        var layer = ModelLayer(name: String(localized: "Layer \(number)"))
        // With a folder in hand, the new layer goes into it.
        layer.parent = activeLayer.flatMap { $0.isFolder ? $0.id : $0.parent }
        let index = project.layerIndex(activeLayer?.id).map { $0 + 1 } ?? project.layers.count
        change(.addLayer) { $0.layers.insert(layer, at: index) }
        modeling.clearSelection()
        activateLayer(layer.id)
    }

    func duplicateLayer(_ id: UUID) {
        var copy: UUID?
        change(.duplicate, around: id) { copy = $0.duplicateLayer(id) { String(localized: "\($0) copy") } }
        if let copy { activateLayer(copy) }
    }

    /// An object always keeps one layer.
    func deleteLayer(_ id: UUID) {
        guard let object = project.object(ofLayer: id), object.layers.count > 1 else { return }
        change(.delete, around: id) { $0.removeLayer(id) }
        validate()
    }

    func mergeLayer(_ id: UUID, into target: UUID) {
        change(.merge, around: id) { $0.mergeLayer(id, into: target) }
        activateLayer(target)
        validate()
    }

    /// Moves layers of an object in the list, into another object, or lets them follow another layer. They keep their order.
    func moveLayers(_ ids: [UUID], toObject target: UUID? = nil, under parent: UUID?, above sibling: UUID?) {
        guard let first = ids.first, let source = project.object(ofLayer: first) else { return }
        let isInFolder = project.allLayers.first { $0.id == parent }?.isFolder == true, target = target ?? source.id
        let ids = project.focusing(on: source.id).layerTree.map(\.id).filter(ids.contains)
        // When that is one of those that move, they go above the next one that stays.
        let siblings = project.focusing(on: target).layerTree.map(\.layer).filter { $0.parent == parent }.map(\.id), start = siblings.firstIndex { $0 == sibling }
        let sibling = start.map { siblings[$0...].first { !ids.contains($0) } } ?? sibling
        change(.reorder) { project in
            for id in ids {
                let old = source.layers.first { $0.id == id }?.parent
                project.moveLayer(id, toObject: target, under: parent, above: sibling)
                // A hand turns where it meets the arm, not in its own middle.
                guard let parent, parent != old, !isInFolder else { continue }
                project.within(target) { project in
                    guard let index = project.layerIndex(id), project.layers[index].pivot == nil else { return }
                    project.layers[index].pivot = project.naturalPivot(ofLayer: id, on: parent)
                }
            }
        }
        modeling.layersChanged()
        if target != source.id { if ids.count > 1, mode == .model { modeling.select(layers: Set(ids)) } else { activateLayer(first) } }
        validate()
        rigging.updateWeights(onlyMissing: true)
    }

    func selectContents(ofLayer id: UUID) {
        if mode != .model { mode = .model }
        activateLayer(id)
        modeling.selectAll()
    }

    func setIgnoresBones(_ ignores: Bool, ofLayer id: UUID) {
        change(.bones, around: id) { project in
            guard let index = project.layerIndex(id) else { return }
            project.layers[index].ignoresBones = ignores ? true : nil
            project.layers[index].mesh.removeWeights()
        }
        rigging.updateWeights(onlyMissing: true)
    }
}

nonisolated extension Project {
    /// The layer that takes in the tiles of another one: the next one below with the same parent, or else the parent.
    func mergeTarget(ofLayer id: UUID) -> UUID? {
        guard let index = layerIndex(id) else { return nil }
        // A collision never becomes a part of the picture, or the other way around. Folders have no tiles to add to.
        let layer = layers[index], siblings = layerTree.map(\.layer).filter { $0.parent == layer.parent && $0.isCollision == layer.isCollision && !$0.isFolder }
        guard let place = siblings.firstIndex(where: { $0.id == id }) else { return nil }
        if place + 1 < siblings.count { return siblings[place + 1].id }
        return layerIndex(layer.parent).flatMap { layers[$0].isCollision == layer.isCollision && !layers[$0].isFolder ? layer.parent : nil }
    }

    mutating func mergeLayer(_ id: UUID, into target: UUID) {
        guard let from = layerIndex(id), let to = layerIndex(target), from != to else { return }
        // Whatever is put together by hand is no level any more.
        layers[to].level = nil
        layers[to].collision?.followsLevel = nil
        let merged = merging([layers[to], layers[from]])
        (layers[to].mesh, layers[to].modifiers) = (merged.meshes[0], merged.modifiers)
        layers[to].mesh.append(merged.meshes[1])
        layers[to].mesh.weld(keepsPartsApart: layers[to].isCollision)
        for index in layers.indices where layers[index].parent == id { layers[index].parent = target }
        removeLayer(id)
    }

    /// Where a layer most likely turns when it follows another one: in the middle of the place where they touch.
    /// Something that hangs beside its parent, like an arm, turns at its upper end.
    func naturalPivot(ofLayer id: UUID, on parent: UUID) -> SIMD3<Float>? {
        guard let child = layerIndex(id).flatMap({ layers[$0].mesh.bounds }), let other = layerIndex(parent).flatMap({ layers[$0].mesh.bounds }) else { return nil }
        let low = simd_max(child.min, other.min), high = simd_min(child.max, other.max)
        var place = (simd_min(low, high) + simd_max(low, high)) / 2
        let size = child.max - child.min, overlap = high - low
        // The axis along which they lie next to each other.
        let axis = (0..<3).min { overlap[$0] < overlap[$1] }!
        if axis != 1, size.y > size[axis] * 1.2 {
            place = (child.min + child.max) / 2
            place.y = child.max.y - min(size[axis] / 2, size.y * 0.2)
        }
        return simd_clamp(place, child.min, child.max)
    }
}
