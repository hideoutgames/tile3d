import SwiftUI
import simd

/// Whatever is done on one side of the mirror also happens on the other ones.
extension ModelingController {
    /// The mirror that all tools follow. Whole objects are moved as they are.
    var mirror: Mirror? { selectsObjects ? nil : editor.mirror.current }

    /// The mirror for the next shape. When it is the first one, a flat mirror sits on top of it.
    func mirror(for solid: Solid) -> Mirror? {
        guard let mirror, mirror.axes.contains(1), solid.size.y > 0, editor.project.activeObject.isEmpty else { return mirror }
        return editor.mirror.rest(at: solid.origin.y + solid.size.y * tileLength)
    }

    func bones(_ reflection: Reflection) -> [Int32: Int32] { editor.project.skeleton.counterparts(in: reflection) }

    // MARK: Selection

    /// What mirrors the selection and is not selected itself.
    var twins: ModelSelection {
        guard let mirror, !selection.isEmpty, let mesh = editor.activeLayer?.mesh else { return ModelSelection() }
        // While a finger moves things, both sides keep their numbers. Whoever changes them says so.
        if case .transform = stroke, let known = cache.twins { return known.selection }
        let key = ModelingCache.TwinKey(version: selectionVersion, revision: mesh.revision, mirror: mirror)
        if let known = cache.twins, known.key == key { return known.selection }
        let twins = cache.twinTable(of: mesh, mirror)
        var result = ModelSelection()
        result.faces = twins.others(of: selection.faces.filter { $0 < mesh.faces.count }, twins.face)
        result.points = twins.others(of: selection.points.filter { $0 < mesh.vertices.count }, twins.point)
        result.edges = twins.others(of: selection.edges.filter { $0.b < mesh.vertices.count }, twins.edge)
        cache.twins = (key, result)
        return result
    }

    /// The selection on all sides.
    var everywhere: ModelSelection {
        let twins = twins
        var result = selection
        result.faces.formUnion(twins.faces)
        result.points.formUnion(twins.points)
        result.edges.formUnion(twins.edges)
        return result
    }

    /// The selection on one side only, if several sides are selected.
    var leading: ModelSelection {
        guard let mirror, let mesh = editor.activeLayer?.mesh else { return selection }
        let twins = cache.twinTable(of: mesh, mirror)
        var result = selection
        result.faces = twins.leading(selection.faces.filter { $0 < mesh.faces.count }, twins.face) { mesh.center(of: $0) }
        result.points = twins.leading(selection.points.filter { $0 < mesh.vertices.count }, twins.point) { mesh.position($0) }
        result.edges = twins.leading(selection.edges.filter { $0.b < mesh.vertices.count }, twins.edge) { (mesh.position($0.a) + mesh.position($0.b)) / 2 }
        return result
    }

    /// Moves the selected points, and the ones that mirror them along with them.
    func moveSelection(_ change: @escaping (SIMD3<Float>) -> SIMD3<Float>, keepsShape: Bool = false) {
        guard let mesh = editor.activeLayer?.mesh else { return }
        let result = PointMove(mesh, selectedVertices(in: mesh), keepsShape: keepsShape, mirror: mirror, clipping: clippedTileSizes).moved(change)
        editor.changeMesh { $0 = result }
    }

    /// Set when pictures are cut off instead of stretched. Parts are moved as they are, like objects, and collisions have no picture.
    var clippedTileSizes: [UUID: Float]? {
        guard settings.clipsTexture, !takesParts, !editsCollision else { return nil }
        // On a texture, something else begins right beside a face, so there is nothing more to show.
        return Dictionary(editor.project.sheets.filter { !$0.isUnwrapped }.map { ($0.id, Float($0.tileSize)) }) { first, _ in first }
    }

    // MARK: Making both sides the same

    /// One side of the mirror that can be copied to the other one.
    struct MirrorSide: Identifiable {
        var axis: Int
        var isUpper: Bool
        var title: LocalizedStringResource
        var symbol: String

        var id: Int { axis * 2 + (isUpper ? 1 : 0) }
    }

    /// Whether the active layer already looks the same on all sides, as far as it can be seen.
    var isSymmetric: Bool {
        guard let mirror, let mesh = seenLayer?.mesh else { return true }
        if let known = cache.symmetry, known.revision == mesh.revision, known.mirror == mirror { return known.isSymmetric }
        let result = mesh.missing(across: mirror).isEmpty
        cache.symmetry = (mesh.revision, mirror, result)
        return result
    }

    /// The sides that have something to copy, named the way they are seen right now.
    var mirrorSides: [MirrorSide] {
        guard let mirror, let layer = editor.activeLayer, layer.isEditable, let bounds = seenLayer?.mesh.bounds else { return [] }
        return mirror.axes.flatMap { axis -> [MirrorSide] in
            let isAcross = abs(editor.camera.right[axis]) > 0.6, isUpright = axis == 1
            // Whether the side that the axis points to is the one on the right, or in front, or on top.
            let isFirst = isUpright || (isAcross ? editor.camera.right[axis] > 0 : editor.camera.back[axis] > 0)
            return [true, false].compactMap { isUpper in
                guard isUpper ? bounds.max[axis] > mirror.place[axis] + Mirror.reach : bounds.min[axis] < mirror.place[axis] - Mirror.reach else { return nil }
                let (title, symbol): (LocalizedStringResource, String) = switch (isUpper == isFirst, isUpright, isAcross) {
                case (true, true, _): ("Top to Bottom", "arrow.down")
                case (false, true, _): ("Bottom to Top", "arrow.up")
                case (true, false, true): ("Right to Left", "arrow.left")
                case (false, false, true): ("Left to Right", "arrow.right")
                case (true, false, false): ("Front to Back", "arrow.up.right")
                case (false, false, false): ("Back to Front", "arrow.down.left")
                }
                return MirrorSide(axis: axis, isUpper: isUpper, title: title, symbol: symbol)
            }
        }
    }

    /// Replaces one side of the active layer by a copy of the other one.
    func copySide(_ side: MirrorSide) {
        guard canEdit(then: { self.copySide(side) }), let mirror, let mesh = editor.activeLayer?.mesh, let seen = seenLayer else { return }
        let reflection = Reflection(across: [side.axis], at: mirror.place)
        var result = seen.mesh.symmetric(across: side.axis, at: mirror.place, keepsUpper: side.isUpper, bones: bones(reflection))
        if seen.isPart {
            // Hidden tiles stay the way they are, together with the points that they share with others.
            let hidden = mesh.extracting(Set(mesh.faces.indices).subtracting(seen.faces)), shared = Set(seen.mesh.vertices.map(\.position))
            let first = result.vertices.count, isHidden = [Bool](repeating: false, count: result.faces.count) + hidden.faces.map { _ in true }
            result.append(hidden)
            let faces = result.weld(only: Set(result.vertices.indices[first...].filter { shared.contains(result.position($0)) })).faces
            editor.isolation.tell(faces.indices.filter { faces[$0] != nil }.map { isHidden[$0] }, about: result)
        }
        placedShape = nil
        clearSelection()
        editor.changeMesh(.mirror) { $0 = result }
    }
}
