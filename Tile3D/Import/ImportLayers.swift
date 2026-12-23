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
        /// What a part belongs to at some depth. Copies beside each other, such as "Plank 1" to "Plank 12", are one thing.
        func place(_ part: Int, _ depth: Int) -> (key: String, name: String) {
            let path = paths[part], step = min(depth, path.count), stem = Self.stem(of: path[step - 1].name)
            guard step == path.count, !stem.isEmpty else { return ("\(path[step - 1].id)", path[step - 1].name) }
            return ("\(step > 1 ? path[step - 2].id : -1) \(stem.lowercased())", stem)
        }
        for depth in (1..<max(deepest, 2)).reversed() {
            let found = groups { place($0, depth) }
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

    /// Some websites wrap every mesh in nodes of their own and only call it "Object_4". The node around it knows its name then.
    mutating func nameParts() {
        let words: Set = ["", "object", "mesh", "geometry", "geo", "shape", "node", "group", "polygon", "primitive", "model", "cube", "defaultmaterial"]
        func isPlain(_ name: String) -> Bool { words.contains(name.lowercased().filter(\.isLetter)) }
        var children = [Int](repeating: 0, count: scene.nodes.count)
        for node in scene.nodes { if let parent = node.parent { children[parent] += 1 } }
        for index in parts.indices where isPlain(parts[index].name) {
            var next = parts[index].node.flatMap { scene.nodes[$0].parent }
            while let node = next, children[node] == 1, !scene.nodes[node].isObject, isPlain(scene.nodes[node].name) { next = scene.nodes[node].parent }
            if let node = next, children[node] == 1, !scene.nodes[node].isObject { parts[index].name = scene.nodes[node].name }
        }
    }
}
