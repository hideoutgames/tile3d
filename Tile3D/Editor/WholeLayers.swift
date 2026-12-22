import UIKit
import simd

/// Working with whole layers of the active object, the way one works with whole objects.
extension Editor {
    /// Whether the list of the scene selects objects and layers as a whole, instead of only going on with them.
    var selectsWhole: Bool { mode == .model && modeling.selectsObjects }

    /// Whether the list marks an object or a layer: the one that is selected as a whole, or else the layer in hand.
    func isMarked(_ id: UUID) -> Bool {
        selectsWhole ? modeling.selection.objects.contains(id) || modeling.selection.layers.contains(id) : id == activeLayer?.id
    }

    /// The row that the list keeps in sight.
    var markedRow: UUID? {
        guard selectsWhole else { return activeLayer?.id }
        return modeling.selection.layers.first ?? (modeling.selection.objects.contains(project.activeObjectID) ? project.activeObjectID : nil)
    }

    /// Moves, turns or scales layers and everything that follows them, in one undoable step.
    func transformLayers(_ ids: Set<UUID>, by matrix: simd_float4x4) {
        guard matrix != .identity, !project.movable(ids).isEmpty else { return }
        change { $0.transformLayers(ids, by: matrix) }
    }

    /// Makes copies that go on the way the last one was moved, and returns their ids.
    func duplicateLayers(_ ids: Set<UUID>) -> Set<UUID> {
        var copies: Set<UUID> = []
        change { project in
            for id in project.layers.map(\.id) where ids.contains(id) {
                if let copy = project.copyLayer(id, repeatsMovement: CanvasSettings.shared.repeatsMovement) { copies.insert(copy) }
            }
        }
        return copies
    }

    func deleteLayers(_ ids: Set<UUID>) {
        guard !project.movable(ids).isEmpty else { return }
        change { $0.removeLayers(ids) }
        validate()
    }

    /// Makes an object of its own out of a layer and everything that follows it.
    func moveLayerToNewObject(_ id: UUID) {
        guard let layer = project.layerIndex(id).map({ project.layers[$0] }) else { return }
        change { project in
            let object = SceneObject(name: project.freeObjectName(like: layer.name), origin: layer.foot ?? .zero, layers: [])
            project.add(object)
            project.moveLayer(id, toObject: object.id, under: nil, above: nil)
        }
        activeLayerID = id
        validate()
    }

    // MARK: Clipboard

    private static let layerType = "no.hideout.tile3d.layers"

    func copyLayers(_ ids: Set<UUID>) {
        var copy = project.extracting(layers: ids)
        guard !copy.layers.isEmpty else { return }
        let used = copy.usedSheets
        copy.sheets.removeAll { !used.contains($0.id) }
        guard let data = (try? ProjectPackage.write(copy))?.serializedRepresentation else { return }
        UIPasteboard.general.setData(data, forPasteboardType: Self.layerType)
        notice = Notice(text: "Copied", symbol: "doc.on.doc")
    }

    var canPasteLayers: Bool { UIPasteboard.general.contains(pasteboardTypes: [Self.layerType]) }

    /// Adds the copied layers to the active object and returns their ids. They appear where they were, or one tile beside
    /// it when that place is taken.
    func pasteLayers() -> Set<UUID> {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.layerType), let wrapper = FileWrapper(serializedRepresentation: data),
              let copied = try? ProjectPackage.read(wrapper) else { return [] }
        var pasted: Set<UUID> = []
        change { project in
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
