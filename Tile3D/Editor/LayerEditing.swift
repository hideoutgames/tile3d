import SwiftUI
import simd

/// What people do with whole layers, no matter which object they belong to. Every one of these is a single step to undo.
extension Editor {
    /// Continues with a layer, and with its object.
    func activateLayer(_ id: UUID) {
        guard let object = project.object(ofLayer: id) else { return }
        isolation.reach(.layer(id))
        heldFolder = nil
        if object.id != project.activeObject.id { activate(object.id) }
        if id != activeLayer?.id { modeling.clearSelection() }
        activeLayerID = id
        modeling.scope.end()
        if activeLayer?.isCollision == true, mode != .level { CanvasSettings.shared.showsCollisions = true }
        if mode == .animate { animation.select(.layer(id)) }
    }

    /// Continues with something that was tapped on the canvas, and says what it is. The first tap means the whole folder that it is in, as long as
    /// that can have bones and keys of its own.
    func continueWith(_ id: UUID) {
        let folder = folder(around: id) { project.canJoin([.folder($0)]) }
        activate(id)
        heldFolder = folder
        if folder == nil { notice = Notice(text: "\(project.activeObject.name)", symbol: "square.3.layers.3d") } else { tellAboutFolder() }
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

    /// Whether a new layer stands on its own, beside the one in hand. Inside of a folder whose layers belong together, it belongs to them.
    var addsOnItsOwn: Bool { project.activeObject.onlyLayer.map { $0.id == activeLayer?.id && !$0.isFolder || $0.isCollision } ?? false }

    /// The new layer is a neighbor of the one in hand, in the same folder.
    func addLayer(inFolder folder: UUID? = nil, named name: String? = nil) {
        if mode == .level { return levels.addLayer() }
        let old = activeLayer?.id
        defer { if let new = activeLayer?.id, new != old { layersBefore[new] = old } }
        if folder != nil || addsOnItsOwn { return addObject(inFolder: folder, named: name) }
        var number = project.layers.count + 1
        let used = Set(project.layers.map(\.name))
        while used.contains(String(localized: "Layer \(number)")) { number += 1 }
        var layer = ModelLayer(name: name.map(project.freeLayerName) ?? String(localized: "Layer \(number)"))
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

    /// Makes one layer out of several, wherever they are in the scene, and goes on with it. The given one or the one in hand takes in all others.
    func mergeLayers(_ ids: Set<UUID>, into target: UUID? = nil, inFolder folder: UUID? = nil) {
        guard project.mergeable(ids).count > 1 else { return }
        var result: UUID?
        let chosen = mode == .model ? modeling.selection.objects : []
        change(.merge) { project in
            result = project.mergeLayers(ids, into: target ?? activeLayer?.id)
            // A folder that was meant as a whole gives way to what it has become, and leaves its name to that.
            let home = project.activeObjectID, isAlone = project.layers.allSatisfy { $0.id == result || $0.isCollision }
            if isAlone, folder != nil || chosen.contains(home) {
                project.updateObject(home) { object in
                    object.isFolder = nil
                    object.rename(object.name)
                }
            }
            guard let folder, let name = project.folder(folder)?.name, project.objects(inFolder: folder) == [home] else { return }
            project.updateObject(home) { $0.rename(name) }
            project.dissolveFolder(folder)
        }
        modeling.clearSelection()
        activeLayerID = result
        validate()
        if mode == .model { if project.layers.count > 1 { modeling.select(layers: Set([result].compactMap(\.self))) } else { modeling.select(objects: [project.activeObjectID]) } }
        rigging.updateWeights(onlyMissing: true)
    }

    /// Moves things to another place in the list: into folders and out of them, and onto layers that they follow from then on.
    func move(_ items: [Project.OutlineRow.Item], to home: Project.Home, above sibling: UUID?) {
        guard !items.isEmpty else { return }
        var next = project
        next.markFolders()
        var moved = next.move(items, to: home, above: sibling)
        // Somebody may have dropped them right where they were.
        guard !next.hasSameOrder(as: project) else { return }
        let objects = Set(items.compactMap { if case .object(let id) = $0 { id } else { nil } }), leaves = moved.layers.isEmpty != items.allSatisfy { if case .layer = $0 { false } else { true } }
        let isLeaving = leaves || !moved.layers.isEmpty && project.owners(of: moved.layers).map(\.id) != next.owners(of: moved.layers).map(\.id)
        let wasLinked = !moved.layers.isEmpty && !project.linkedCopies(of: objects).isEmpty
        change(.reorder) { project in moved = project.move(items, to: home, above: sibling) }
        modeling.layersChanged()
        if isLeaving {
            if mode == .model { modeling.select(moved) } else if let layer = moved.layers.first { activateLayer(layer) } else if let object = moved.objects.first { activate(object) }
        }
        validate()
        rigging.updateWeights(onlyMissing: true)
        if wasLinked { notice = Notice(text: "No longer linked", symbol: "personalhotspot.slash") }
    }

    /// Moves layers inside of their object, into another one, or lets them follow another layer.
    func moveLayers(_ ids: [UUID], toObject target: UUID? = nil, under parent: UUID?, above sibling: UUID?) {
        guard let source = ids.first.flatMap(project.object(ofLayer:)) else { return }
        move(ids.map { .layer($0) }, to: .object(target ?? source.id, under: parent), above: sibling)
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
