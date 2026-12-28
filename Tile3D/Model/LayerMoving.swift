import Foundation
import simd

/// Layers that are moved as a whole, the way objects are.
nonisolated extension ModelLayer {
    /// Moves, turns or scales the layer. One that moves on its own keeps the point it turns around, because its middle is
    /// a different one after turning.
    mutating func transform(by matrix: simd_float4x4, isAnimated: Bool) {
        if isAnimated { pivot = pivotPoint }
        pivot = pivot.map(matrix.transform(point:))
        folder = folder.map { LayerFolder(middle: $0.middle.map(matrix.transform(point:))) }
        mesh.transform(by: matrix)
        stance = stance.after(matrix)
        moveLevel(by: matrix)
    }

    /// The grid of a level goes wherever its tiles go.
    mutating func moveLevel(by matrix: simd_float4x4) {
        if let place = level?.placement.matrix { level?.placement = SceneObject.Movement(matrix * place) }
    }

    /// Tells the layer that everything around it was moved as well. What a copy did in between then goes on at the new place.
    mutating func moveMemory(by matrix: simd_float4x4) {
        sinceCopy = sinceCopy.map { SceneObject.Movement(matrix * $0.matrix * matrix.inverse) }
    }

    /// Where the layer is held as a whole: at the point it turns around, or else in the middle of its bottom.
    var foot: SIMD3<Float>? { pivot ?? mesh.bounds.map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) } }
}

/// Everything here is about layers of the active object.
nonisolated extension Project {
    /// Layers together with everything that follows them. Hidden and locked ones stay where they are.
    func movable(_ ids: Set<UUID>) -> Set<UUID> {
        let chosen = layers.filter { ids.contains($0.id) && $0.isMovable }.map(\.id)
        let family = chosen.reduce(into: Set(chosen)) { $0.formUnion(followers(ofLayer: $1)) }
        return Set(layers.filter { family.contains($0.id) && $0.isMovable }.map(\.id))
    }

    /// Moves, turns or scales layers with everything that follows them, and turns their motion along with them.
    mutating func transformLayers(_ ids: Set<UUID>, by matrix: simd_float4x4) {
        let moving = movable(ids), animated = Set(clips.flatMap(\.tracks).map(\.target))
        for index in layers.indices where moving.contains(layers[index].id) {
            let id = layers[index].id
            layers[index].transform(by: matrix, isAnimated: animated.contains(.layer(id)))
            if ids.contains(id) {
                layers[index].sinceCopy = layers[index].sinceCopy.map { SceneObject.Movement(matrix * $0.matrix) }
            } else {
                layers[index].moveMemory(by: matrix)
            }
        }
        for index in clips.indices {
            clips[index].transform(by: matrix) { if case .layer(let id) = $0 { moving.contains(id) } else { false } }
        }
    }

    /// Copies a layer with everything that follows it. When asked to, the copy goes on the way this one was moved since it
    /// was made.
    mutating func copyLayer(_ id: UUID, repeatsMovement: Bool) -> UUID? {
        guard let old = layerIndex(id).map({ layers[$0] }), let copy = duplicateLayer(id, name: freeLayerName) else { return nil }
        layers[layerIndex(copy)!].sinceCopy = SceneObject.Movement(.identity)
        if repeatsMovement, let movement = old.sinceCopy?.matrix, movement != .identity { transformLayers([copy], by: movement) }
        return copy
    }

    /// Removes layers with everything that follows them. An object always keeps one layer.
    mutating func removeLayers(_ ids: Set<UUID>) {
        for id in movable(ids) { removeLayer(id) }
        if layers.isEmpty { layers = [ModelLayer(name: String(localized: "Layer 1"))] }
    }

    /// A name that no layer of the object has yet.
    func freeLayerName(like name: String) -> String {
        let names = Set(layers.map(\.name))
        guard names.contains(name) else { return name }
        let stem = name.replacing(/\s\d+$/, with: "")
        var number = 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    /// A project with nothing but some layers of the active object, for the clipboard.
    func extracting(layers ids: Set<UUID>) -> Project {
        let family = movable(ids)
        var result = self, object = activeObject
        object.layers = object.layers.filter { family.contains($0.id) }
        for index in object.layers.indices {
            object.layers[index].sinceCopy = nil
            if let parent = object.layers[index].parent, !family.contains(parent) { object.layers[index].parent = nil }
        }
        for index in object.clips.indices {
            object.clips[index].tracks.removeAll { if case .layer(let id) = $0.target { !family.contains(id) } else { true } }
        }
        object.clips.removeAll { $0.tracks.isEmpty }
        result.objects = [object]
        result.activeObjectID = object.id
        return result
    }

    /// Puts the layers of another object above one of the active object. Their ids have to be new. They keep their bones
    /// when both have the same skeleton, and their motion where both have the same clip. Returns the layers that follow no
    /// other one.
    mutating func insertLayers(of object: SceneObject, above sibling: UUID?) -> Set<UUID> {
        var new = object
        let hasSameBones = !skeleton.isEmpty && new.skeleton.bones.map(\.id) == skeleton.bones.map(\.id) && new.skeleton.bones.map(\.name) == skeleton.bones.map(\.name)
        for index in new.layers.indices {
            if !hasSameBones { new.layers[index].mesh.removeWeights() }
            new.layers[index].name = freeLayerName(like: new.layers[index].name)
        }
        layers.insert(contentsOf: new.layers, at: layerIndex(sibling).map { $0 + 1 } ?? layers.count)
        for clip in new.clips {
            guard let index = clips.firstIndex(where: { $0.id == clip.id }) ?? clips.firstIndex(where: { $0.name == clip.name }) else { continue }
            clips[index].tracks += clip.tracks
        }
        return Set(new.layers.filter { $0.parent == nil }.map(\.id))
    }
}
