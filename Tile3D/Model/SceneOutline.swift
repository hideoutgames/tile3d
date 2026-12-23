import Foundation

/// The scene as a list: objects, and below each one its layers.
nonisolated extension Project {
    struct OutlineRow: Hashable, Sendable {
        enum Item: Hashable, Sendable {
            case object(UUID)
            case layer(UUID)

            var id: UUID {
                switch self {
                case .object(let id), .layer(let id): id
                }
            }
        }

        var item: Item
        /// The object that this is, or that it belongs to.
        var object: UUID
        /// 0 for objects.
        var depth: Int
        var hasChildren: Bool
        /// How many linked copies the row stands for. 1 for everything that has none.
        var copies = 1
    }

    /// Every row that is not inside of something folded. Linked copies share one row, which shows the one in hand, until somebody
    /// opens their link. A forest would fill the whole list otherwise.
    func outline(folded: Set<UUID>, openLinks: Set<UUID> = []) -> [OutlineRow] {
        let links = Dictionary(grouping: objects.filter { $0.link != nil }) { $0.link!.group }
        var shown: Set<UUID> = []
        return objects.flatMap { object -> [OutlineRow] in
            var object = object, copies = 1
            if let group = object.link?.group, let all = links[group], all.count > 1 {
                // The number stands on the first one, where everything can be folded again.
                let isFirst = shown.insert(group).inserted
                guard isFirst || openLinks.contains(group) else { return [] }
                if isFirst { copies = all.count }
                if !openLinks.contains(group) { object = all.first { $0.id == activeObjectID } ?? object }
            }
            let head = OutlineRow(item: .object(object.id), object: object.id, depth: 0, hasChildren: !object.layers.isEmpty, copies: copies)
            guard !folded.contains(object.id) else { return [head] }
            let view = focusing(on: object.id)
            return [head] + view.layerTree.compactMap { row in
                guard !view.ancestors(ofLayer: row.id).contains(where: folded.contains) else { return nil }
                return OutlineRow(item: .layer(row.id), object: object.id, depth: row.depth + 1, hasChildren: row.hasChildren)
            }
        }
    }

    /// Only what a row stands for, right where it is: an object, or a layer with everything attached to it.
    /// Nil when there are no tiles. What is hidden counts when nothing else is there.
    func part(_ item: OutlineRow.Item) -> Project? {
        let owner = switch item {
        case .object(let id): objects.first { $0.id == id }
        case .layer(let id): object(ofLayer: id)
        }
        guard let owner else { return nil }
        var result = focusing(on: owner.id).solo
        result.objects[0].isVisible = true
        var family = Set(owner.layers.map(\.id))
        if case .layer(let id) = item { family = result.followers(ofLayer: id).union([id]) }
        let tiles = result.layers.filter { family.contains($0.id) && !$0.mesh.isEmpty }, isHidden = !tiles.contains(where: \.isVisible)
        guard !tiles.isEmpty else { return nil }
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

    /// Puts an object above another one in the list, or below all of them.
    mutating func moveObject(_ id: UUID, above other: UUID?) {
        guard id != other, let index = objectIndex(id) else { return }
        let object = objects.remove(at: index)
        objects.insert(object, at: objectIndex(other) ?? objects.count)
    }
}
