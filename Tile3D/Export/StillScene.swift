import Foundation

/// Puts everything that stands still into a few large pieces.
///
/// The graphics chip draws a hundred thousand tiles in no time, but every single piece costs some of it. A picture takes several rounds over all of
/// them, and the canvas around it a few more, so a scene of many objects would hold up everything else.
nonisolated final class StillScene {
    private struct Key: Equatable {
        struct Layer: Equatable {
            var id: UUID
            var mesh: Revision
        }

        var layers: [Layer]
        var moving: Set<UUID>
        var sheets: [Revision]
        var tiles: [[MovingTile]]
    }

    private var known: (key: Key, objects: [SceneObject])?

    /// With fewer layers there is nothing to gain.
    private static let least = 12

    /// The same scene, as far as a picture of it goes. Objects that move stay as they are, and so does everything that shines, because a layer only
    /// has so many lamps.
    func joined(_ project: Project, moving: Set<UUID>) -> Project {
        let shown = project.objects.filter(\.isVisible)
        let layers = shown.flatMap { object in object.layers.filter(\.isShown).map { Key.Layer(id: $0.id, mesh: $0.mesh.revision) } }
        guard layers.count > Self.least else {
            known = nil
            return project
        }
        let key = Key(layers: layers, moving: moving, sheets: project.sheets.compactMap(\.glow?.image.revision), tiles: project.sheets.map(\.moving))
        if known?.key != key { known = (key, Self.join(shown, moving: moving, lights: Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in SheetLight(sheet).map { (sheet.id, $0) } }))) }
        guard let objects = known?.objects, let first = objects.first else { return project }
        var result = project
        result.objects = objects
        if !objects.contains(where: { $0.id == project.activeObjectID }) { result.activeObjectID = first.id }
        return result
    }

    /// Whatever comes later lies on top where two tiles are in the same place, so everything stays in its order.
    private static func join(_ objects: [SceneObject], moving: Set<UUID>, lights: [UUID: SheetLight]) -> [SceneObject] {
        var result: [SceneObject] = [], piece = Mesh()
        func finish() {
            if !piece.isEmpty { result.append(SceneObject(name: "", layers: [ModelLayer(name: "", mesh: piece)])) }
            piece = Mesh()
        }
        for object in objects {
            if moving.contains(object.id) {
                finish()
                result.append(object)
                continue
            }
            for layer in object.layers where layer.isShown && !layer.mesh.isEmpty {
                if layer.mesh.faces.contains(where: { face in lights[face.sheet]?.isClose(to: face) ?? false }) {
                    finish()
                    result.append(SceneObject(name: "", layers: [layer]))
                } else {
                    piece.append(layer.mesh)
                }
            }
        }
        finish()
        return result
    }
}
