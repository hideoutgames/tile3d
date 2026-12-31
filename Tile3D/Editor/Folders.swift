import Foundation

/// Folders in the list of the scene. To people they are all the same. Inside there are three kinds: those that keep objects together, objects
/// with several layers that belong together, and those for some layers of such an object. Every one of these is a single step to undo.
extension Editor {
    // MARK: All kinds

    /// Puts whole things into a new folder and returns the id of its row. Layers that belong together with others stay there. When they come from
    /// different places, they stand on their own from then on.
    @discardableResult
    func group(_ things: ModelSelection) -> UUID {
        if things.objects.isEmpty, let owner = project.owners(of: things.layers).first, project.owners(of: things.layers).count == 1 {
            if owner.id != project.activeObjectID { activate(owner.id) }
            return project.row(ofLayer: addLayerFolder(with: things.layers)).id
        }
        var objects = things.objects, folder = UUID()
        change(.group) { project in
            objects.formUnion(project.topmost(of: things.layers).compactMap { project.liftLayer($0) })
            // Whoever is inside of a folder and takes everything in there wants another one inside of it.
            var items = project.wholeItems(objects)
            if items.count == 1, items != [heldFolder] { items = objects }
            folder = project.addFolder(with: items)
        }
        validate()
        if mode == .model { modeling.select(objects: objects) }
        heldFolder = folder
        return folder
    }

    /// Makes an empty folder, inside of the one in hand when its layers belong together. Returns the id of its row.
    func addEmptyFolder() -> UUID {
        if project.activeObject.onlyLayer == nil { return project.row(ofLayer: addLayerFolder()).id }
        let folder = addFolder()
        takeFolder(folder)
        return folder
    }

    /// Takes a folder in hand with everything in it. Whatever was selected before is not any more, also when the folder is empty.
    func takeFolder(_ id: UUID) {
        let inside = project.objects(inFolder: id)
        if selectsWhole, !inside.isEmpty {
            modeling.select(objects: Set(inside))
        } else if mode == .model {
            // Points, edges and faces are always those of a single layer.
            modeling.clearSelection()
            modeling.scope.end()
        }
        // New tiles, bones and keys are for the layer in hand, and so is moving things in a level. That has to be in there.
        let goesInside = switch mode {
        case .model, .pixel, .rig, .animate: true
        case .level: !project.hasLevel(inFolder: id)
        case .export: false
        }
        if goesInside, !inside.contains(project.activeObjectID), let first = inside.first { activate(first) }
        // All of this moves the mark in the list, and only then this folder is the one in hand.
        heldFolder = id
        if mode == .model { modeling.noteSelection() }
    }

    /// The folder in hand, when the layer in hand is not in there because the folder is empty. Whatever is built next makes a layer in it.
    var emptyFolderInHand: UUID? {
        guard mode == .model || mode == .pixel, let folder = heldFolder, !project.contents(ofFolder: folder).contains(project.activeObjectID) else { return nil }
        return folder
    }

    /// The folder that a tap on something in it means: the outermost one that can be taken as a whole. Whoever is inside of it already means the
    /// thing itself.
    func folder(around id: UUID, where fits: (UUID) -> Bool) -> UUID? {
        project.folders(around: id).last { folder in
            let inside = project.contents(ofFolder: folder)
            return inside.count > 1 && !inside.contains(project.activeObjectID) && fits(folder)
        }
    }

    /// Says which folder a tap on the canvas has taken.
    func tellAboutFolder() {
        if let name = heldFolder.flatMap(project.folder)?.name { notice = Notice(text: LocalizedStringResource(stringLiteral: name), symbol: "folder") }
    }

    /// The folder that bones and keys are for: the one in hand, unless something in it has its own already.
    var folderToBind: UUID? {
        guard let folder = heldFolder, !project.contents(ofFolder: folder).isEmpty, project.canJoin([.folder(folder)]) else { return nil }
        return folder
    }

    /// Makes one object out of the folder in hand, because bones and keys belong to one. To people it stays the same folder, so that is only a step
    /// of its own when linked copies in there have to go their own way. Returns whether there was anything to do.
    @discardableResult
    func bindHeldFolder(_ name: StepName) -> Bool {
        guard let folder = folderToBind else { return false }
        let wasLinked = !project.linkedCopies(of: project.contents(ofFolder: folder)).isEmpty
        if wasLinked { change(name) { _ = $0.bindFolder(folder) } } else { amend { _ = $0.bindFolder(folder) } }
        modeling.clearSelection()
        activeLayerID = project.topLayer?.id
        validate()
        changed?()
        if wasLinked { notice = Notice(text: "No longer linked", symbol: "personalhotspot.slash") }
        return true
    }

    /// Takes a folder away and leaves what was in it right there.
    func ungroup(_ item: Project.OutlineRow.Item) {
        switch item {
        case .folder(let id): dissolveFolder(id)
        case .layer(let id): dissolveLayerFolder(id)
        case .object(let id):
            guard ungroupNeeds(item) == nil else { return }
            var apart: [UUID] = []
            change(.ungroup) { project in
                if let only = project.objects.first(where: { $0.id == id })?.onlyLayer, only.isFolder { project.within(id) { $0.dissolveLayerFolder(only.id) } }
                apart = project.takeApart(id)
            }
            modeling.clearSelection()
            validate()
            if mode == .model { modeling.select(objects: Set(apart)) }
        case .part: break
        }
    }

    /// Why layers cannot leave each other. Bones and keys belong to all of them together.
    func ungroupNeeds(_ item: Project.OutlineRow.Item) -> LocalizedStringResource? {
        guard case .object(let id) = item, let object = project.objects.first(where: { $0.id == id }) else { return nil }
        return object.hasRig ? "This folder has bones" : object.clips.isEmpty ? nil : "This folder is animated"
    }

    /// How something leaves what it is in, one step up.
    struct WayOut {
        let title: LocalizedStringResource
        let go: () -> Void
    }

    /// Nil for everything that is in nothing else.
    func wayOut(of item: Project.OutlineRow.Item) -> WayOut? {
        switch item {
        case .folder(let id), .object(let id):
            guard let folder = project.folder(project.home(of: id)) else { return nil }
            return WayOut(title: "Move Out of \(folder.name)") { [self] in place([id], inFolder: folder.parent, above: folder.id) }
        case .layer(let id):
            guard let owner = project.object(ofLayer: id) else { return nil }
            guard let parent = owner.layers.first(where: { layer in layer.id == owner.layers.first { $0.id == id }?.parent }) else {
                return WayOut(title: "Move Out of \(owner.name)") { [self] in standAlone([id]) }
            }
            let isOnly = owner.onlyLayer?.id == parent.id, name = isOnly ? owner.name : parent.name
            return WayOut(title: parent.isFolder ? "Move Out of \(name)" : "Detach from \(name)") { [self] in
                if isOnly { standAlone([id]) } else { moveLayers([id], under: parent.parent, above: parent.id) }
            }
        case .part: return nil
        }
    }

    /// Lets layers stand on their own, and goes on with them.
    func standAlone(_ ids: Set<UUID>) {
        let lifted = liftLayers(ids)
        if mode == .model { modeling.select(objects: lifted) } else if let first = lifted.first { activate(first) }
    }

    /// Locks things with everything in them, or lets people change them again.
    func setLocked(_ isLocked: Bool, _ things: ModelSelection) {
        change(.lock) { project in
            var group = project.layerIDs(ofObjects: things.objects).union(things.layers)
            for owner in project.owners(of: things.layers) { group.formUnion(project.alone(owner).family(of: Set(owner.layers.filter { $0.isFolder && things.layers.contains($0.id) }.map(\.id)))) }
            for object in project.objects.indices {
                for layer in project.objects[object].layers.indices where group.contains(project.objects[object].layers[layer].id) { project.objects[object].layers[layer].isLocked = isLocked }
            }
        }
        modeling.layersChanged()
        validate()
    }

    func isFolderLocked(_ id: UUID) -> Bool {
        let inside = project.contents(ofFolder: id)
        return !inside.isEmpty && project.objects.allSatisfy { !inside.contains($0.id) || $0.isLocked }
    }

    /// Makes copies of whole things and takes them in hand, because they are where the originals are and somebody has to move them.
    func duplicate(_ things: ModelSelection) {
        var copies = ModelSelection()
        if !things.objects.isEmpty { copies.objects = duplicateObjects(things.objects) }
        if !things.layers.isEmpty { copies.layers = duplicateLayers(things.layers) }
        if selectsRows, copies.isWhole { modeling.select(copies: copies) } else if let copy = copies.layers.first { activateLayer(copy) }
    }

    /// Adds copied layers and folders, and takes them in hand.
    func pasteWhole() {
        let pasted = canPasteLayers ? pasteLayers() : ModelSelection(objects: pasteObjects())
        if selectsRows, pasted.isWhole { modeling.select(pasted) }
    }

    // MARK: Folders inside of an object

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

    /// Goes on with a layer in the folder that is in hand, because a folder itself has no place for tiles. The tiles of a level belong to
    /// its grid, so everything else goes to a layer beside it.
    func goIntoFolder() {
        if emptyFolderInHand != nil { return addNeighbor() }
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

    // MARK: Folders that keep objects together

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
        let inside = project.contents(ofFolder: id)
        return inside.isEmpty || isAnyVisible(inside)
    }

    func toggleFolder(_ id: UUID) { toggleObjects(project.contents(ofFolder: id)) }

    func dissolveFolder(_ id: UUID) { change(.ungroup) { $0.dissolveFolder(id) } }

    func deleteFolder(_ id: UUID) {
        change(.delete) { $0.removeFolder(id) }
        modeling.clearSelection()
        validate()
    }

    /// Makes copies of a folder and of everything in it, and returns the id of the new folder.
    @discardableResult
    func duplicateFolder(_ id: UUID, repeatsMovement: Bool = false) -> UUID? {
        var copy: UUID?
        change(.duplicate) { copy = $0.duplicateFolder(id, repeatsMovement: repeatsMovement) }
        return copy
    }

    /// The folders that are taken as a whole when some objects are. The only thing in a folder does not stand for it, unless that folder is selected.
    func wholeFolders(in objects: Set<UUID>) -> [UUID] {
        if let chosen = modeling.chosenFolder, project.contents(ofFolder: chosen) == objects { return [chosen] }
        return project.wholeItems(objects).filter { project.folder($0) != nil && project.contents(ofFolder: $0).count > 1 }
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
