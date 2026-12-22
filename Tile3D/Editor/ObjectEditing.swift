import Foundation
import simd

private nonisolated extension Clip {
    /// Points tracks at the copies of the layers they moved.
    mutating func renewLayers(_ ids: [UUID: UUID]) {
        for track in tracks.indices {
            if case .layer(let old) = tracks[track].target, let new = ids[old] { tracks[track].target = .layer(new) }
        }
    }
}

/// Working with several objects in one scene.
extension Editor {
    /// Continues with another object. The view stays where it is.
    func activate(_ id: UUID) {
        let old = project.activeObject
        guard id != old.id, project.objectIndex(id) != nil else { return }
        modeling.clearSelection()
        document.project.activate(id)
        keepView(from: old)
        activeLayerID = project.layers.last?.id
        validate()
    }

    /// The canvas shows the space of the active object, so the camera has to change places when another one takes over.
    func keepView(from old: SceneObject) {
        let new = project.activeObject
        guard old.id != new.id || old.position != new.position || old.turn != new.turn else { return }
        camera.target = (new.matrix.inverse * old.matrix).transform(point: camera.target)
        camera.yaw += old.turn - new.turn
    }

    func addObject() {
        // A new object starts next to everything else, on a whole tile.
        let old = project.activeObject
        var object = SceneObject.empty(named: freeObjectName())
        object.position = old.position
        change { $0.add(object) }
        keepView(from: old)
        selectNewObject()
    }

    func duplicateObject(_ id: UUID) {
        guard let index = project.objectIndex(id) else { return }
        let old = project.activeObject
        var copy = project.objects[index]
        copy.id = UUID()
        copy.name = freeObjectName(like: copy.name)
        var ids: [UUID: UUID] = [:]
        for layer in copy.layers.indices {
            ids[copy.layers[layer].id] = UUID()
            copy.layers[layer].id = ids[copy.layers[layer].id]!
        }
        for layer in copy.layers.indices { copy.layers[layer].parent = copy.layers[layer].parent.flatMap { ids[$0] } }
        for clip in copy.clips.indices { copy.clips[clip].renewLayers(ids) }
        if let bounds = project.isolating(id).bounds {
            // The copy stands beside the original.
            copy.position.x += max(1, (bounds.max.x - bounds.min.x).rounded(.up) + 1)
        }
        change { $0.add(copy) }
        keepView(from: old)
        selectNewObject()
    }

    func deleteObject(_ id: UUID) {
        guard project.objects.count > 1 else { return }
        let old = project.activeObject
        change { $0.removeObject(id) }
        keepView(from: old)
        selectNewObject()
    }

    func updateObject(_ id: UUID, _ body: (inout SceneObject) -> Void) {
        let old = project.activeObject
        change { $0.updateObject(id, body) }
        keepView(from: old)
    }

    private func selectNewObject() {
        modeling.clearSelection()
        activeLayerID = project.layers.last?.id
        validate()
    }

    private func freeObjectName(like name: String? = nil) -> String {
        let names = Set(project.objects.map(\.name))
        let stem = name.map { $0.replacing(/\s\d+$/, with: "") } ?? String(localized: "Object")
        var number = name == nil ? project.objects.count + 1 : 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    /// The closest visible object that a ray hits, other than the active one.
    func otherObject(hitBy ray: Ray) -> (id: UUID, distance: Float)? {
        var best: (id: UUID, distance: Float)?
        for object in project.objects where object.isVisible && object.id != project.activeObjectID {
            let matrix = project.placement(of: object), back = matrix.inverse
            let local = Ray(origin: back.transform(point: ray.origin), direction: back.transform(direction: ray.direction))
            for layer in object.layers where layer.isVisible {
                if let hit = layer.mesh.hit(local), hit.distance < best?.distance ?? .infinity { best = (object.id, hit.distance) }
            }
        }
        return best
    }
}
