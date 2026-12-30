import Foundation
import simd

/// Layers that are moved as a whole, the way objects are.
nonisolated extension ModelLayer {
    /// Moves, turns or scales the layer. One that moves on its own keeps the point it turns around, because its middle is
    /// a different one after turning.
    mutating func transform(by matrix: simd_float4x4, isAnimated: Bool, _ scaling: LayerShape.Scaling = .grows) {
        if isAnimated { pivot = pivotPoint }
        pivot = pivot.map(matrix.transform(point:))
        folder = folder.map { LayerFolder(middle: $0.middle.map(matrix.transform(point:))) }
        if shape?.transform(by: matrix, scaling) == true { mesh = shape!.mesh(on: nil) } else { mesh.transform(by: matrix) }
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

/// Layers from anywhere in the scene. What follows them always comes along.
nonisolated extension Project {
    /// The objects that some layers belong to.
    func owners(of ids: Set<UUID>) -> [SceneObject] { ids.isEmpty ? [] : objects.filter { $0.layers.contains { ids.contains($0.id) } } }

    /// Changes every object that some layers belong to, as if it was the active one.
    mutating func withinOwners(of ids: Set<UUID>, _ change: (inout Project) -> Void) { for owner in owners(of: ids) { within(owner.id, change) } }

    /// Layers together with everything that follows them.
    func family(of ids: Set<UUID>) -> Set<UUID> {
        owners(of: ids).reduce(into: ids) { family, object in
            let view = alone(object)
            for layer in object.layers where ids.contains(layer.id) { family.formUnion(view.followers(ofLayer: layer.id)) }
        }
    }

    /// The same, but hidden and locked ones stay where they are.
    func movable(_ ids: Set<UUID>) -> Set<UUID> {
        let all = owners(of: ids).flatMap(\.layers).filter(\.isMovable), family = family(of: Set(all.map(\.id).filter(ids.contains)))
        return Set(all.map(\.id).filter(family.contains))
    }

    /// Moves, turns or scales layers with everything that follows them, and turns their motion along with them.
    mutating func transformLayers(_ ids: Set<UUID>, by matrix: simd_float4x4) {
        let moving = movable(ids)
        withinOwners(of: moving) { $0.transform(moving, chosen: ids, by: matrix) }
    }

    private mutating func transform(_ moving: Set<UUID>, chosen ids: Set<UUID>, by matrix: simd_float4x4) {
        let animated = Set(clips.flatMap(\.tracks).map(\.target))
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

    /// Copies a layer of the active object with everything that follows it. When asked to, the copy goes on the way this one was moved since it
    /// was made.
    mutating func copyLayer(_ id: UUID, repeatsMovement: Bool) -> UUID? {
        guard let old = layerIndex(id).map({ layers[$0] }), let copy = duplicateLayer(id, name: freeLayerName) else { return nil }
        layers[layerIndex(copy)!].sinceCopy = SceneObject.Movement(.identity)
        if repeatsMovement, let movement = old.sinceCopy?.matrix, movement != .identity { transformLayers([copy], by: movement) }
        return copy
    }

    /// Removes layers with everything that follows them, apart from locked ones. An object without any goes as well, but a scene always keeps one
    /// layer.
    mutating func removeLayers(_ ids: Set<UUID>, evenHidden: Bool = false) {
        let locked = Set(allLayers.filter(\.isLocked).map(\.id)), going = evenHidden ? family(of: ids).subtracting(locked) : movable(ids), owners = owners(of: going).map(\.id)
        withinOwners(of: going) { project in for id in going where project.layerIndex(id) != nil { project.removeLayer(id) } }
        let empty = objects.filter { owners.contains($0.id) && $0.layers.isEmpty }.map(\.id)
        guard !empty.isEmpty else { return }
        if empty.count == objects.count { updateObject(empty[0]) { $0 = SceneObject.empty(named: String(localized: "Layer 1")) } }
        removeObjects(Set(empty))
    }

    /// Lets a layer stand on its own, with everything that follows it, right above what it was in. Its bones stay behind, because they belong to
    /// the others. Returns the id of its object.
    @discardableResult
    mutating func liftLayer(_ id: UUID) -> UUID? {
        guard let source = object(ofLayer: id), let layer = source.layers.first(where: { $0.id == id }) else { return nil }
        if source.onlyLayer?.id == id { return source.id }
        // The last one in a folder takes the place of it, and keeps its bones, which nobody else needs.
        if layer.parent == nil, source.layers.allSatisfy({ $0.id == id || $0.parent != nil || $0.isCollision }) { return takeApart(source.id).first }
        let inside = alone(source).family(of: [id]), boxes = source.layers.filter { inside.contains($0.id) }.compactMap(\.mesh.bounds)
        let box = boxes.first.map { first in boxes.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) } }
        var object = SceneObject(name: freeObjectName(like: layer.name), layers: [])
        object.origin = layer.isFolder ? box.map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) } ?? source.origin : layer.foot ?? source.origin
        (object.stance, object.folder, object.isVisible) = (layer.stance, source.folder, source.isVisible)
        let active = activeObjectID
        add(object, after: source.id)
        moveLayer(id, toObject: object.id, under: nil, above: nil)
        updateObject(object.id) { $0.rename(object.name) }
        activeObjectID = objectIndex(active) == nil ? object.id : active
        return object.id
    }

    /// Takes a folder apart whose layers belonged together. Each of them stands on its own from then on, right where it was in the list, and
    /// collisions stay with the first one. Returns their objects.
    @discardableResult
    mutating func takeApart(_ id: UUID) -> [UUID] {
        guard let object = objects.first(where: { $0.id == id }), object.onlyLayer == nil else { return [id] }
        updateObject(id) { $0.unlink() }
        let roots = alone(object).layerTree.filter { $0.depth == 0 && !$0.layer.isCollision }.map(\.layer)
        guard let first = roots.first else { return [id] }
        let others = roots.dropFirst().reversed().compactMap { liftLayer($0.id) }
        // The last one stays where it is, and takes over.
        let name = freeObjectName(like: first.name)
        updateObject(id) { object in
            (object.origin, object.stance, object.isFolder) = (first.foot ?? object.origin, first.stance, nil)
            object.rename(name)
        }
        return [id] + others.reversed()
    }

    /// Those layers that do not hang on another one of them, so that nothing is moved twice.
    func topmost(of ids: Set<UUID>) -> [UUID] {
        owners(of: ids).flatMap { object in
            let view = alone(object)
            return view.layerTree.map(\.id).filter { ids.contains($0) && ids.isDisjoint(with: view.ancestors(ofLayer: $0)) }
        }
    }

    /// A name that no layer of the active object has yet.
    func freeLayerName(like name: String) -> String {
        let names = Set(layers.map(\.name))
        guard names.contains(name) else { return name }
        let stem = name.replacing(/\s\d+$/, with: "")
        var number = 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    /// A project with nothing but some layers of the active object in it, for the clipboard.
    func extracting(layers ids: Set<UUID>) -> Project {
        let family = movable(ids)
        var result = self, object = activeObject
        object.layers = object.layers.filter { family.contains($0.id) }
        for index in object.layers.indices {
            object.layers[index].sinceCopy = nil
            if let parent = object.layers[index].parent, !family.contains(parent) { object.layers[index].parent = nil }
        }
        // They leave their folder behind, and a single one is what it is called.
        object.isFolder = nil
        if let only = object.onlyLayer { object.name = only.name }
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
