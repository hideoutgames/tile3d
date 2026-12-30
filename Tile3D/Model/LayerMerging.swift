import Foundation
import simd

/// Several layers that become one, wherever they are in the scene.
nonisolated extension Project {
    /// The layers that would become one, the lowest first. A folder stands for everything in it. Locked ones stay the way they are, and hidden
    /// ones do as long as there is something to see. A collision is no part of the picture, so it only goes together with others.
    func mergeable(_ ids: Set<UUID>) -> [UUID] {
        var all: [(layer: ModelLayer, isShown: Bool)] = []
        for object in objects where object.layers.contains(where: { ids.contains($0.id) }) {
            let chosen = ids.union(alone(object).insides(ofFolders: ids))
            all += object.layers.filter { chosen.contains($0.id) && !$0.isFolder && !$0.isLocked }.map { ($0, object.isVisible && $0.isVisible) }
        }
        if all.contains(where: { !$0.layer.isCollision }) { all.removeAll(where: \.layer.isCollision) }
        if all.contains(where: \.isShown) { all.removeAll { !$0.isShown } }
        return all.map(\.layer.id)
    }

    /// Everything in the folders among some layers of the active object.
    private func insides(ofFolders ids: Set<UUID>) -> Set<UUID> {
        layers.filter { $0.isFolder && ids.contains($0.id) }.reduce(into: []) { $0.formUnion(followers(ofLayer: $1.id)) }
    }

    /// Makes one layer out of all that can become one, and returns its id. The one in hand stays what it is and takes in the others. When that is
    /// a folder, the result has its name. Folders that are empty afterwards are gone.
    @discardableResult
    mutating func mergeLayers(_ ids: Set<UUID>, into hand: UUID? = nil) -> UUID? {
        let merged = mergeable(ids)
        guard merged.count > 1, let top = merged.last else { return nil }
        let owner = hand.flatMap(object(ofLayer:)), folder = owner?.layers.first { $0.id == hand && $0.isFolder }
        let inside = folder.map { alone(owner!).followers(ofLayer: $0.id) } ?? Set(owner?.layers.map(\.id) ?? [])
        let target = merged.first { $0 == hand } ?? merged.last(where: inside.contains) ?? top
        merge(Set(merged), into: target, foldersIn: ids, named: folder?.name)
        return target
    }

    /// The layer that the list shows right below another one, in the same folder, or else the one that it hangs on. Nil when they cannot become one.
    func mergeTarget(below id: UUID) -> UUID? {
        guard let owner = object(ofLayer: id) else { return nil }
        var target: UUID?
        if owner.onlyLayer?.id == id {
            let siblings = items(besides: owner.id), next = siblings.firstIndex { $0.id == owner.id }.map { $0 + 1 } ?? siblings.count
            if next < siblings.count, let only = objects.first(where: { $0.id == siblings[next].id })?.onlyLayer, !only.isFolder { target = only.id }
        } else {
            target = alone(owner).mergeTarget(ofLayer: id)
        }
        return target.flatMap { mergeable([id, $0]).count == 2 ? $0 : nil }
    }

    /// The layer that takes in the tiles of another one of the same object: the next one below with the same parent, or else the parent.
    func mergeTarget(ofLayer id: UUID) -> UUID? {
        guard let index = layerIndex(id) else { return nil }
        // A collision never becomes a part of the picture, or the other way around. Folders have no tiles to add to.
        let layer = layers[index], siblings = layerTree.map(\.layer).filter { $0.parent == layer.parent && $0.isCollision == layer.isCollision && !$0.isFolder }
        guard let place = siblings.firstIndex(where: { $0.id == id }) else { return nil }
        if place + 1 < siblings.count { return siblings[place + 1].id }
        return layerIndex(layer.parent).flatMap { layers[$0].isCollision == layer.isCollision && !layers[$0].isFolder ? layer.parent : nil }
    }

    private mutating func merge(_ merged: Set<UUID>, into target: UUID, foldersIn ids: Set<UUID> = [], named name: String? = nil) {
        guard let home = object(ofLayer: target) else { return }
        // Tiles that lie in one place show in this order, so nothing looks different afterwards.
        var parts = objects.flatMap { object in object.layers.filter { merged.contains($0.id) }.map { (layer: $0, object: object.id) } }
        let others = objects.filter { object in object.id != home.id && object.layers.contains { merged.contains($0.id) } }
        if !others.isEmpty {
            let leaving = others.filter { $0.layers.allSatisfy { merged.contains($0.id) || $0.isCollision || $0.mesh.isEmpty } }
            // Only the bones of one object can stay, and tiles that followed others are worked out again.
            let rigged = home.hasRig ? home : leaving.first(where: \.hasRig)
            for index in parts.indices where parts[index].object != rigged?.id { parts[index].layer.mesh.removeWeights() }
            for other in others {
                within(other.id) { project in
                    let folders = project.insides(ofFolders: ids).union(ids)
                    for id in merged where project.layerIndex(id) != nil { project.removeLayer(id) }
                    project.removeEmptyFolders(folders)
                }
            }
            // Nobody would find the collision of something that is gone.
            var collisions = objects.filter { object in leaving.contains { $0.id == object.id } }.flatMap(\.layers).filter { $0.isCollision && !$0.mesh.isEmpty }
            for index in collisions.indices {
                collisions[index].parent = nil
                collisions[index].mesh.removeWeights()
            }
            updateObject(home.id) { object in
                object.layers.insert(contentsOf: collisions, at: 0)
                if let rigged, rigged.id != home.id {
                    object.skeleton = rigged.skeleton
                    if object.clips.isEmpty {
                        object.clips = rigged.clips
                        for clip in object.clips.indices { object.clips[clip].tracks.removeAll { if case .layer = $0.target { true } else { false } } }
                    }
                }
                // Its linked copies stay what they were.
                object.unlink()
            }
            removeObjects(Set(leaving.map(\.id)))
        }
        within(home.id) { $0.fuse(parts.map(\.layer), into: target, folders: $0.insides(ofFolders: ids).union(ids), named: name) }
        activeObjectID = home.id
    }

    /// Puts the tiles of some layers into one of the active object, and takes those of them away that are in there as well.
    private mutating func fuse(_ parts: [ModelLayer], into target: UUID, folders ids: Set<UUID>, named name: String?) {
        guard let start = layerIndex(target) else { return }
        let merged = Set(parts.map(\.id)), folders = Set(layers.filter { $0.isFolder && ids.contains($0.id) }.map(\.id))
        var result = layers[start]
        // Its middle is another one now, but it goes on turning around the same point.
        if clips.contains(where: { $0.tracks.contains { $0.target == .layer(target) } }) { result.pivot = result.pivotPoint }
        let all = merging(parts)
        result.mesh = Mesh()
        for (part, mesh) in zip(parts, all.meshes) {
            guard let shape = part.shape, shape.solid.kind != .sprite else { result.mesh.append(mesh); continue }
            // Shapes grow together where they touch, and nothing stays inside.
            var builder = MeshBuilder(result.mesh)
            builder.join(mesh)
            result.mesh = builder.mesh
        }
        result.mesh.weld(keepsPartsApart: result.isCollision)
        result.modifiers = all.modifiers
        // Whatever is put together by hand is no level any more, and no shape.
        (result.level, result.shape) = (nil, nil)
        result.collision?.followsLevel = nil
        result.ignoresBones = parts.allSatisfy { $0.ignoresBones == true } ? true : nil
        if let name { result.name = name }

        // It cannot follow something that has become a part of it, or that follows such a thing. Then it takes the place of the outermost one.
        let above = ancestors(ofLayer: target), last = above.lastIndex { merged.contains($0) || folders.contains($0) }
        result.parent = last.map { $0 + 1 < above.count ? above[$0 + 1] : nil } ?? above.first
        layers.remove(at: start)
        layers.insert(result, at: last.flatMap { layerIndex(above[$0]) }.map { $0 + 1 } ?? start)
        for index in layers.indices where layers[index].id != target {
            guard let parent = layers[index].parent else { continue }
            if merged.contains(parent) { layers[index].parent = target }
            // Collisions stay beside it.
            if folders.contains(parent), layers[index].isCollision { layers[index].parent = result.parent }
        }
        for id in merged where id != target && layerIndex(id) != nil { removeLayer(id) }
        removeEmptyFolders(folders)
    }

    /// Takes those away among some layers of the active object that are folders without anything in them.
    private mutating func removeEmptyFolders(_ ids: Set<UUID>) {
        while let empty = layers.first(where: { layer in layer.isFolder && ids.contains(layer.id) && !layers.contains { $0.parent == layer.id } }) { removeLayer(empty.id) }
    }
}
