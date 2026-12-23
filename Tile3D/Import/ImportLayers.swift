import Foundation
import simd

/// Which parts of a file become a layer together, and how layers belong to each other.
nonisolated extension ImportBuilder {
    struct Group {
        var name: String
        var parts: [Int]
        /// What all of its parts follow, as a position in the movers of the rig.
        var mover: Int?
        /// Set for what nobody sees. Its parts are positions in `colliders` then.
        var collision: Collision?
    }

    /// Nobody can work with more layers than this.
    private static let mostLayers = 24

    func groups(_ rig: ImportRig) -> [Group] {
        let all = parts.indices.map { Group(name: parts[$0].name, parts: [$0], mover: rig.layerMovers[$0]) }
        guard all.count > Self.mostLayers else { return named(all) }
        // Whatever moves together is one thing.
        let moving = Dictionary(grouping: all.filter { $0.mover != nil }, by: { $0.mover! }).sorted { $0.key < $1.key }.map { mover, groups in
            Group(name: groups.count == 1 ? groups[0].name : scene.nodes[rig.movers[mover].node].name, parts: groups.flatMap(\.parts), mover: mover)
        }
        let still = parts.indices.filter { rig.layerMovers[$0] == nil }, most = max(Self.mostLayers - moving.count, 6)
        return named((still.count <= most ? all.filter { $0.mover == nil } : joined(still, most: most)) + moving)
    }

    /// Joins small parts: whatever hangs from the same place, or has the same name apart from its number.
    private func joined(_ list: [Int], most: Int) -> [Group] {
        // The nodes that every part hangs from, outermost first, and the part itself.
        let paths = parts.map { part in
            var path: [(id: Int, name: String)] = [], node = part.node
            while let index = node {
                path.append((index, scene.nodes[index].name))
                node = scene.nodes[index].parent
            }
            path.reverse()
            if path.isEmpty { path = [(-1, "")] }
            path[path.count - 1].name = part.name
            return path
        }
        func groups(_ key: (Int) -> (key: String, name: String)) -> [Group] {
            var places: [String: Int] = [:], result: [Group] = []
            for part in list {
                let (key, name) = key(part)
                if let known = places[key] {
                    result[known].parts.append(part)
                } else {
                    places[key] = result.count
                    result.append(Group(name: name, parts: [part]))
                }
            }
            for index in result.indices where result[index].parts.count == 1 { result[index].name = parts[result[index].parts[0]].name }
            return result
        }
        let deepest = paths.map(\.count).max() ?? 1
        for depth in (1..<max(deepest, 2)).reversed() {
            let found = groups { part in
                let step = min(depth, paths[part].count)
                return ("\(step) \(paths[part][step - 1].id)", paths[part][step - 1].name)
            }
            if found.count > 1, found.count <= most { return found }
        }
        for depth in (1...deepest).reversed() {
            let found = groups { part in
                let name = Self.stem(of: paths[part][min(depth, paths[part].count) - 1].name)
                return (name.lowercased(), name)
            }
            if found.count > 1, found.count <= most { return found }
        }
        // The largest keep a layer of their own, and the rest stays together.
        let found = groups { (Self.stem(of: parts[$0].name).lowercased(), Self.stem(of: parts[$0].name)) }
        let sizes = found.map { group in group.parts.reduce(0) { $0 + parts[$1].polygons.count } }
        let large = Set(found.indices.sorted { (sizes[$1], $0) < (sizes[$0], $1) }.prefix(most - 1)), rest = found.indices.filter { !large.contains($0) }.flatMap { found[$0].parts }
        return large.sorted().map { found[$0] } + (rest.isEmpty ? [] : [Group(name: String(localized: "Details"), parts: rest)])
    }

    /// A name without the number that apps add to copies, such as "Window.012".
    static func stem(of name: String) -> String {
        guard name.last?.isNumber == true else { return name }
        let tail = name.reversed().prefix { $0.isNumber || $0.isWhitespace || "._-".contains($0) }.count
        return tail == name.count ? name : String(name.dropLast(tail))
    }

    /// Every layer needs a name, and no two should have the same.
    private func named(_ groups: [Group]) -> [Group] {
        var names = UniqueNames(), result = groups
        for index in result.indices {
            let name = result[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
            result[index].name = names.next(name.isEmpty && groups.count == 1 ? self.name : name, fallback: String(localized: "Layer"))
        }
        return result
    }

    // MARK: Belonging together

    /// Lets layers follow each other the way the nodes of the file do, and gives each the point that it turns around.
    func connect(_ layers: inout [ModelLayer], of groups: [Group], _ rig: inout ImportRig) {
        let ids = layers.map(\.id)
        // The layer that stands for a node. Parts that bones hold need none, and joined ones have no place of their own.
        var owners: [Int: UUID] = [:]
        for (index, group) in groups.enumerated() where group.parts.count == 1 && group.collision == nil {
            let part = group.parts[0]
            guard parts[part].skin == nil, rig.holds[part].bone < 0, let node = parts[part].node else { continue }
            owners[node] = layers[index].id
            if simd_distance(places[node].translation, space.translation) > 0.01 { layers[index].pivot = places[node].translation }
        }
        for (number, mover) in rig.movers.enumerated() {
            guard case .layer = mover.target else { continue }
            let own = groups.indices.filter { groups[$0].mover == number && groups[$0].collision == nil }
            if let leader = own.count == 1 ? own[0] : own.first(where: { owners[mover.node] == ids[$0] }), let index = layers.firstIndex(where: { $0.id == ids[leader] }) {
                owners[mover.node] = ids[leader]
                layers[index].pivot = mover.pivot
            } else {
                // Nothing to see, but others follow it.
                var empty = ModelLayer(name: scene.nodes[mover.node].name.isEmpty ? String(localized: "Layer") : scene.nodes[mover.node].name)
                empty.pivot = mover.pivot
                owners[mover.node] = empty.id
                layers.insert(empty, at: 0)
            }
            rig.setLayer(owners[mover.node]!, of: number)
        }
        func owner(above node: Int?) -> UUID? {
            var next = node
            while let index = next, owners[index] == nil { next = scene.nodes[index].parent }
            return next.flatMap { owners[$0] }
        }
        for (node, layer) in owners {
            guard let index = layers.firstIndex(where: { $0.id == layer }) else { continue }
            let parent = owner(above: scene.nodes[node].parent)
            if parent != layer { layers[index].parent = parent }
        }
        for (group, id) in zip(groups, ids) where group.collision != nil {
            let found = Set(group.parts.map { owner(above: colliders[$0].node) })
            if found.count == 1, let parent = found.first, let index = layers.firstIndex(where: { $0.id == id }) { layers[index].parent = parent }
        }
        // Joined parts still follow what moves them.
        for (group, id) in zip(groups, ids) {
            guard let mover = group.mover, case .layer(let leader) = rig.movers[mover].target, leader != id,
                  let index = layers.firstIndex(where: { $0.id == id }), layers[index].parent == nil else { continue }
            layers[index].parent = leader
        }
    }
}
