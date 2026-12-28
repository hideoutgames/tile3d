import Foundation

/// The scene as a list: folders and objects, below each object its layers, and below a layer the parts that stand on their own.
nonisolated extension Project {
    struct OutlineRow: Hashable, Sendable {
        enum Item: Hashable, Sendable {
            /// Keeps objects together. Folders for layers are layers themselves.
            case folder(UUID)
            case object(UUID)
            case layer(UUID)
            /// One of several parts of a layer that share no point with each other, by its number.
            case part(UUID, Int)

            var id: UUID {
                switch self {
                case .folder(let id), .object(let id), .layer(let id), .part(let id, _): id
                }
            }
        }

        var item: Item
        /// The object that this is, or that it belongs to. Nil for folders.
        var object: UUID?
        /// 0 for everything that is not inside of something else.
        var depth: Int
        /// Whether there are more rows inside, apart from parts.
        var hasChildren: Bool
        /// How many linked copies there are in the scene, this one included. 1 for everything that has none.
        var copies = 1
        /// How many parts the layer has.
        var parts = 1
        /// The linked copies that have no row but this one, in their order. The row stands for all of them.
        var together: [UUID] = []

        /// Where the row is in the scene. Several copies are where the first of them is.
        var anchor: UUID { together.first ?? item.id }
        /// Everything that moves along with the row.
        var members: [UUID] { together.isEmpty ? [item.id] : together }
    }

    /// Every row that is not inside of something folded. Linked copies can share one row in each folder, which shows the one in hand, so that
    /// a forest does not fill the whole list. Parts only show when somebody wants to see them.
    func outline(folded: Set<UUID>, sharedLinks: Set<UUID> = [], openParts: Set<UUID> = [], parts: (ModelLayer) -> Int = { $0.mesh.pieces.count }) -> [OutlineRow] {
        let known = Dictionary(objects.map { ($0.id, $0) }) { first, _ in first }
        let places = Dictionary(grouping: objects.filter { $0.link != nil }) { LinkPlace(folder: $0.folder, group: $0.link!.group) }
        let counts = places.reduce(into: [UUID: Int]()) { $0[$1.key.group, default: 0] += $1.value.count }
        var shown: Set<LinkPlace> = []

        func rows(of object: SceneObject, _ depth: Int) -> [OutlineRow] {
            var object = object, copies = 1, together: [UUID] = []
            if let group = object.link?.group {
                copies = counts[group] ?? 1
                let place = LinkPlace(folder: object.folder, group: group)
                if sharedLinks.contains(group), let all = places[place], all.count > 1 {
                    guard shown.insert(place).inserted else { return [] }
                    (object, together) = (all.first { $0.id == activeObjectID } ?? object, all.map(\.id))
                }
            }
            let head = OutlineRow(item: .object(object.id), object: object.id, depth: depth, hasChildren: !object.layers.isEmpty, copies: copies, together: together)
            guard !folded.contains(object.id) else { return [head] }
            let view = focusing(on: object.id)
            return [head] + view.layerTree.flatMap { row -> [OutlineRow] in
                guard !view.ancestors(ofLayer: row.id).contains(where: folded.contains) else { return [] }
                let count = row.layer.isFolder ? 1 : parts(row.layer)
                let layer = OutlineRow(item: .layer(row.id), object: object.id, depth: depth + row.depth + 1, hasChildren: row.hasChildren, parts: count)
                guard count > 1, openParts.contains(row.id), !folded.contains(row.id) else { return [layer] }
                return [layer] + (0..<count).map { OutlineRow(item: .part(row.id, $0), object: object.id, depth: layer.depth + 1, hasChildren: false) }
            }
        }
        func rows(of items: [SceneItem], _ depth: Int) -> [OutlineRow] {
            items.flatMap { item -> [OutlineRow] in
                guard let children = item.children else { return known[item.id].map { rows(of: $0, depth) } ?? [] }
                let head = OutlineRow(item: .folder(item.id), object: nil, depth: depth, hasChildren: !children.isEmpty)
                return folded.contains(item.id) ? [head] : [head] + rows(of: children, depth + 1)
            }
        }
        return rows(of: sceneTree, 0)
    }

    /// Only what a row stands for, right where it is: a folder, an object, a layer with everything attached to it, or a part of a layer.
    /// Nil when there are no tiles. What is hidden counts when nothing else is there.
    func part(_ item: OutlineRow.Item) -> Project? {
        if case .folder(let id) = item {
            let inside = Set(objects(inFolder: id)), all = objects.filter { inside.contains($0.id) && !$0.isEmpty }, visible = all.filter(\.isVisible)
            guard let first = visible.first ?? all.first else { return nil }
            var result = focusing(on: first.id)
            result.objects = visible.isEmpty ? all : visible
            for index in result.objects.indices { result.objects[index].isVisible = true }
            return result
        }
        let owner = if case .object(let id) = item { objects.first { $0.id == id } } else { object(ofLayer: item.id) }
        guard let owner else { return nil }
        var result = focusing(on: owner.id).solo
        result.objects[0].isVisible = true
        var family = Set(owner.layers.map(\.id))
        if case .layer(let id) = item { family = result.followers(ofLayer: id).union([id]) }
        if case .part(let id, let number) = item, let index = result.layerIndex(id) {
            let parts = result.layers[index].mesh.pieces
            guard parts.indices.contains(number) else { return nil }
            result.layers[index].mesh = result.layers[index].mesh.extracting(parts[number])
            family = [id]
        }
        let tiles = result.layers.filter { family.contains($0.id) && !$0.mesh.isEmpty }, isHidden = !tiles.contains(where: \.isVisible)
        guard !tiles.isEmpty else { return nil }
        // A collision on its own is something to look at as well.
        if tiles.allSatisfy(\.isCollision) { for index in result.layers.indices { result.layers[index].collision = nil } }
        for index in result.layers.indices {
            result.layers[index].isVisible = family.contains(result.layers[index].id) && (isHidden || result.layers[index].isVisible)
        }
        return result
    }

    /// The same project with another object in hand.
    func focusing(on object: UUID) -> Project {
        var result = self
        result.activeObjectID = object
        return result
    }

    /// Only one object, for whatever works on the active one. Finding it among hundreds of others every time would take too long.
    func alone(_ object: SceneObject) -> Project {
        var result = self
        (result.objects, result.activeObjectID) = ([object], object.id)
        return result
    }

    /// Only the active object, right where it is.
    var solo: Project {
        var result = self
        result.objects.removeAll { $0.id != activeObjectID }
        return result
    }

    /// Changes an object that is not the active one, with everything that works on the active one.
    mutating func within(_ object: UUID, _ change: (inout Project) -> Void) {
        let active = activeObjectID
        activeObjectID = object
        change(&self)
        if objectIndex(active) != nil { activeObjectID = active }
    }

    func object(ofLayer id: UUID) -> SceneObject? { objects.first { $0.layers.contains { $0.id == id } } }

    /// Moves a layer with everything that follows it into another object. Its bones and its motion stay behind, because
    /// the other object has its own. An object that loses its last layer goes away.
    mutating func moveLayer(_ id: UUID, toObject target: UUID, under parent: UUID?, above sibling: UUID?) {
        guard let source = object(ofLayer: id)?.id, objectIndex(target) != nil else { return }
        guard source != target else { return within(source) { $0.moveLayer(id, under: parent, above: sibling) } }
        var group: [ModelLayer] = []
        within(source) { project in
            let family = project.followers(ofLayer: id).union([id])
            group = project.layers.filter { family.contains($0.id) }
            project.layers.removeAll { family.contains($0.id) }
            for index in project.clips.indices {
                project.clips[index].tracks.removeAll { if case .layer(let id) = $0.target { family.contains(id) } else { false } }
            }
        }
        for index in group.indices {
            group[index].mesh.removeWeights()
            if group[index].id == id { group[index].parent = nil }
        }
        within(target) { project in
            project.layers.insert(contentsOf: group, at: sibling.flatMap { project.layerIndex($0) }.map { $0 + 1 } ?? 0)
            project.setParent(ofLayer: id, to: parent)
        }
        guard let index = objectIndex(source), objects[index].layers.isEmpty, objects.count > 1 else { return }
        objects.remove(at: index)
        if activeObjectID == source { activeObjectID = target }
    }
}
