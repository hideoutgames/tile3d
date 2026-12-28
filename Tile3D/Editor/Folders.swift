import Foundation

/// Folders in the list of the scene: for objects, and for layers inside of an object. Every one of these is a single step to undo.
extension Editor {
    // MARK: Layers

    /// Adds a folder to the active object, with some of its layers in it or empty, and returns its id.
    @discardableResult
    func addLayerFolder(with ids: Set<UUID> = []) -> UUID {
        var folder = UUID()
        change(.group) { folder = $0.addLayerFolder(with: ids, above: activeLayer?.id) }
        if ids.isEmpty { activateLayer(folder) } else { take(layer: folder) }
        return folder
    }

    /// Works on layers of any object.
    private func change(_ name: StepName, inObjectOf id: UUID, _ body: (inout Project) -> Void) {
        guard let object = project.object(ofLayer: id)?.id else { return }
        change(name) { $0.within(object, body) }
        modeling.layersChanged()
        validate()
    }

    func dissolveLayerFolder(_ id: UUID) { change(.ungroup, inObjectOf: id) { $0.dissolveLayerFolder(id) } }
    func deleteLayerFolder(_ id: UUID) { change(.delete, inObjectOf: id) { $0.removeLayerFolder(id) } }

    func mergeLayerFolder(_ id: UUID) {
        var merged: UUID?
        change(.merge, inObjectOf: id) { merged = $0.mergeLayerFolder(id) }
        if let merged { activateLayer(merged) }
    }

    /// Locks a layer, or everything in a folder.
    func toggleLock(ofLayer id: UUID) {
        change(.lock, inObjectOf: id) { project in
            guard let index = project.layerIndex(id) else { return }
            let locks = !project.layers[index].isLocked, group = project.layers[index].isFolder ? project.followers(ofLayer: id).union([id]) : [id]
            for index in project.layers.indices where group.contains(project.layers[index].id) { project.layers[index].isLocked = locks }
        }
    }

    /// Goes on with a layer in the folder that is in hand, because a folder itself has no place for tiles. The tiles of a level belong to
    /// its grid, so everything else goes to a layer beside it.
    func goIntoFolder() {
        if let layer = activeLayer, layer.level != nil {
            if let other = project.layers.last(where: { $0.isEditable && !$0.isCollision }) { activeLayerID = other.id } else { addLayer() }
            return
        }
        guard let folder = activeLayer, folder.isFolder else { return }
        let inside = project.followers(ofLayer: folder.id)
        if let layer = project.layers.last(where: { inside.contains($0.id) && $0.isEditable && !$0.isCollision }) {
            activeLayerID = layer.id
        } else {
            addLayer()
        }
    }

    /// Takes a layer in hand as a whole where that is possible.
    private func take(layer id: UUID) { if mode == .model { modeling.select(layers: [id]) } else { activateLayer(id) } }

    // MARK: Objects

    /// Adds a folder to the scene, with some objects and folders in it or empty, and returns its id.
    @discardableResult
    func addFolder(with ids: Set<UUID> = []) -> UUID {
        var folder = UUID()
        change(.group) { folder = $0.addFolder(with: ids) }
        return folder
    }

    func updateFolder(_ id: UUID, _ name: StepName = .scene, _ body: (inout SceneFolder) -> Void) {
        change(name) { project in if let index = project.folders.firstIndex(where: { $0.id == id }) { body(&project.folders[index]) } }
    }

    /// A folder can be seen for as long as anything in it can.
    func isFolderVisible(_ id: UUID) -> Bool {
        let inside = Set(project.objects(inFolder: id))
        return inside.isEmpty || isAnyVisible(inside)
    }

    func toggleFolder(_ id: UUID) { toggleObjects(Set(project.objects(inFolder: id))) }

    func dissolveFolder(_ id: UUID) { change(.ungroup) { $0.dissolveFolder(id) } }

    func deleteFolder(_ id: UUID) {
        change(.delete) { $0.removeFolder(id) }
        modeling.clearSelection()
        validate()
    }

    /// Makes copies of a folder and of everything in it, and returns the id of the new folder.
    @discardableResult
    func duplicateFolder(_ id: UUID, linked: Bool = false) -> UUID? {
        var copy: UUID?
        change(linked ? .duplicate : .unlinkedCopy) { copy = $0.duplicateFolder(id, linked: linked) }
        return copy
    }

    /// Makes one object out of everything in a folder, with the name of the folder.
    func joinFolder(_ id: UUID) {
        let inside = project.objects(inFolder: id), name = project.folder(id)?.name
        guard inside.count > 1 else { return }
        change(.join) { project in
            project.joinObjects(inside)
            project.updateObject(inside[0]) { $0.name = name ?? $0.name }
            project.dissolveFolder(id)
        }
        modeling.clearSelection()
        validate()
    }

    /// Moves objects or folders in the list.
    func place(_ ids: [UUID], inFolder folder: UUID?, above sibling: UUID?) {
        var next = project
        next.place(ids, in: folder, above: sibling)
        // Somebody may have dropped them right where they were.
        guard next.folders != project.folders || !zip(next.objects, project.objects).allSatisfy({ $0.id == $1.id && $0.folder == $1.folder }) else { return }
        change(.reorder) { $0.place(ids, in: folder, above: sibling) }
    }
}
