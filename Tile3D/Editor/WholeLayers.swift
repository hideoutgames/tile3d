import UIKit
import simd

/// Working with whole layers, whether they stand on their own or are inside of a folder with others that belong together.
extension Editor {
    /// Whether the list of the scene selects objects and layers as a whole, instead of only going on with them.
    var selectsWhole: Bool { mode == .model && modeling.tool == .select && modeling.elementKind == .object }
    private var hasWhole: Bool { mode == .model && modeling.selectsObjects }

    /// What the list marks as a whole: everything that is selected, or a folder that the next bone or key is for.
    var markedObjects: Set<UUID> {
        switch mode {
        case .model: hasWhole ? modeling.selection.objects : []
        case .rig, .animate: folderToBind.map(project.contents) ?? []
        case .level: modelsInHand
        case .pixel, .export: []
        }
    }

    /// Everything in the folder in hand, as long as work goes on with something in there. A folder with a level in it is only a place in the list.
    var modelsInHand: Set<UUID> {
        guard let folder = heldFolder, case let inside = project.contents(ofFolder: folder), inside.contains(project.activeObjectID), !project.hasLevel(inFolder: folder) else { return [] }
        return inside
    }

    /// Whether the list marks an object or a layer: the one that is selected as a whole, or else the layer in hand. An empty folder in hand takes
    /// the place of that.
    func isMarked(_ id: UUID) -> Bool {
        let whole = markedObjects
        if hasWhole { return whole.contains(id) || modeling.selection.layers.contains(id) }
        return whole.isEmpty ? id == activeLayer?.id && emptyFolderInHand == nil : whole.contains(id)
    }

    /// Whether everything in a folder is marked.
    func isFolderMarked(_ id: UUID) -> Bool {
        let whole = markedObjects
        guard !whole.isEmpty, case let inside = project.contents(ofFolder: id) else { return false }
        return !inside.isEmpty && whole.isSuperset(of: inside)
    }

    /// The row that the list keeps in sight.
    var markedRow: Project.OutlineRow.Item? {
        if case .layer(let id) = markedItem { project.row(ofLayer: id) } else { markedItem }
    }

    private var markedItem: Project.OutlineRow.Item? {
        if let emptyFolderInHand { return .folder(emptyFolderInHand) }
        guard hasWhole else {
            if mode == .level, let shape = levels.heldShape, let layer = project.object(ofLayer: shape.layer)?.layers.first(where: { $0.id == shape.layer }),
               let part = parts(of: layer).firstIndex(where: { $0.first.map(shape.faces.contains) ?? false }) { return .part(layer.id, part) }
            guard let layer = activeLayer else { return nil }
            if mode == .model, let face = modeling.takesParts ? modeling.selection.faces.min() : modeling.scope.heldLayer == layer.id ? modeling.seenLayer?.faces.min() : nil,
               let part = parts(of: layer).firstIndex(where: { $0.contains(face) }) { return .part(layer.id, part) }
            return .layer(layer.id)
        }
        // Of several, that is the one in hand, or the list would go to another one with every row that joins them.
        if modeling.selection.objects.contains(project.activeObjectID) { return .object(project.activeObjectID) }
        let layers = modeling.selection.layers
        return activeLayer.flatMap { layers.contains($0.id) ? .layer($0.id) : nil } ?? layers.first.map { .layer($0) }
    }

    // MARK: Parts

    /// The tiles of every part of a layer that stands on its own.
    func parts(of layer: ModelLayer) -> [[Int]] {
        // Nobody can take a level apart, or a shape.
        if layer.isMade || layer.shape != nil { return [] }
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
        guard canEditTiles(of: Set([target.id] + (project.objects.first { $0.id == target.id }?.onlyLayer.map { [$0.id] } ?? [])), then: { self.moveParts(numbers, of: id, to: target) }) else { return }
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
                (new.collision, new.ignoresBones, new.modifiers, new.texture) = (layer.collision, layer.ignoresBones, layer.modifiers, layer.texture)
                new.parent = project.layerIndex(target.id).map { project.layers[$0].id }
                project.layers.append(new)
                place = (new.id, 0)
            }
        }
        guard let place else { return }
        modeling.clearSelection()
        activateLayer(place.layer)
        if mode == .model { modeling.select(parts: Set(place.first..<place.first + mesh.faces.count), of: place.layer) }
    }

    // MARK: Whole things

    /// The objects among some that are not locked as a whole.
    func unlocked(_ objects: Set<UUID>) -> Set<UUID> { objects.isEmpty ? [] : Set(project.objects.filter { objects.contains($0.id) && !$0.isLocked }.map(\.id)) }

    /// Moves, turns or scales whole objects and layers in one undoable step. Locked ones stay where they are.
    func transform(_ things: ModelSelection, by matrix: simd_float4x4, _ name: StepName = .move) {
        let objects = unlocked(things.objects)
        guard matrix != .identity, !objects.isEmpty || !project.movable(things.layers).isEmpty else { return }
        change(name) { project in
            project.transformObjects(objects, by: matrix)
            project.transformLayers(things.layers, by: matrix)
        }
    }

    func transformLayers(_ ids: Set<UUID>, by matrix: simd_float4x4, _ name: StepName = .move) { transform(ModelSelection(layers: ids), by: matrix, name) }

    /// Makes copies that go on the way the last one was moved, and returns their ids. They are in the same folders as the originals.
    func duplicateLayers(_ ids: Set<UUID>) -> Set<UUID> {
        var copies: Set<UUID> = []
        let repeats = repeatsMovement(of: ids)
        change(.duplicate) { project in
            project.withinOwners(of: ids) { project in
                for id in project.layers.map(\.id) where ids.contains(id) {
                    if let copy = project.copyLayer(id, repeatsMovement: repeats) { copies.insert(copy) }
                }
            }
        }
        return copies
    }

    func deleteLayers(_ ids: Set<UUID>) {
        guard !project.movable(ids).isEmpty else { return }
        change(.delete) { $0.removeLayers(ids) }
        validate()
    }

    /// Deletes whole things, apart from locked ones. A folder goes along when everything in it does.
    func delete(_ things: ModelSelection) {
        let layers = project.owners(of: things.layers).flatMap(\.layers).filter { things.layers.contains($0.id) }, objects = unlocked(things.objects)
        guard !objects.isEmpty || layers.contains(where: { !$0.isLocked }) else { return notice = .cannotChange(layers.first ?? project.objects.first { things.objects.contains($0.id) }?.layers.first(where: \.isLocked)) }
        if !layers.isEmpty {
            change(.delete) { $0.removeLayers(things.layers, evenHidden: true) }
            validate()
        }
        guard !objects.isEmpty else { return }
        // Somebody who deletes the only thing in a folder may still need the folder, unless that is what was in hand.
        let folders = wholeFolders(in: objects).reduce(into: Set<UUID>()) { $0.formUnion(project.family(ofFolder: $1)) }
        deleteObjects(objects)
        if !folders.isEmpty { change(.delete) { project in for id in folders { project.dissolveFolder(id) } } }
    }

    /// Lets layers stand on their own that were in a folder with others that belong together. Returns their objects.
    @discardableResult
    func liftLayers(_ ids: Set<UUID>) -> Set<UUID> {
        var lifted: Set<UUID> = []
        change(StepName("Move Out of Folder", "arrow.up.left")) { project in lifted = Set(project.topmost(of: ids).compactMap { project.liftLayer($0) }) }
        validate()
        return lifted
    }

    // MARK: Clipboard

    /// Copies whole things with their sheets, also for other projects.
    func copy(_ things: ModelSelection) {
        guard !things.layers.isEmpty else { return copyObjects(things.objects) }
        if things.objects.isEmpty, project.owners(of: things.layers).count == 1 { return copyLayers(things.layers) }
        // Those that come from different places are on their own.
        var copy = project
        let lifted = copy.topmost(of: things.layers).compactMap { copy.liftLayer($0) }
        copyObjects(things.objects.union(lifted), of: copy)
    }

    /// Copies layers of one object. They keep their bones when they go into another one with the same.
    func copyLayers(_ ids: Set<UUID>) {
        guard let owner = project.owners(of: ids).first else { return }
        let copy = project.focusing(on: owner.id).extracting(layers: ids)
        if !copy.layers.isEmpty { putOnClipboard(copy, as: .layers) }
    }

    var canPasteLayers: Bool { Clipboard.content == .layers }

    /// Adds the copied layers. With a folder in hand whose layers belong together they go in there, and everywhere else they stand on their own.
    /// They appear where they were, or one tile beside it when that place is taken.
    func pasteLayers() -> ModelSelection {
        guard let copied = Clipboard.take(.layers) else { return ModelSelection() }
        var pasted = ModelSelection()
        change(.paste) { project in
            guard var next = project.adoptObjects(of: copied).first else { return }
            let home = project.activeObject, isInside = home.onlyLayer == nil
            let places = (isInside ? home.layers : project.allLayers).compactMap(\.mesh.bounds), step = activeSheet.map(project.tileLength) ?? 1
            while let bounds = next.bounds, places.contains(where: { $0.min == bounds.min && $0.max == bounds.max }) {
                next.transform(by: simd_float4x4(translation: .right * step))
            }
            guard !isInside else { return pasted.layers = project.insertLayers(of: next, above: activeLayer?.id) }
            (next.skeleton, next.folder) = (Skeleton(), home.folder)
            for index in next.layers.indices { next.layers[index].mesh.removeWeights() }
            next.rename(project.freeObjectName(like: next.onlyLayer?.name ?? next.name))
            if let foot = next.onlyLayer?.foot { next.origin = foot }
            project.add(next)
            pasted.objects = Set(project.takeApart(next.id))
        }
        return pasted
    }
}
