import SwiftUI

/// Joining everything that lies on top of each other. It starts from what was there before, so it can be done again with another distance.
struct OverlapMerge {
    /// A layer with the tiles that take part. With some points, only those are joined with what is close to them.
    struct Part {
        var layer: UUID
        var tiles: Set<Int>
        var points: Set<Int>?
    }

    var parts: [Part]
    /// Points that are closer than this become one, in pixels.
    var distance = 0.5
    /// Whatever is farther apart than this has nothing to do with each other.
    static let farthest = 999.0
    /// Whether there was anything to join.
    var isApplied = false
    /// The step of the editor that made this change.
    var step = 0

    var amount: Transformation.Amount { Transformation.Amount(value: distance, unit: .pixels) }
}

extension ModelingController {
    /// Joins what overlaps in the selection. Whole things are joined layer by layer, and points with whatever they touch.
    func mergeOverlapping() {
        guard !selection.isEmpty else { return }
        // Locked layers stay the way they are, and somebody who has chosen one wants to know why.
        if let layer = editor.project.layers.first(where: { selection.layers.contains($0.id) }), layer.isLocked {
            return editor.notice = .cannotChange(layer)
        }
        apply(OverlapMerge(parts: overlapParts))
    }

    private var overlapParts: [OverlapMerge.Part] {
        if takesWhole {
            let moved = movedLayers
            return editor.project.objects.flatMap { object in
                object.layers.filter { $0.isEditable && (moved.contains($0.id) || selection.objects.contains(object.id)) }
                    .map { OverlapMerge.Part(layer: $0.id, tiles: editor.isolation.seen($0, of: object.id).faces) }
            }
        }
        guard let layer = editor.activeLayer, layer.isEditable else { return [] }
        if takesParts { return [OverlapMerge.Part(layer: layer.id, tiles: everywhere.faces)] }
        // This joins parts, so it also reaches those that are not in hand.
        return [OverlapMerge.Part(layer: layer.id, tiles: editor.isolation.seen(layer).faces, points: everywhere.vertices(in: layer.mesh))]
    }

    private func apply(_ merge: OverlapMerge) {
        var merge = merge, pointCount = 0, tileCount = 0, next = selection, results: [UUID: Mesh] = [:]
        let project = editor.project, pixel = 1 / Float(project.pixelsPerUnit)
        for part in merge.parts {
            guard let mesh = project.mesh(ofLayer: part.layer), let joined = mesh.joiningOverlaps(
                within: Float(merge.distance) * pixel, among: part.tiles, only: part.points, pixel: pixel, mirror: mirror, clipping: clippedTileSizes) else { continue }
            (pointCount, tileCount) = (pointCount + joined.pointCount, tileCount + joined.tileCount)
            results[part.layer] = joined.mesh
            if !takesWhole { next = selection.moved(vertices: joined.vertices, faces: joined.faces) }
            // Hidden tiles that share a point with others may have moved along.
            let isHidden = editor.isolation.hiddenTiles(of: part.layer, mesh)
            if !isHidden.isEmpty { editor.isolation.tell(isHidden.indices.filter { joined.faces[$0] != nil }.map { isHidden[$0] }, about: joined.mesh) }
        }
        merge.isApplied = !results.isEmpty
        if merge.isApplied {
            editor.change(StepName("Merge Overlapping", Self.symbolForOverlaps)) { project in
                for object in project.objects.indices {
                    for layer in project.objects[object].layers.indices {
                        if let mesh = results[project.objects[object].layers[layer].id] { project.objects[object].layers[layer].mesh = mesh }
                    }
                }
            }
            if next != selection { selection = next }
            remember()
            isSelectionUsed = true
        }
        (lastTransformation, repeatableMove) = (nil, nil)
        merge.step = editor.changeCount
        lastMerge = merge
        editor.notice = Self.notice(pointCount, tileCount)
    }

    private static func notice(_ points: Int, _ tiles: Int) -> Editor.Notice {
        let text: LocalizedStringResource = switch (points, tiles) {
        case (0, 0): "Nothing overlaps"
        case (0, 1): "1 tile removed"
        case (0, _): "\(tiles) tiles removed"
        case (1, _): "1 point joined"
        default: "\(points) points joined"
        }
        return Editor.Notice(text: text, symbol: symbolForOverlaps)
    }

    static let symbolForOverlaps = "arrow.right.and.line.vertical.and.arrow.left"

    // MARK: Typing

    /// The last merge, for as long as nothing else has happened.
    var adjustableMerge: OverlapMerge? {
        guard tool == .select, !isDrawing, !movesOrigin, let last = lastMerge, last.step == editor.changeCount else { return nil }
        return last
    }

    /// Does the same once more with another distance, which replaces the step before.
    @discardableResult
    func setMergeDistance(_ value: Double) -> Double {
        guard var next = adjustableMerge, !value.isNaN else { return value }
        let value = min(max(value, 0), OverlapMerge.farthest)
        guard value != next.distance else { return value }
        if next.isApplied { editor.takeBackLastChange() }
        next.distance = value
        apply(next)
        return value
    }
}

extension Editor {
    /// Takes an object or a layer in hand and joins what overlaps in there.
    func mergeOverlapping(in item: Project.OutlineRow.Item) {
        mode = .model
        switch item {
        case .object(let id): modeling.select(objects: [id])
        case .layer(let id): modeling.select(layers: [id])
        case .folder, .part: return
        }
        modeling.mergeOverlapping()
    }
}

/// Joins everything that lies on top of each other. The same in every menu.
struct MergeOverlappingButton: View {
    var needs: LocalizedStringResource?
    let action: () -> Void

    var body: some View { MenuItem(title: "Merge Overlapping", symbol: ModelingController.symbolForOverlaps, needs: needs, action: action) }
}
