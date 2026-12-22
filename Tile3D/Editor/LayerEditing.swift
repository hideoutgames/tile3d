import SwiftUI
import simd

/// What people do with whole layers. Every one of these is a single step to undo.
extension Editor {
    func activateLayer(_ id: UUID) {
        if id != activeLayer?.id { modeling.clearSelection() }
        activeLayerID = id
        if mode == .animate { animation.select(.layer(id)) }
    }

    func updateLayer(_ id: UUID, _ body: (inout ModelLayer) -> Void) {
        guard let index = project.layerIndex(id) else { return }
        change { body(&$0.layers[index]) }
        modeling.clearSelection()
    }

    /// Shows or hides a layer together with everything that follows it.
    func toggleLayer(_ id: UUID) {
        guard let index = project.layerIndex(id) else { return }
        let isVisible = !project.layers[index].isVisible, group = project.followers(ofLayer: id).union([id])
        change { project in
            for index in project.layers.indices where group.contains(project.layers[index].id) { project.layers[index].isVisible = isVisible }
        }
        modeling.clearSelection()
    }

    /// The new layer goes above the active one and follows the same parent.
    func addLayer() {
        var number = project.layers.count + 1
        let used = Set(project.layers.map(\.name))
        while used.contains(String(localized: "Layer \(number)")) { number += 1 }
        var layer = ModelLayer(name: String(localized: "Layer \(number)"))
        layer.parent = activeLayer?.parent
        let index = project.layerIndex(activeLayer?.id).map { $0 + 1 } ?? project.layers.count
        change { $0.layers.insert(layer, at: index) }
        modeling.clearSelection()
        activateLayer(layer.id)
    }

    func duplicateLayer(_ id: UUID) {
        var copy: UUID?
        change { copy = $0.duplicateLayer(id) { String(localized: "\($0) copy") } }
        modeling.clearSelection()
        if let copy { activateLayer(copy) }
    }

    func deleteLayer(_ id: UUID) {
        guard project.layers.count > 1, project.layerIndex(id) != nil else { return }
        change { $0.removeLayer(id) }
        modeling.clearSelection()
        validate()
    }

    func mergeLayer(_ id: UUID, into target: UUID) {
        change { $0.mergeLayer(id, into: target) }
        modeling.clearSelection()
        activateLayer(target)
        validate()
    }

    /// Moves a layer in the list and lets it follow another one, or none.
    func moveLayer(_ id: UUID, under parent: UUID?, above sibling: UUID?) {
        guard let index = project.layerIndex(id) else { return }
        let isNew = parent != nil && parent != project.layers[index].parent
        change { project in
            project.moveLayer(id, under: parent, above: sibling)
            // A hand turns where it meets the arm, not in its own middle.
            if isNew, let parent, let index = project.layerIndex(id), project.layers[index].pivot == nil {
                project.layers[index].pivot = project.naturalPivot(ofLayer: id, on: parent)
            }
        }
    }

    func selectContents(ofLayer id: UUID) {
        if mode != .model { mode = .model }
        activateLayer(id)
        modeling.selectAll()
    }

    func setIgnoresBones(_ ignores: Bool, ofLayer id: UUID) {
        guard let index = project.layerIndex(id) else { return }
        change { project in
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
        let siblings = layerTree.map(\.layer).filter { $0.parent == layers[index].parent }
        guard let place = siblings.firstIndex(where: { $0.id == id }) else { return nil }
        return place + 1 < siblings.count ? siblings[place + 1].id : layers[index].parent
    }

    mutating func mergeLayer(_ id: UUID, into target: UUID) {
        guard let from = layerIndex(id), let to = layerIndex(target), from != to else { return }
        layers[to].mesh.append(layers[from].mesh)
        layers[to].mesh.weld()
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
