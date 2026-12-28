import Foundation
import simd

/// Makes a layer a folder. It has no tiles of its own, and what is in it follows it like layers follow others. So everything that works on a
/// layer with others attached to it works on folders as well: moving, hiding, animating and exporting.
nonisolated struct LayerFolder: Codable, Equatable, Sendable {
    /// The middle of everything in it, for as long as that is the point the folder turns around. People can choose another one.
    var middle: SIMD3<Float>?
}

/// Everything here is about layers of the active object.
nonisolated extension Project {
    /// Makes a folder for some layers right where the topmost of them is, or an empty one above another layer. Returns its id.
    mutating func addLayerFolder(with ids: Set<UUID> = [], above other: UUID? = nil) -> UUID {
        // What belongs to a layer comes along with it.
        let chosen = layers.map(\.id).filter { ids.contains($0) && ids.isDisjoint(with: ancestors(ofLayer: $0)) }
        let place = layerIndex(chosen.last ?? other)
        var folder = ModelLayer(name: freeLayerName(like: String(localized: "Folder")))
        (folder.folder, folder.parent) = (LayerFolder(), place.flatMap { layers[$0].parent })
        layers.insert(folder, at: place.map { $0 + 1 } ?? layers.count)
        for id in chosen { setParent(ofLayer: id, to: folder.id) }
        return folder.id
    }

    /// Takes a folder away and leaves what was in it right there.
    mutating func dissolveLayerFolder(_ id: UUID) {
        guard let index = layerIndex(id), layers[index].isFolder else { return }
        let inside = layers.filter { $0.parent == id }.map(\.id), others = layers.filter { $0.parent != id }, moved = layers.filter { $0.parent == id }
        layers = others
        layers.insert(contentsOf: moved, at: layerIndex(id)!)
        let parent = layers[layerIndex(id)!].parent
        removeLayer(id)
        for id in inside { layers[layerIndex(id)!].parent = parent }
    }

    /// Takes a folder away with everything in it, hidden or not. An object always keeps one layer.
    mutating func removeLayerFolder(_ id: UUID) {
        for id in followers(ofLayer: id).union([id]) { removeLayer(id) }
        if !layers.contains(where: { !$0.isFolder && !$0.isCollision }) { layers.append(ModelLayer(name: freeLayerName(like: String(localized: "Layer 1")))) }
    }

    /// Makes one layer out of everything in a folder. Collisions stay beside it, because they are no part of the picture. Returns its id.
    mutating func mergeLayerFolder(_ id: UUID) -> UUID? {
        guard let index = layerIndex(id), layers[index].isFolder else { return nil }
        let inside = followers(ofLayer: id), merged = layers.filter { inside.contains($0.id) && !$0.isFolder && !$0.isCollision }
        guard !merged.isEmpty else { return nil }
        var result = ModelLayer(name: layers[index].name)
        (result.parent, result.ignoresBones) = (layers[index].parent, merged.allSatisfy { $0.ignoresBones == true } ? true : nil)
        let parts = merging(merged)
        for mesh in parts.meshes { result.mesh.append(mesh) }
        result.modifiers = parts.modifiers
        result.mesh.weld()
        layers.insert(result, at: index + 1)
        for other in layers.indices where inside.contains(layers[other].id) && layers[other].isCollision { layers[other].parent = result.parent }
        for old in merged.map(\.id) + inside.filter({ layerIndex($0).map { layers[$0].isFolder } ?? false }) + [id] { removeLayer(old) }
        return result.id
    }

    /// Lets folders turn around the middle of what is in them, unless somebody has chosen another point or they are animated.
    mutating func settleFolders() {
        for index in objects.indices where objects[index].layers.contains(where: \.isFolder) { objects[index].settleFolders() }
    }

    var hasLayerFolders: Bool { objects.contains { $0.layers.contains(where: \.isFolder) } }
}

private nonisolated extension SceneObject {
    mutating func settleFolders() {
        var children: [UUID: [Int]] = [:]
        for (index, layer) in layers.enumerated() { if let parent = layer.parent { children[parent, default: []].append(index) } }
        func bounds(_ id: UUID, _ depth: Int) -> [BoundingBox] {
            guard depth < 32 else { return [] }
            return (children[id] ?? []).flatMap { [layers[$0].mesh.bounds].compactMap(\.self) + bounds(layers[$0].id, depth + 1) }
        }
        let animated = Set(clips.flatMap(\.tracks).map(\.target))
        for index in layers.indices {
            guard let folder = layers[index].folder, layers[index].pivot == folder.middle, !animated.contains(.layer(layers[index].id)) else { continue }
            let all = bounds(layers[index].id, 0)
            let middle = all.first.map { first in
                let box = all.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
                return (box.min + box.max) / 2
            }
            guard middle != folder.middle else { continue }
            (layers[index].pivot, layers[index].folder) = (middle, LayerFolder(middle: middle))
        }
    }
}
