import Foundation
import simd

/// Layers that follow other layers, such as a hand that belongs to an arm.
///
/// `Project.layers` stays a plain list with the bottom layer first. A layer names the one it follows.
nonisolated extension Project {
    struct LayerRow: Identifiable, Sendable {
        var layer: ModelLayer
        var depth: Int
        var hasChildren: Bool

        var id: UUID { layer.id }
    }

    /// Every layer once, the topmost first, with the layers that follow it right below.
    var layerTree: [LayerRow] {
        let known = Set(layers.map(\.id))
        var children: [UUID?: [ModelLayer]] = [:]
        for layer in layers.reversed() { children[layer.parent.flatMap { known.contains($0) ? $0 : nil }, default: []].append(layer) }
        var rows: [LayerRow] = [], seen: Set<UUID> = []
        func visit(_ parent: UUID?, _ depth: Int) {
            for layer in children[parent] ?? [] where seen.insert(layer.id).inserted {
                rows.append(LayerRow(layer: layer, depth: depth, hasChildren: children[layer.id] != nil))
                visit(layer.id, depth + 1)
            }
        }
        visit(nil, 0)
        // A damaged file may have layers that only follow each other.
        for layer in layers.reversed() where seen.insert(layer.id).inserted {
            rows.append(LayerRow(layer: layer, depth: 0, hasChildren: false))
        }
        return rows
    }

    /// The layers that this one follows, closest first.
    func ancestors(ofLayer id: UUID) -> [UUID] {
        var result: [UUID] = []
        var next = layerIndex(id).flatMap { layers[$0].parent }
        while let parent = next, parent != id, !result.contains(parent), let index = layerIndex(parent) {
            result.append(parent)
            next = layers[index].parent
        }
        return result
    }

    /// The layers that follow this one, directly or through others.
    func followers(ofLayer id: UUID) -> Set<UUID> {
        guard layers.contains(where: { $0.parent != nil }) else { return [] }
        return Set(layers.map(\.id).filter { ancestors(ofLayer: $0).contains(id) })
    }

    /// Lets a layer follow another one, unless that would make a circle.
    mutating func setParent(ofLayer id: UUID, to parent: UUID?) {
        guard let index = layerIndex(id), parent != id else { return }
        if let parent, layerIndex(parent) == nil || followers(ofLayer: id).contains(parent) { return }
        layers[index].parent = parent
    }

    /// Moves a layer in the list, together with everything that follows it.
    /// It goes right above `sibling`, or below everything else that has the same parent.
    mutating func moveLayer(_ id: UUID, under parent: UUID?, above sibling: UUID?) {
        guard layerIndex(id) != nil, sibling != id else { return }
        setParent(ofLayer: id, to: parent)
        guard layers[layerIndex(id)!].parent == parent else { return }
        let layer = layers.remove(at: layerIndex(id)!)
        layers.insert(layer, at: sibling.flatMap { layerIndex($0) }.map { $0 + 1 } ?? 0)
    }

    /// Removes a layer. What followed it now follows the layer above.
    mutating func removeLayer(_ id: UUID) {
        guard let index = layerIndex(id) else { return }
        let parent = layers[index].parent
        layers.remove(at: index)
        for other in layers.indices where layers[other].parent == id { layers[other].parent = parent }
        for clip in clips.indices { clips[clip].tracks.removeAll { $0.target == .layer(id) } }
    }

    /// Copies a layer with everything that follows it, and lets the copy move the same way. Returns the new layer.
    mutating func duplicateLayer(_ id: UUID, name: (String) -> String) -> UUID? {
        guard let index = layerIndex(id) else { return nil }
        let group = followers(ofLayer: id).union([id])
        let ids = Dictionary(uniqueKeysWithValues: group.map { ($0, UUID()) })
        let copies = layers.filter { group.contains($0.id) }.map { layer in
            var copy = layer
            copy.id = ids[layer.id]!
            copy.parent = layer.parent.map { ids[$0] ?? $0 }
            if layer.id == id { copy.name = name(layer.name) }
            return copy
        }
        layers.insert(contentsOf: copies, at: index + 1)
        for clip in clips.indices {
            clips[clip].tracks += clips[clip].tracks.compactMap { track in
                guard case .layer(let old) = track.target, let new = ids[old] else { return nil }
                return track.following(.layer(new))
            }
        }
        return ids[id]
    }

    /// Where a pose puts each layer that moves. Children move along with their parents.
    func layerMatrices(_ pose: (UUID) -> Pose) -> [UUID: simd_float4x4] {
        var own: [UUID: simd_float4x4] = [:]
        for layer in layers {
            let pose = pose(layer.id)
            if !pose.isRest { own[layer.id] = layer.matrix(for: pose) }
        }
        guard !own.isEmpty, layers.contains(where: { $0.parent != nil }) else { return own }
        var result: [UUID: simd_float4x4] = [:]
        for layer in layers {
            let chain = ([layer.id] + ancestors(ofLayer: layer.id)).compactMap { own[$0] }
            if let first = chain.first { result[layer.id] = chain.dropFirst().reduce(first) { $1 * $0 } }
        }
        return result
    }
}

nonisolated extension Track {
    /// The same keys for another part.
    func following(_ target: TrackTarget) -> Track {
        var result = Track(target: target)
        keys.forEach { result.setKey($0) }
        return result
    }
}
