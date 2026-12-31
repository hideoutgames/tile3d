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
    /// How far the object was turned and scaled since it was made. Nil when it was not.
    var stance: Stance?
    /// Set for objects that always look the same as others.
    var link: ObjectLink?
    /// The folder that the object is in.
    var folder: UUID?
    /// Set for a folder with layers that belong together. It stays one when there is only a single layer left in it.
    var isFolder: Bool?
    /// Where somebody has put its mirror. Nil as long as that is wherever the object is the same on both sides.
    var mirrorPlace: SIMD3<Float>?

    /// A movement in a form that can be saved.
    struct Movement: Codable, Equatable, Sendable {
        private var columns: [SIMD4<Float>]

        init(_ matrix: simd_float4x4) { columns = [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3] }

        var matrix: simd_float4x4 { columns.count == 4 ? simd_float4x4(columns: (columns[0], columns[1], columns[2], columns[3])) : .identity }
    }

    var hasRig: Bool { !skeleton.isEmpty }
    /// Whether there is nothing to see. Collisions do not count.
    var isEmpty: Bool { layers.allSatisfy { $0.isCollision || $0.mesh.isEmpty } }

    /// The space that all layers take up, hidden ones included. Collisions only count when there is nothing else.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let picture = pictureLayers.compactMap(\.mesh.bounds), all = picture.isEmpty ? layers.compactMap(\.mesh.bounds) : picture
        guard let first = all.first else { return nil }
        return all.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
    }

    /// A new layer that stands on its own.
    static func empty(named name: String) -> SceneObject { SceneObject(name: name, layers: [ModelLayer(name: name)]) }

    /// Moves, turns or scales everything in the object at once. Shapes in it get more tiles when it grows, unless they are meant to stretch.
    mutating func transform(by matrix: simd_float4x4, _ scaling: LayerShape.Scaling = .grows) {
        origin = matrix.transform(point: origin)
        mirrorPlace = mirrorPlace.map { matrix.transform(point: $0).settled }
        let moving = Set(clips.flatMap(\.tracks).map(\.target))
        for index in layers.indices {
            layers[index].transform(by: matrix, isAnimated: moving.contains(.layer(layers[index].id)), scaling)
            layers[index].moveMemory(by: matrix)
        }
        skeleton.transform(by: matrix)
        for index in clips.indices { clips[index].transform(by: matrix) }
        sinceCopy = sinceCopy.map { Movement(matrix * $0.matrix) }
        stance = stance.after(matrix)
        link = link.map { ObjectLink(group: $0.group, placement: Movement(matrix * $0.placement.matrix)) }
    }

    /// The same object with other ids, so that both can be in one scene.
    func copied(named name: String) -> SceneObject {
        var copy = self
        copy.id = UUID()
        copy.rename(name)
        copy.rename(layers: Dictionary(copy.layers.map { ($0.id, UUID()) }) { first, _ in first })
        return copy
    }
}

nonisolated extension SceneObject: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, isVisible, origin, layers, skeleton, clips, sinceCopy, stance, link, folder, isFolder, mirrorPlace }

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
        stance = try container.decodeIfPresent(Stance.self, forKey: .stance)
        link = try container.decodeIfPresent(ObjectLink.self, forKey: .link)
        folder = try container.decodeIfPresent(UUID.self, forKey: .folder)
        isFolder = try container.decodeIfPresent(Bool.self, forKey: .isFolder)
        mirrorPlace = try container.decodeIfPresent(SIMD3<Float>.self, forKey: .mirrorPlace)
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

nonisolated extension SIMD3 where Scalar == Float {
    /// Takes away the tiny errors that turning by a right angle leaves behind, so that things stay on the grid.
    var settled: SIMD3<Float> {
        let near = (self * 1024).rounded(.toNearestOrAwayFromZero) / 1024
        return replacing(with: near, where: simd_abs(near - self) .< 2e-5)
    }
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

    /// Puts all layers of some objects into the first of them. Bones and clips only stay when just one of them has any.
    mutating func joinObjects(_ ids: [UUID]) {
        let joined = objects.filter { ids.contains($0.id) }
        guard joined.count > 1, let first = joined.first, let target = objectIndex(first.id) else { return }
        for other in joined.dropFirst() {
            var layers = other.layers
            // The bones of another skeleton have the same numbers, but they are somewhere else.
            if objects[target].hasRig { for index in layers.indices { layers[index].mesh.removeWeights() } } else { objects[target].skeleton = other.skeleton }
            objects[target].layers += layers
            if objects[target].clips.isEmpty { objects[target].clips = other.clips }
        }
        // Its linked copies stay what they were.
        objects[target].unlink()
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

    /// Everything that is visible as one object, for pictures at rest. Collisions are never a part of that.
    func merged() -> Project {
        let others = objects.filter { $0.isVisible && $0.id != activeObjectID }
        guard !others.isEmpty || !activeObject.isVisible || layers.contains(where: \.isCollision) else { return self }
        var result = self
        result.layers = activeObject.isVisible ? activeObject.pictureLayers : []
        result.layers += others.flatMap(\.pictureLayers)
        result.objects.removeAll { $0.id != result.activeObjectID }
        return result
    }

    /// The space that all visible objects take up.
    var sceneBounds: (min: SIMD3<Float>, max: SIMD3<Float>)? { merged().bounds }

    /// A name that nothing on its own and no folder in the scene has yet, apart from the folders that it is for. Without one to begin with, it is
    /// the next number for a layer.
    func freeObjectName(like name: String? = nil, inside homes: Set<UUID> = []) -> String {
        let names = Set(objects.map(\.name)).union(folders.lazy.filter { !homes.contains($0.id) }.map(\.name))
        if let name, !names.contains(name) { return name }
        let stem = name.map { $0.replacing(/\s\d+$/, with: "") } ?? String(localized: "Layer")
        var number = name == nil ? objects.count + 1 : 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }
}
