import UIKit
import simd

/// Working with several objects in one scene.
extension Editor {
    /// Continues with another object.
    func activate(_ id: UUID) {
        isolation.reach(.object(id))
        guard id != project.activeObjectID, project.objectIndex(id) != nil else { return }
        modeling.clearSelection()
        document.project.activate(id)
        selectTopLayer()
    }

    func addObject(inFolder folder: UUID? = nil) {
        change(StepName("Add Object", "cube")) { project in
            var object = SceneObject.empty(named: project.freeObjectName())
            // It belongs to the folder of the object in hand, or to the one that was chosen.
            object.folder = folder ?? project.activeObject.folder
            project.add(object)
        }
        selectTopLayer()
    }

    func deleteObjects(_ ids: Set<UUID>) {
        change(.delete) { project in
            // The last one stays, but empty.
            if ids.count >= project.objects.count { project.add(SceneObject.empty(named: String(localized: "Object 1"))) }
            project.removeObjects(ids)
        }
        selectTopLayer()
    }

    func updateObject(_ id: UUID, _ name: StepName? = nil, _ body: (inout SceneObject) -> Void) { change(name) { $0.updateObject(id, body) } }

    /// Shows or hides objects. Together they can be seen for as long as one of them can, like a folder.
    func toggleObjects(_ ids: Set<UUID>) {
        let isVisible = !isAnyVisible(ids)
        change(.show) { project in for index in project.objects.indices where ids.contains(project.objects[index].id) { project.objects[index].isVisible = isVisible } }
        if ids.contains(project.activeObjectID) { modeling.layersChanged() }
    }

    func isAnyVisible(_ ids: Set<UUID>) -> Bool { project.objects.contains { $0.isVisible && ids.contains($0.id) } }

    /// Moves, turns or scales whole objects in one undoable step.
    func transformObjects(_ ids: Set<UUID>, by matrix: simd_float4x4, _ name: StepName = .move) {
        guard matrix != .identity else { return }
        change(name) { project in for id in ids { project.updateObject(id) { $0.transform(by: matrix) } } }
    }

    /// Makes copies and returns their ids. A copy that was moved since it was made passes its movement on to the next copy,
    /// so that petals go around a flower and steps go up a stair. Linked copies follow every change of the others from then on, and any other
    /// copy goes its own way, also when the one it is made from is linked.
    @discardableResult
    func duplicateObjects(_ ids: Set<UUID>, linked: Bool = false) -> Set<UUID> {
        var copies: Set<UUID> = []
        change(linked ? .duplicate : StepName("Independent Copy", "square.on.square.dashed")) { project in
            for object in project.objects where ids.contains(object.id) {
                if linked { project.prepareLink(of: object.id) }
                guard let index = project.objectIndex(object.id) else { continue }
                var copy = project.objects[index].copied(named: project.freeObjectName(like: object.name))
                let movement = CanvasSettings.shared.repeatsMovement ? object.sinceCopy?.matrix : nil
                copy.sinceCopy = SceneObject.Movement(.identity)
                if !linked { copy.unlink() }
                if let movement, movement != .identity { copy.transform(by: movement) }
                project.add(copy, after: object.id)
                copies.insert(copy.id)
            }
        }
        selectTopLayer()
        return copies
    }

    /// Copies of linked objects are linked as well, until somebody separates them.
    func unlinkObjects(_ ids: Set<UUID>) {
        change(StepName("Make Independent", "personalhotspot.slash")) { project in for id in ids { project.updateObject(id) { $0.unlink() } } }
        notice = Notice(text: "No longer linked", symbol: "personalhotspot.slash")
    }

    /// Whether an object follows others.
    func hasLinkedCopies(_ id: UUID) -> Bool { project.linkedCopies(of: id).count > 1 }

    func duplicateObject(_ id: UUID, linked: Bool = false) { duplicateObjects([id], linked: linked) }
    func deleteObject(_ id: UUID) { deleteObjects([id]) }
    func copyObject(_ id: UUID) { copyObjects([id]) }

    // MARK: Clipboard

    /// Copies objects with their sheets, also for other projects.
    func copyObjects(_ ids: Set<UUID>) {
        var copy = project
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
                next.name = project.freeObjectName(like: next.name)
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

    /// The closest object that a ray hits, other than the active one. Locked layers let it through, like everywhere.
    func otherObject(hitBy ray: Ray) -> (id: UUID, layer: ModelLayer, tile: TileHit)? {
        var best: (id: UUID, layer: ModelLayer, tile: TileHit)?
        for object in project.objects where object.isVisible && object.id != project.activeObjectID {
            for layer in object.layers where (layer.isEditable || layer.isMade && layer.isReachable && modeling.reachesLevels) && !layer.isCollision && !isolation.hides(layer.id, of: object.id) {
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
