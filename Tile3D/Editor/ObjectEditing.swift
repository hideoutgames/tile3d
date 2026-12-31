import UIKit
import simd

/// Working with several objects in one scene.
extension Editor {
    /// Continues with another object.
    func activate(_ id: UUID) {
        isolation.reach(.object(id))
        heldFolder = nil
        guard id != project.activeObjectID, project.objectIndex(id) != nil else { return }
        modeling.clearSelection()
        document.project.activate(id)
        selectTopLayer()
    }

    /// Adds a layer that stands on its own.
    func addObject(inFolder folder: UUID? = nil, named name: String? = nil) {
        change(.addLayer) { project in
            var object = SceneObject.empty(named: project.freeObjectName(like: name))
            // It belongs to the folder of the object in hand, or to the one that was chosen.
            let home = folder ?? project.activeObject.folder, isFirst = home.map { project.contents(ofFolder: $0).isEmpty } ?? false
            if !isFirst { object.folder = home }
            project.add(object)
            // The first thing in a folder comes to where the folder is, and not the other way around.
            if isFirst { project.place([object.id], in: home, above: nil) }
        }
        selectTopLayer()
    }

    func deleteObjects(_ ids: Set<UUID>) {
        change(.delete) { project in
            // The last one stays, but empty.
            if ids.count >= project.objects.count { project.add(SceneObject.empty(named: String(localized: "Layer 1"))) }
            project.removeObjects(ids)
        }
        selectTopLayer()
    }

    func updateObject(_ id: UUID, _ name: StepName? = nil, _ body: (inout SceneObject) -> Void) { change(name) { $0.updateObject(id, body) } }

    /// Shows or hides objects. Together they can be seen for as long as one of them can, like a folder.
    func toggleObjects(_ ids: Set<UUID>) {
        let isVisible = !isAnyVisible(ids)
        change(.show) { project in
            for index in project.objects.indices where ids.contains(project.objects[index].id) {
                project.objects[index].isVisible = isVisible
                // The layer that people take for the whole may have been hidden by itself.
                guard isVisible, let only = project.objects[index].onlyLayer, !only.isVisible else { continue }
                let shown = project.alone(project.objects[index]).family(of: [only.id])
                for layer in project.objects[index].layers.indices where shown.contains(project.objects[index].layers[layer].id) { project.objects[index].layers[layer].isVisible = true }
            }
        }
        if ids.contains(project.activeObjectID) { modeling.layersChanged() }
    }

    func isAnyVisible(_ ids: Set<UUID>) -> Bool { project.objects.contains { ids.contains($0.id) && $0.isShown } }

    /// Gives a layer or a folder another name. What people see as one thing has a single name, inside and outside.
    func rename(_ item: Project.OutlineRow.Item, _ name: String) {
        switch item {
        case .folder(let id): updateFolder(id, .rename) { $0.name = name }
        case .object(let id): updateObject(id, .rename) { $0.rename(name) }
        case .layer(let id): updateLayer(id, .rename) { $0.name = name }
        case .part: break
        }
    }

    /// Moves, turns or scales whole objects in one undoable step.
    func transformObjects(_ ids: Set<UUID>, by matrix: simd_float4x4, _ name: StepName = .move) { transform(ModelSelection(objects: ids), by: matrix, name) }

    /// Whether a copy of some layers or folders goes on the way that they were moved since they were made.
    func repeatsMovement(of ids: Set<UUID>) -> Bool { CanvasSettings.shared.repeatsMovement && !ids.isEmpty && ids.isSubset(of: freshCopies) }

    /// Makes copies that always look the same as the originals, and returns their ids. A copy that was moved since it was made passes its movement
    /// on to the next copy, so that petals go around a flower and steps go up a stair. That ends as soon as something else was selected.
    ///
    /// Copies are in the same folder as their original. Of a whole folder, they are in a new one.
    @discardableResult
    func duplicateObjects(_ ids: Set<UUID>) -> Set<UUID> {
        var copies: Set<UUID> = []
        let repeats = repeatsMovement(of: ids), folders = wholeFolders(in: ids), inside = folders.reduce(into: Set<UUID>()) { $0.formUnion(project.contents(ofFolder: $1)) }
        change(.duplicate) { project in
            for folder in folders {
                if let copy = project.duplicateFolder(folder, repeatsMovement: repeats) { copies.formUnion(project.contents(ofFolder: copy)) }
            }
            for object in project.objects where ids.contains(object.id) && !inside.contains(object.id) {
                project.prepareLink(of: object.id)
                guard let index = project.objectIndex(object.id) else { continue }
                var copy = project.objects[index].copied(named: project.freeObjectName(like: object.name))
                let movement = repeats ? object.sinceCopy?.matrix : nil
                copy.sinceCopy = SceneObject.Movement(.identity)
                if let movement, movement != .identity { copy.transform(by: movement) }
                project.add(copy, after: object.id)
                copies.insert(copy.id)
            }
        }
        selectTopLayer()
        return copies
    }

    /// Lets every one of these objects go its own way.
    func unlinkObjects(_ ids: Set<UUID>) {
        change(StepName("Unlink", "personalhotspot.slash")) { project in for id in ids { project.updateObject(id) { $0.unlink() } } }
        notice = Notice(text: "No longer linked", symbol: "personalhotspot.slash")
    }

    /// The ways to let objects go their own way: only these, or all of their linked copies as well. None when they have no links.
    func waysToUnlink(_ ids: Set<UUID>) -> [WayToUnlink] {
        let all = project.linkedCopies(of: ids), own = ids.intersection(all)
        guard !all.isEmpty else { return [] }
        // One of two leaves nothing behind that the other one could be linked with, so there is only one way.
        let left = Dictionary(grouping: project.objects.filter { all.contains($0.id) && !own.contains($0.id) }) { $0.link?.group }
        guard left.values.contains(where: { $0.count > 1 }) else { return [WayToUnlink(title: "Unlink", objects: all)] }
        return [own.count > 1 ? WayToUnlink(title: "Unlink \(own.count) Copies", objects: own) : WayToUnlink(title: "Unlink", objects: own), WayToUnlink(title: "Unlink All \(all.count) Copies", objects: all)]
    }

    struct WayToUnlink {
        let title: LocalizedStringResource
        let objects: Set<UUID>
    }

    func duplicateObject(_ id: UUID) { duplicateObjects([id]) }
    func deleteObject(_ id: UUID) { deleteObjects([id]) }
    func copyObject(_ id: UUID) { copyObjects([id]) }

    // MARK: Clipboard

    /// Copies objects with their sheets, also for other projects.
    func copyObjects(_ ids: Set<UUID>, of source: Project? = nil) {
        var copy = source ?? project
        copy.objects.removeAll { !ids.contains($0.id) }
        guard let first = copy.objects.first else { return }
        copy.activeObjectID = first.id
        putOnClipboard(copy, as: .objects)
    }

    var canPasteObjects: Bool { Clipboard.content == .objects }

    /// Adds the copied objects and returns their ids. They appear where they were, or one tile beside it when that place is taken.
    @discardableResult
    func pasteObjects() -> Set<UUID> {
        guard let copied = Clipboard.take(.objects) else { return [] }
        var pasted: Set<UUID> = []
        change(.paste) { project in
            for var next in project.adoptObjects(of: copied) {
                next.rename(project.freeObjectName(like: next.name))
                while project.objects.contains(where: { $0.origin == next.origin && $0.bounds?.min == next.bounds?.min }) {
                    next.transform(by: simd_float4x4(translation: .right * (activeSheet.map(project.tileLength) ?? 1)))
                }
                project.add(next)
                pasted.insert(next.id)
            }
        }
        selectTopLayer()
        return pasted
    }

    // MARK: Finding

    /// The closest object that a ray hits, other than the active one. Locked layers let it through, unless something is built on them.
    func otherObject(hitBy ray: Ray) -> (id: UUID, layer: ModelLayer, tile: TileHit)? {
        var best: (id: UUID, layer: ModelLayer, tile: TileHit)?
        for object in project.objects where object.isVisible && object.id != project.activeObjectID {
            for layer in object.layers where (layer.isEditable || layer.isMade && layer.isReachable && modeling.reachesLevels || modeling.buildsOn(layer)) && !layer.isCollision && !isolation.hides(layer.id, of: object.id) {
                if let hit = isolation.seen(layer, of: object.id).hit(ray), hit.shows(over: best?.tile) { best = (object.id, layer, hit) }
            }
        }
        return best
    }

    private func selectTopLayer() {
        modeling.clearSelection()
        activeLayerID = project.topLayer?.id
        validate()
    }
}
