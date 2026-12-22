import UIKit
import simd

/// Working with several objects in one scene.
extension Editor {
    /// Continues with another object.
    func activate(_ id: UUID) {
        guard id != project.activeObjectID, project.objectIndex(id) != nil else { return }
        modeling.clearSelection()
        document.project.activate(id)
        selectTopLayer()
    }

    func addObject() {
        change { $0.add(SceneObject.empty(named: $0.freeObjectName())) }
        selectTopLayer()
    }

    func deleteObjects(_ ids: Set<UUID>) {
        change { project in
            // The last one stays, but empty.
            if ids.count >= project.objects.count { project.add(SceneObject.empty(named: String(localized: "Object 1"))) }
            for id in ids { project.removeObject(id) }
        }
        selectTopLayer()
    }

    func updateObject(_ id: UUID, _ body: (inout SceneObject) -> Void) { change { $0.updateObject(id, body) } }

    /// Moves, turns or scales whole objects in one undoable step.
    func transformObjects(_ ids: Set<UUID>, by matrix: simd_float4x4) {
        guard matrix != .identity else { return }
        change { project in for id in ids { project.updateObject(id) { $0.transform(by: matrix) } } }
    }

    /// Makes copies and returns their ids. A copy that was moved since it was made passes its movement on to the next copy,
    /// so that petals go around a flower and steps go up a stair.
    @discardableResult
    func duplicateObjects(_ ids: Set<UUID>) -> Set<UUID> {
        var copies: Set<UUID> = []
        change { project in
            for object in project.objects where ids.contains(object.id) {
                var copy = object.copied(named: project.freeObjectName(like: object.name))
                let movement = CanvasSettings.shared.repeatsMovement ? object.sinceCopy?.matrix : nil
                copy.sinceCopy = SceneObject.Movement(.identity)
                if let movement, movement != .identity { copy.transform(by: movement) }
                project.add(copy, after: object.id)
                copies.insert(copy.id)
            }
        }
        selectTopLayer()
        return copies
    }

    func duplicateObject(_ id: UUID) { duplicateObjects([id]) }
    func deleteObject(_ id: UUID) { deleteObjects([id]) }
    func copyObject(_ id: UUID) { copyObjects([id]) }

    // MARK: Clipboard

    private static let clipboardType = "no.hideout.tile3d.objects"

    /// Copies objects with their sheets, also for other projects.
    func copyObjects(_ ids: Set<UUID>) {
        var copy = project
        copy.objects.removeAll { !ids.contains($0.id) }
        guard let first = copy.objects.first else { return }
        copy.activeObjectID = first.id
        let used = copy.usedSheets
        copy.sheets.removeAll { !used.contains($0.id) }
        guard let data = (try? ProjectPackage.write(copy))?.serializedRepresentation else { return }
        UIPasteboard.general.setData(data, forPasteboardType: Self.clipboardType)
        notice = Notice(text: "Copied", symbol: "doc.on.doc")
    }

    var canPasteObjects: Bool { UIPasteboard.general.contains(pasteboardTypes: [Self.clipboardType]) }

    /// Adds the copied objects and returns their ids. They appear where they were, or one tile beside it when that place is taken.
    @discardableResult
    func pasteObjects() -> Set<UUID> {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.clipboardType), let wrapper = FileWrapper(serializedRepresentation: data),
              let copied = try? ProjectPackage.read(wrapper) else { return [] }
        var pasted: Set<UUID> = []
        let density = Float(copied.pixelsPerUnit) / Float(project.pixelsPerUnit)
        change { project in
            let sheets = project.adopt(copied.sheets)
            for object in copied.objects {
                var next = object.copied(named: project.freeObjectName(like: object.name))
                next.sinceCopy = nil
                for layer in next.layers.indices {
                    next.layers[layer].mesh.edit { _, faces in
                        for face in faces.indices { faces[face].sheet = sheets[faces[face].sheet] ?? faces[face].sheet }
                    }
                }
                // Pixels keep their size when the other project counts more of them per tile.
                if density != 1 { next.transform(by: simd_float4x4(scale: SIMD3(repeating: density))) }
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
    func otherObject(hitBy ray: Ray) -> (id: UUID, layer: ModelLayer, face: Int, distance: Float)? {
        var best: (id: UUID, layer: ModelLayer, face: Int, distance: Float)?
        for object in project.objects where object.isVisible && object.id != project.activeObjectID {
            for layer in object.layers where layer.isEditable {
                if let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity { best = (object.id, layer, hit.face, hit.distance) }
            }
        }
        return best
    }

    private func selectTopLayer() {
        modeling.clearSelection()
        activeLayerID = project.layers.last?.id
        validate()
    }
}
