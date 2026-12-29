import Foundation
import simd

/// Moving things to another place in the list, whatever they are and wherever they come from.
nonisolated extension Project {
    /// What something in the list is in.
    enum Home: Hashable, Sendable {
        /// The scene itself, or a folder that keeps objects together.
        case scene(UUID?)
        /// An object, or something inside of it that others hang on.
        case object(UUID, under: UUID?)
    }

    /// What a row is in.
    func home(of item: OutlineRow.Item) -> Home {
        switch item {
        case .folder(let id), .object(let id): return .scene(home(of: id))
        case .layer(let id), .part(let id, _):
            guard let owner = object(ofLayer: id) else { return .scene(nil) }
            // A collision beside the only layer looks as if it was inside of it.
            return .object(owner.id, under: owner.layers.first { $0.id == id }?.parent ?? owner.onlyLayer?.id)
        }
    }

    /// Whether some things can become a part of an object. Bones and keys belong to a whole object, and there is only room for one of each.
    func canJoin(_ items: [OutlineRow.Item]) -> Bool {
        let ids = Set(items.flatMap { item -> [UUID] in
            switch item {
            case .folder(let id): Array(contents(ofFolder: id))
            case .object(let id): [id]
            case .layer, .part: []
            }
        })
        return ids.isEmpty || objects.allSatisfy { !ids.contains($0.id) || !$0.hasRig && $0.clips.isEmpty && !$0.isLevel }
    }

    /// Whether the list looks the same as in another version of the project.
    func hasSameOrder(as other: Project) -> Bool {
        folders == other.folders && objects.elementsEqual(other.objects) { a, b in
            a.id == b.id && a.folder == b.folder && a.layers.elementsEqual(b.layers) { $0.id == $1.id && $0.parent == $1.parent }
        }
    }

    /// Moves things above a sibling, or below everything else that is there. They keep their order. Returns what they are from then on.
    mutating func move(_ items: [OutlineRow.Item], to home: Home, above sibling: UUID?) -> ModelSelection {
        switch home {
        case .scene(let folder):
            let ids = items.compactMap { item -> UUID? in if case .layer(let id) = item { liftLayer(id) } else { item.id } }
            place(ids, in: folder, above: sibling)
            return ModelSelection(objects: Set(ids.flatMap { self.folder($0) == nil ? [$0] : objects(inFolder: $0) }))
        case .object(let target, let parent):
            guard let goal = objects.first(where: { $0.id == target }) else { return ModelSelection() }
            // When the sibling is one of those that move, they go above the next one that stays.
            let siblings = alone(goal).layerTree.map(\.layer).filter { $0.parent == parent }.map(\.id), moving = Set(items.map(\.id)), start = siblings.firstIndex { $0 == sibling }
            let sibling = start.map { siblings[$0...].first { !moving.contains($0) } } ?? sibling
            var layers: [UUID] = []
            for item in ordered(items) {
                switch item {
                case .layer(let id):
                    let old = object(ofLayer: id)?.layers.first { $0.id == id }?.parent
                    moveLayer(id, toObject: target, under: parent, above: sibling)
                    if parent != old { settlePivot(ofLayer: id, on: parent, in: target) }
                    layers.append(id)
                case .object(let id): if let layer = join(id, into: target, under: parent, above: sibling) { layers.append(layer) }
                case .folder(let id): if let layer = joinFolder(id, into: target, under: parent, above: sibling) { layers.append(layer) }
                case .part: break
                }
            }
            return ModelSelection(layers: Set(layers))
        }
    }

    /// Those that move into an object, the way they are in the list. What goes above a sibling later is closer to it, so the topmost comes last.
    private func ordered(_ items: [OutlineRow.Item]) -> [OutlineRow.Item] {
        var places: [UUID: Int] = [:]
        func visit(_ all: [SceneItem]) {
            for item in all {
                places[item.id] = places.count
                if let children = item.children { visit(children) } else if let object = objects.first(where: { $0.id == item.id }) { for row in alone(object).layerTree { places[row.id] = places.count } }
            }
        }
        visit(sceneTree)
        return items.sorted { (places[$0.id] ?? 0) < (places[$1.id] ?? 0) }
    }

    /// A hand turns where it meets the arm, not in its own middle.
    private mutating func settlePivot(ofLayer id: UUID, on parent: UUID?, in object: UUID) {
        within(object) { project in
            guard let parent, let holder = project.layerIndex(parent), !project.layers[holder].isFolder, let index = project.layerIndex(id), project.layers[index].pivot == nil else { return }
            project.layers[index].pivot = project.naturalPivot(ofLayer: id, on: parent)
        }
    }

    /// Makes something that stood on its own a part of an object. A single layer stays one, and several come in a folder. Its links stay behind.
    /// Returns the layer that it is from then on.
    mutating func join(_ id: UUID, into target: UUID, under parent: UUID?, above sibling: UUID?) -> UUID? {
        guard id != target, var object = objects.first(where: { $0.id == id }), let goal = objects.first(where: { $0.id == target }) else { return nil }
        object.unlink()
        let only = object.onlyLayer
        var head = only ?? ModelLayer(name: object.name)
        if only == nil { (head.folder, head.pivot) = (LayerFolder(), object.origin) }
        (head.name, head.parent) = (alone(goal).freeLayerName(like: object.name), parent)
        var layers = object.layers.filter { $0.id != head.id }
        for index in layers.indices {
            // Whatever hung on nothing else comes along with the rest.
            if layers[index].parent.map({ parent in !object.layers.contains { $0.id == parent } }) ?? true { layers[index].parent = head.id }
        }
        layers.append(head)
        for index in layers.indices {
            layers[index].mesh.removeWeights()
            if !object.isVisible { layers[index].isVisible = false }
        }
        updateObject(target) { goal in goal.layers.insert(contentsOf: layers, at: sibling.flatMap { id in goal.layers.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0) }
        let active = activeObjectID
        removeObjects([id])
        activeObjectID = active == id ? target : active
        settlePivot(ofLayer: head.id, on: parent, in: target)
        return head.id
    }

    /// The same for a folder with everything in it.
    private mutating func joinFolder(_ id: UUID, into target: UUID, under parent: UUID?, above sibling: UUID?) -> UUID? {
        guard let folder = folder(id), let goal = objects.first(where: { $0.id == target }), let first = firstItem(inFolder: id) else { return nil }
        // It stays the same row in the list.
        var head = ModelLayer(id: id, name: alone(goal).freeLayerName(like: folder.name))
        (head.folder, head.parent) = (LayerFolder(), parent)
        updateObject(target) { goal in goal.layers.insert(head, at: sibling.flatMap { id in goal.layers.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0) }
        for item in items(besides: first) {
            if item.isFolder { _ = joinFolder(item.id, into: target, under: head.id, above: nil) } else { _ = join(item.id, into: target, under: head.id, above: nil) }
        }
        dissolveFolder(id)
        return head.id
    }

    /// Makes one object out of a folder with everything in it, so that it can have bones and keys. Nil when something in there has any of its own.
    /// Links stay behind.
    mutating func bindFolder(_ id: UUID) -> UUID? {
        let inside = objects(inFolder: id)
        guard let folder = folder(id), let home = objects.first(where: { $0.id == inside.first }), canJoin([.folder(id)]) else { return nil }
        // To the list, it is still the same thing afterwards.
        defer { if let index = objectIndex(activeObjectID) { (objects[index].id, activeObjectID) = (id, id) } }
        guard inside.count > 1 else {
            updateObject(home.id) { ($0.name, $0.isFolder) = (folder.name, true) }
            dissolveFolder(id)
            activeObjectID = home.id
            return id
        }
        var object = SceneObject(name: folder.name, origin: home.origin, layers: [])
        let boxes = objects.filter { inside.contains($0.id) }.compactMap(\.bounds)
        if let first = boxes.first {
            let box = boxes.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
            object.origin = SIMD3((box.min.x + box.max.x) / 2, box.min.y, (box.min.z + box.max.z) / 2)
        }
        (object.folder, object.isFolder) = (id, true)
        objects.insert(object, at: objectIndex(home.id)!)
        for item in items(besides: home.id) where item.id != object.id {
            if item.isFolder { _ = joinFolder(item.id, into: object.id, under: nil, above: nil) } else { _ = join(item.id, into: object.id, under: nil, above: nil) }
        }
        dissolveFolder(id)
        activeObjectID = object.id
        return id
    }

    /// What `bindFolder` would make out of a folder, while the scene stays the way it is.
    func bound(folder id: UUID) -> SceneObject? {
        let family = family(ofFolder: id)
        var part = self
        (part.objects, part.folders) = (objects.filter { $0.folder.map(family.contains) == true }, folders.filter { family.contains($0.id) })
        guard let first = part.objects.first else { return nil }
        part.activeObjectID = first.id
        return part.bindFolder(id) == nil ? nil : part.activeObject
    }

    /// The scene with every folder as one object. What has bones or keys of its own stays by itself.
    func bindingFolders() -> Project {
        var result = self, places: [SceneObject?] = objects, gone: Set<UUID> = []
        let numbers = Dictionary(objects.enumerated().map { ($1.id, $0) }) { first, _ in first }
        func bind(_ items: [SceneItem]) {
            for item in items {
                guard let children = item.children else { continue }
                guard let object = bound(folder: item.id) else {
                    bind(children)
                    continue
                }
                let inside = item.objects.compactMap { numbers[$0] }
                for number in inside { places[number] = nil }
                places[inside.min()!] = object
                gone.formUnion(family(ofFolder: item.id))
            }
        }
        bind(sceneTree)
        (result.objects, result.folders) = (places.compactMap(\.self), folders.filter { !gone.contains($0.id) })
        if !result.objects.contains(where: { $0.id == activeObjectID }) { result.activeObjectID = result.objects[0].id }
        return result
    }
}
