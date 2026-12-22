import Foundation
import simd

/// One thing in the scene, such as a character or a house, with parts, bones and motions of its own.
///
/// Everything in it is stored right where it is in the scene, so objects never need converting into each other's space.
nonisolated struct SceneObject: Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    /// The point that the object stands on and turns around. On its own, it stands with this point in the middle of the scene.
    var origin = SIMD3<Float>.zero
    var layers: [ModelLayer]
    /// Empty for objects without a rig.
    var skeleton = Skeleton()
    var clips: [Clip] = []
    /// How the object has been moved since it was copied from another one. Nil for objects that are no copies.
    var sinceCopy: Movement?

    /// A movement in a form that can be saved.
    struct Movement: Codable, Sendable {
        private var columns: [SIMD4<Float>]

        init(_ matrix: simd_float4x4) { columns = [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3] }

        var matrix: simd_float4x4 { columns.count == 4 ? simd_float4x4(columns: (columns[0], columns[1], columns[2], columns[3])) : .identity }
    }

    var hasRig: Bool { !skeleton.isEmpty }
    var isEmpty: Bool { layers.allSatisfy(\.mesh.isEmpty) }

    /// The space that all layers take up, hidden ones included.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let all = layers.compactMap(\.mesh.bounds)
        guard let first = all.first else { return nil }
        return all.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
    }

    static func empty(named name: String) -> SceneObject {
        SceneObject(name: name, layers: [ModelLayer(name: String(localized: "Layer 1"))])
    }

    /// Moves, turns or scales everything in the object at once.
    mutating func transform(by matrix: simd_float4x4) {
        origin = matrix.transform(point: origin)
        let moving = Set(clips.flatMap(\.tracks).map(\.target))
        for index in layers.indices {
            // The middle of a layer is a different one after turning, so a layer that moves on its own keeps its old one.
            if moving.contains(.layer(layers[index].id)) { layers[index].pivot = layers[index].pivotPoint }
            layers[index].pivot = layers[index].pivot.map(matrix.transform(point:))
            layers[index].mesh.transform(by: matrix)
        }
        skeleton.transform(by: matrix)
        for index in clips.indices { clips[index].transform(by: matrix) }
        sinceCopy = sinceCopy.map { Movement(matrix * $0.matrix) }
    }

    /// The same object with other ids, so that both can be in one scene.
    func copied(named name: String) -> SceneObject {
        var copy = self
        (copy.id, copy.name) = (UUID(), name)
        var ids: [UUID: UUID] = [:]
        for index in copy.layers.indices {
            ids[copy.layers[index].id] = UUID()
            copy.layers[index].id = ids[copy.layers[index].id]!
        }
        for index in copy.layers.indices { copy.layers[index].parent = copy.layers[index].parent.flatMap { ids[$0] } }
        for clip in copy.clips.indices {
            for track in copy.clips[clip].tracks.indices {
                if case .layer(let old) = copy.clips[clip].tracks[track].target, let new = ids[old] { copy.clips[clip].tracks[track].target = .layer(new) }
            }
        }
        return copy
    }
}

nonisolated extension SceneObject: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, isVisible, origin, layers, skeleton, clips, sinceCopy }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isVisible = try container.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        origin = try container.decodeIfPresent(SIMD3<Float>.self, forKey: .origin) ?? .zero
        layers = try container.decode([ModelLayer].self, forKey: .layers)
        skeleton = try container.decodeIfPresent(Skeleton.self, forKey: .skeleton) ?? Skeleton()
        clips = try container.decodeIfPresent([Clip].self, forKey: .clips) ?? []
        sinceCopy = try container.decodeIfPresent(Movement.self, forKey: .sinceCopy)
    }
}

// MARK: Transforming

nonisolated extension simd_float4x4 {
    /// The turning part, without moving and scaling. It mirrors when the matrix does.
    var directions: simd_float3x3 {
        simd_float3x3(columns.0.xyz.normalizedOrZero, columns.1.xyz.normalizedOrZero, columns.2.xyz.normalizedOrZero)
    }

    var isMirroring: Bool { simd_determinant(directions) < 0 }

    static func around(_ point: SIMD3<Float>, _ change: simd_float4x4) -> simd_float4x4 {
        simd_float4x4(translation: point) * change * simd_float4x4(translation: -point)
    }
}

nonisolated extension Mesh {
    mutating func transform(by matrix: simd_float4x4) {
        let mirrors = matrix.isMirroring
        edit { vertices, faces in
            for index in vertices.indices { vertices[index].position = matrix.transform(point: vertices[index].position).settled }
            if mirrors { for index in faces.indices { faces[index].reverse() } }
        }
    }
}

private nonisolated extension SIMD3 where Scalar == Float {
    /// Takes away the tiny errors that turning by a right angle leaves behind, so that things stay on the grid.
    var settled: SIMD3<Float> {
        let near = (self * 1024).rounded(.toNearestOrAwayFromZero) / 1024
        return replacing(with: near, where: simd_abs(near - self) .< 2e-5)
    }
}

nonisolated extension Skeleton {
    /// Moves the bones, and what is known about the front and the middle of the body.
    mutating func transform(by matrix: simd_float4x4) {
        guard !isEmpty else { return }
        for bone in bones {
            update(bone.id) {
                $0.head = matrix.transform(point: $0.head)
                $0.tail = matrix.transform(point: $0.tail)
            }
        }
        let front = facing, turned = matrix.directions * front.forward
        let next = Facing.allCases.max { dot($0.forward, turned) < dot($1.forward, turned) }!
        if let old = center {
            var point = SIMD3<Float>.zero
            point[front.mirrorAxis] = old
            // Between two right angles there is no such plane along an axis anymore.
            center = dot(next.forward, turned) > 0.999 ? matrix.transform(point: point)[next.mirrorAxis] : nil
        }
        facing = next
    }
}

nonisolated extension Clip {
    /// Poses are relative to the rest pose, along the axes of the scene, so they turn with the object.
    mutating func transform(by matrix: simd_float4x4) {
        let directions = matrix.directions, sign: Float = matrix.isMirroring ? -1 : 1
        for index in tracks.indices {
            tracks[index].changePoses { pose in
                pose.translation = matrix.transform(direction: pose.translation)
                pose.rotation = simd_quatf(vector: SIMD4(directions * pose.rotation.imag * sign, pose.rotation.real))
                // Stretching along an axis only has a counterpart after a turn by right angles.
                let scale = simd_abs(directions * pose.scale)
                if directions.isAlongAxes { pose.scale = scale }
            }
        }
    }
}

private nonisolated extension simd_float3x3 {
    var isAlongAxes: Bool { [columns.0, columns.1, columns.2].allSatisfy { simd_abs($0).max() > 0.9999 } }
}

// MARK: Objects of a project

nonisolated extension Project {
    var activeObject: SceneObject { objects[objectIndex(activeObjectID) ?? 0] }

    func objectIndex(_ id: UUID?) -> Int? { objects.firstIndex { $0.id == id } }

    /// Whether there is nothing in the whole scene.
    var isSceneEmpty: Bool { objects.allSatisfy(\.isEmpty) }

    /// The layers of every object.
    var allLayers: [ModelLayer] { objects.flatMap(\.layers) }

    mutating func activate(_ id: UUID) {
        if objectIndex(id) != nil { activeObjectID = id }
    }

    mutating func updateObject(_ id: UUID, _ change: (inout SceneObject) -> Void) {
        if let index = objectIndex(id) { change(&objects[index]) }
    }

    /// Adds an object after another one, or after the active one, and continues with it.
    mutating func add(_ object: SceneObject, after other: UUID? = nil) {
        objects.insert(object, at: (objectIndex(other ?? activeObjectID) ?? objects.count - 1) + 1)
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

    /// Puts all layers of some objects into the first of them. Bones and clips only stay when just one of them has any.
    mutating func joinObjects(_ ids: [UUID]) {
        let joined = objects.filter { ids.contains($0.id) }
        guard joined.count > 1, let first = joined.first, let target = objectIndex(first.id) else { return }
        for other in joined.dropFirst() {
            objects[target].layers += other.layers
            if objects[target].skeleton.isEmpty { objects[target].skeleton = other.skeleton }
            if objects[target].clips.isEmpty { objects[target].clips = other.clips }
        }
        objects.removeAll { object in joined.dropFirst().contains { $0.id == object.id } }
        activeObjectID = first.id
    }

    /// A project with only one object, which stands in the middle of the scene.
    func isolating(_ id: UUID) -> Project {
        guard let index = objectIndex(id) else { return self }
        var result = self
        var object = objects[index]
        if object.origin != .zero { object.transform(by: simd_float4x4(translation: -object.origin)) }
        result.objects = [object]
        result.activeObjectID = id
        return result
    }

    /// Everything that is visible as one object, for pictures at rest.
    func merged() -> Project {
        let others = objects.filter { $0.isVisible && $0.id != activeObjectID }
        guard !others.isEmpty || !activeObject.isVisible else { return self }
        var result = self
        if !activeObject.isVisible { result.layers = [] }
        result.layers += others.flatMap(\.layers)
        result.objects.removeAll { $0.id != result.activeObjectID }
        return result
    }

    /// The space that all visible objects take up.
    var sceneBounds: (min: SIMD3<Float>, max: SIMD3<Float>)? { merged().bounds }

    /// A name that no object has yet.
    func freeObjectName(like name: String? = nil) -> String {
        let names = Set(objects.map(\.name))
        if let name, !names.contains(name) { return name }
        let stem = name.map { $0.replacing(/\s\d+$/, with: "") } ?? String(localized: "Object")
        var number = name == nil ? objects.count + 1 : 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }
}
