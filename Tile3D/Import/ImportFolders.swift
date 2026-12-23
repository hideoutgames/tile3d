import Foundation
import simd

/// How layers belong together: which of them follow others, and which are in a folder.
nonisolated extension ImportBuilder {
    /// Lets layers follow each other the way the nodes of the file do, and gives each the point that it turns around. Nodes that
    /// only hold others become folders.
    func connect(_ layers: inout [ModelLayer], of groups: [Group], _ rig: inout ImportRig) {
        let ids = layers.map(\.id), shown = groups.indices.filter { groups[$0].collision == nil }
        // The layer that stands for a node. Parts that bones hold need none, and joined ones have no place of their own.
        var owners: [Int: UUID] = [:]
        for index in shown where groups[index].parts.count == 1 {
            let part = groups[index].parts[0]
            guard parts[part].skin == nil, rig.holds[part].bone < 0, let node = parts[part].node else { continue }
            owners[node] = layers[index].id
            let place = places[node].translation
            if simd_distance(place, space.translation) > 0.01, Self.isNear(place) { layers[index].pivot = place }
        }
        var names = UniqueNames(), folders: [(node: Int, layer: ModelLayer)] = []
        for layer in layers { _ = names.next(layer.name, fallback: "") }
        func addFolder(_ node: Int, pivot: SIMD3<Float>?) {
            var folder = ModelLayer(name: names.next(scene.nodes[node].name, fallback: String(localized: "Folder")))
            (folder.folder, folder.pivot) = (LayerFolder(), pivot)
            owners[node] = folder.id
            folders.append((node, folder))
        }
        var moving: Set<Int> = []
        for (number, mover) in rig.movers.enumerated() {
            guard case .layer = mover.target else { continue }
            moving.insert(mover.node)
            // Something alone in a group that moves can just as well move by itself, unless somebody has made a folder for it.
            let own = shown.filter { groups[$0].mover == number }
            if let leader = own.count == 1 && !scene.isFromHere ? own[0] : own.first(where: { owners[mover.node] == ids[$0] }) {
                owners[mover.node] = ids[leader]
                layers[leader].pivot = mover.pivot
            } else {
                addFolder(mover.node, pivot: mover.pivot)
            }
            rig.setLayer(owners[mover.node]!, of: number)
        }
        let carriers = carriers(of: shown.map { groups[$0].parts })
        for node in holders(of: carriers, rig, besides: Set(owners.keys)) {
            let place = places[node].translation
            addFolder(node, pivot: scene.nodes[node].place.translation == .zero || !Self.isNear(place) ? nil : place)
        }

        /// The closest layer above a node.
        func owner(above node: Int?, besides own: UUID, _ fits: (Int) -> Bool = { _ in true }) -> UUID? {
            var next = node
            while let index = next {
                if let owner = owners[index], owner != own, fits(index) { return owner }
                next = scene.nodes[index].parent
            }
            return nil
        }
        // Whatever bones hold moves with them already, so it can only be in a folder that stands still.
        let still = Set(folders.map(\.node)).subtracting(moving)
        for (index, carrier) in zip(shown, carriers) {
            let isHeld = groups[index].parts.contains { parts[$0].skin != nil || rig.holds[$0].bone >= 0 }
            layers[index].parent = owner(above: carrier, besides: ids[index]) { !isHeld || still.contains($0) }
        }
        for index in groups.indices where groups[index].collision != nil {
            let isHeld = layers[index].ignoresBones != true
            let found = Set(groups[index].parts.map { owner(above: colliders[$0].node, besides: ids[index]) { !isHeld || still.contains($0) } })
            // Joined ones only follow what moves all of them.
            layers[index].parent = found.count == 1 ? found.first! : groups[index].mover.flatMap { owners[rig.movers[$0].node] }
        }
        layers += folders.map { node, folder in
            var folder = folder
            folder.parent = owner(above: scene.nodes[node].parent, besides: folder.id)
            return folder
        }
        sortFolders(&layers, moving: Set(moving.compactMap { owners[$0] }))
    }

    /// The node that each group hangs from: the closest one that holds all of its parts and something else as well. In files of
    /// this app, a folder may be there for a single layer.
    private func carriers(of groups: [[Int]]) -> [Int?] {
        func path(_ part: Int) -> [Int] {
            var result: [Int] = [], next = parts[part].node
            while let node = next, node != home {
                result.append(node)
                next = scene.nodes[node].parent
            }
            return result.reversed()
        }
        var counts: [Int: Int] = [:]
        for part in parts.indices { for node in path(part) { counts[node, default: 0] += 1 } }
        return groups.map { group in
            var shared = path(group[0])
            for part in group.dropFirst() where !shared.isEmpty { shared = zip(shared, path(part)).prefix { $0 == $1 }.map(\.0) }
            while let last = shared.last, counts[last] == group.count {
                shared.removeLast()
                if scene.isFromHere { break }
            }
            return shared.last
        }
    }

    /// The nodes that are worth a folder. In files of this app that is every group, because somebody has made it.
    private func holders(of carriers: [Int?], _ rig: ImportRig, besides others: Set<Int>) -> [Int] {
        var counts: [Int: Int] = [:]
        for carrier in carriers {
            var next = carrier
            while let node = next, node != home {
                counts[node, default: 0] += 1
                next = scene.nodes[node].parent
            }
        }
        let used = others.union(parts.compactMap(\.node)).union(parts.flatMap { $0.skin?.joints ?? [] }).union(rig.bones)
        var result: [Int] = []
        for node in counts.keys.sorted() where !used.contains(node) {
            guard !scene.isFromHere else {
                result.append(node)
                continue
            }
            // Something around everything says nothing.
            guard let count = counts[node], count > 1, count < carriers.count else { continue }
            // Of several around the same, one is enough. The outer one has the better name, if it has any.
            var above = scene.nodes[node].parent
            while let next = above, !result.contains(next), counts[next] == count { above = scene.nodes[next].parent }
            if let above, result.contains(above), counts[above] == count {
                if scene.nodes[above].name.isEmpty, !scene.nodes[node].name.isEmpty { result[result.firstIndex(of: above)!] = node }
            } else {
                result.append(node)
            }
        }
        return result
    }

    /// Puts folders right above what is in them, and lets them turn around its middle unless the file has another point for that.
    private func sortFolders(_ layers: inout [ModelLayer], moving: Set<UUID>) {
        guard layers.contains(where: \.isFolder) else { return }
        let numbers = Dictionary(uniqueKeysWithValues: layers.enumerated().map { ($1.id, $0) })
        var last: [Int: Int] = [:], boxes: [Int: (low: SIMD3<Float>, high: SIMD3<Float>)] = [:], depths = [Int](repeating: 0, count: layers.count)
        for (index, layer) in layers.enumerated() {
            let box = layer.mesh.bounds
            var next = layer.parent.flatMap { numbers[$0] }
            while let parent = next, depths[index] < ImportScene.deepestNode {
                depths[index] += 1
                if !layer.isFolder { last[parent] = max(last[parent] ?? -1, index) }
                if let box { boxes[parent] = boxes[parent].map { (simd_min($0.low, box.min), simd_max($0.high, box.max)) } ?? (box.min, box.max) }
                next = layers[parent].parent.flatMap { numbers[$0] }
            }
        }
        for index in layers.indices where layers[index].isFolder && !moving.contains(layers[index].id) {
            if let pivot = layers[index].pivot, let box = boxes[index], simd_distance(pivot, (box.low + box.high) / 2) < 2e-3 { layers[index].pivot = nil }
        }
        layers = layers.indices.sorted { a, b in
            func key(_ index: Int) -> (Int, Int, Int) { layers[index].isFolder ? (last[index] ?? -1, 1, -depths[index]) : (index, 0, 0) }
            return key(a) < key(b)
        }.map { layers[$0] }
    }
}
