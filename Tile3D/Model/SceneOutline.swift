import Foundation

/// People only know layers and folders. Whatever stands on its own in the scene is an object in here: a layer with everything that hangs on it,
/// or a folder with layers that belong together, such as a body with bones.
nonisolated extension SceneObject {
    /// The layer that everything else in the object hangs on, so that people see both as one. Nil for a folder. Collisions do not count, because
    /// they only come along.
    var onlyLayer: ModelLayer? {
        if isFolder == true { return nil }
        if layers.count == 1 { return layers[0] }
        let known = Set(layers.map(\.id)), free = layers.filter { layer in layer.parent.map { !known.contains($0) } ?? true }
        let pictures = free.filter { !$0.isCollision }, all = pictures.isEmpty ? free : pictures
        return all.count == 1 ? all[0] : nil
    }

    /// What people see as one thing has a single name, inside and outside.
    mutating func rename(_ name: String) {
        self.name = name
        if let only = onlyLayer, let index = layers.firstIndex(where: { $0.id == only.id }) { layers[index].name = name }
    }

    /// Whether the list shows it as something that can be seen.
    var isShown: Bool { isVisible && onlyLayer?.isVisible != false }
    /// Whether nothing in it can be changed.
    var isLocked: Bool { layers.allSatisfy { $0.isLocked || $0.isFolder } && layers.contains(where: \.isLocked) }
}

/// The scene as a list: layers and folders, below each of them what is inside, and below a layer the parts that stand on their own.
nonisolated extension Project {
    struct OutlineRow: Hashable, Sendable {
        enum Item: Hashable, Sendable {
            /// Keeps objects together. Folders inside of an object are layers themselves.
            case folder(UUID)
            /// A layer that stands on its own, or a folder with layers that belong together.
            case object(UUID)
            /// A layer inside of an object that has several.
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
        /// The layer that an object shows as, see `SceneObject.onlyLayer`. It has no row of its own.
        var layer: UUID?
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
            let only = object.onlyLayer
            var head = OutlineRow(item: .object(object.id), object: object.id, layer: only?.id, depth: depth, hasChildren: only == nil || object.layers.count > 1, copies: copies, together: together)
            guard !folded.contains(object.id) else { return [head] }
            func partRows(_ id: UUID, _ count: Int, _ depth: Int) -> [OutlineRow] {
                guard count > 1, openParts.contains(id), !folded.contains(id) else { return [] }
                return (0..<count).map { OutlineRow(item: .part(id, $0), object: object.id, depth: depth, hasChildren: false) }
            }
            // Counting parts takes a while, so only those count that somebody can get to see.
            if let only, !only.isFolder { head.parts = parts(only) }
            let view = alone(object)
            return [head] + partRows(only?.id ?? object.id, head.parts, depth + 1) + view.layerTree.flatMap { row -> [OutlineRow] in
                guard row.id != only?.id, !view.ancestors(ofLayer: row.id).contains(where: folded.contains) else { return [] }
                // Collisions beside the only layer are inside of it as well.
                let count = row.layer.isFolder ? 1 : parts(row.layer), inside = depth + (only == nil ? row.depth + 1 : max(row.depth, 1))
                return [OutlineRow(item: .layer(row.id), object: object.id, depth: inside, hasChildren: row.hasChildren, parts: count)] + partRows(row.id, count, inside + 1)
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

    /// Remembers what is a folder right now. Only people take one apart, so it has to stay one with whatever they leave in it.
    mutating func markFolders() {
        for index in objects.indices where objects[index].layers.count > 1 && objects[index].isFolder == nil && objects[index].onlyLayer == nil { objects[index].isFolder = true }
    }

    /// Whole objects and layers the way people see them: a layer that stands on its own is its object, and what is inside of a chosen object does
    /// not count once more.
    func settled(objects: Set<UUID>, layers: Set<UUID>) -> (objects: Set<UUID>, layers: Set<UUID>) {
        var result = (objects: objects, layers: Set<UUID>())
        for owner in owners(of: layers) where !objects.contains(owner.id) {
            if let only = owner.onlyLayer, layers.contains(only.id) { result.objects.insert(owner.id) } else { result.layers.formUnion(owner.layers.map(\.id).filter(layers.contains)) }
        }
        return result
    }

    /// Every layer that belongs to some whole things, with everything that follows it.
    func layers(of things: ModelSelection) -> Set<UUID> { layerIDs(ofObjects: things.objects).union(family(of: things.layers)) }

    /// What the list calls a layer.
    func title(ofLayer id: UUID) -> String {
        guard let object = object(ofLayer: id) else { return "" }
        return object.onlyLayer?.id == id ? object.name : object.layers.first { $0.id == id }?.name ?? ""
    }

    /// The row that a layer has in the list.
    func row(ofLayer id: UUID) -> OutlineRow.Item {
        guard let object = object(ofLayer: id), object.onlyLayer?.id == id else { return .layer(id) }
        return .object(object.id)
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
