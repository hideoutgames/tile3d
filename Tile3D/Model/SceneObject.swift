import Foundation
import simd

/// One thing in the scene, such as a character or a house, with parts, bones and motions of its own.
nonisolated struct SceneObject: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    /// Where the object stands in the scene.
    var position = SIMD3<Float>.zero
    /// How far it is turned around the vertical axis.
    var turn: Float = 0
    var layers: [ModelLayer]
    /// Empty for objects without a rig.
    var skeleton = Skeleton()
    var clips: [Clip] = []

    var hasRig: Bool { !skeleton.isEmpty }
    var isEmpty: Bool { layers.allSatisfy(\.mesh.isEmpty) }

    /// Leads from the space of the object into the scene.
    var matrix: simd_float4x4 { simd_float4x4(translation: position, rotation: simd_quatf(angle: turn, axis: .up)) }

    static func empty(named name: String) -> SceneObject {
        SceneObject(name: name, layers: [ModelLayer(name: String(localized: "Layer 1"))])
    }
}

// MARK: Objects of a project

nonisolated extension Project {
    var activeObject: SceneObject { objects[objectIndex(activeObjectID) ?? 0] }

    func objectIndex(_ id: UUID?) -> Int? { objects.firstIndex { $0.id == id } }

    /// Whether there is nothing in the whole scene.
    var isSceneEmpty: Bool { objects.allSatisfy(\.isEmpty) }

    /// Everything on the canvas happens in the space of the active object. This leads there from the scene.
    var sceneToCanvas: simd_float4x4 { activeObject.matrix.inverse }

    /// Leads from another object to the canvas.
    func placement(of object: SceneObject) -> simd_float4x4 { object.id == activeObject.id ? .identity : sceneToCanvas * object.matrix }

    /// The layers of every object.
    var allLayers: [ModelLayer] { objects.flatMap(\.layers) }

    mutating func activate(_ id: UUID) {
        if objectIndex(id) != nil { activeObjectID = id }
    }

    mutating func updateObject(_ id: UUID, _ change: (inout SceneObject) -> Void) {
        if let index = objectIndex(id) { change(&objects[index]) }
    }

    /// Adds an object after the active one and continues with it.
    mutating func add(_ object: SceneObject) {
        objects.insert(object, at: (objectIndex(activeObjectID) ?? objects.count - 1) + 1)
        activeObjectID = object.id
    }

    /// A scene always keeps one object.
    mutating func removeObject(_ id: UUID) {
        guard objects.count > 1, let index = objectIndex(id) else { return }
        objects.remove(at: index)
        if activeObjectID == id { activeObjectID = objects[max(index - 1, 0)].id }
    }

    mutating func moveObjects(from source: IndexSet, to destination: Int) {
        let moved = source.map { objects[$0] }
        let place = destination - source.count { $0 < destination }
        for index in source.reversed() { objects.remove(at: index) }
        objects.insert(contentsOf: moved, at: min(max(place, 0), objects.count))
    }

    /// A project with only one object, standing in the middle of the scene.
    func isolating(_ id: UUID) -> Project {
        guard let index = objectIndex(id) else { return self }
        var result = self
        var object = objects[index]
        (object.position, object.turn) = (.zero, 0)
        result.objects = [object]
        result.activeObjectID = id
        return result
    }

    /// Everything that is visible, at rest, as one object in the space of the canvas.
    func merged() -> Project {
        guard objects.contains(where: { $0.id != activeObjectID && $0.isVisible }) else { return self }
        var result = self
        for object in objects where object.id != activeObjectID && object.isVisible {
            let matrix = placement(of: object)
            for var layer in object.layers {
                layer.mesh.edit { vertices, _ in
                    for index in vertices.indices { vertices[index].position = matrix.transform(point: vertices[index].position) }
                }
                result.layers.append(layer)
            }
        }
        result.objects.removeAll { $0.id != result.activeObjectID }
        return result
    }

    /// The space that all visible objects take up, in the space of the canvas.
    var sceneBounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var result: (min: SIMD3<Float>, max: SIMD3<Float>)?
        for object in objects where object.isVisible {
            let matrix = placement(of: object)
            for box in object.layers.filter(\.isVisible).compactMap(\.mesh.bounds) {
                for corner in 0..<8 {
                    let point = matrix.transform(point: SIMD3(
                        corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y, corner & 4 == 0 ? box.min.z : box.max.z))
                    result = result.map { (simd_min($0.min, point), simd_max($0.max, point)) } ?? (point, point)
                }
            }
        }
        return result
    }
}
