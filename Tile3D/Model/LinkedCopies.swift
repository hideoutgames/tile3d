import Foundation
import simd

/// Ties an object to its linked copies. All of them share everything except their name, their place and whether they can be seen.
///
/// Every copy still has tiles of its own, right where they are in the scene, like any other object. Whenever one of them changes, the
/// others become the same again. So nothing else in the app has to know about them.
nonisolated struct ObjectLink: Codable, Sendable {
    /// The same for all of them.
    var group: UUID
    /// Leads from where the first one was, when it was copied, to where this one is now.
    var placement = SceneObject.Movement(.identity)
}

nonisolated extension SceneObject {
    /// Whether something has changed that linked copies share. Moving the whole object is not such a change.
    fileprivate func differs(from past: SceneObject) -> Bool {
        guard link?.placement.matrix == past.link?.placement.matrix else { return false }
        return origin != past.origin || layers.count != past.layers.count || skeleton != past.skeleton || clips != past.clips
            || zip(layers, past.layers).contains { !$0.looksLike($1) }
    }

    /// Gives every layer a name that it shares with its twins in the linked copies. The first one keeps it when a layer was copied.
    fileprivate mutating func nameTwins() {
        var known: Set<UUID> = []
        for index in layers.indices {
            if let twin = layers[index].twin, known.insert(twin).inserted { continue }
            layers[index].twin = UUID()
            known.insert(layers[index].twin!)
        }
    }

    /// Becomes the same as one of its linked copies again, at its own place.
    fileprivate mutating func follow(_ other: SceneObject, since past: SceneObject) {
        guard let link, let source = other.link else { return }
        let way = link.placement.matrix * source.placement.matrix.inverse
        let own = Dictionary(layers.compactMap { layer in layer.twin.map { ($0, layer) } }) { first, _ in first }
        let before = Dictionary(past.layers.map { ($0.id, $0) }) { first, _ in first }
        let animated = Set(other.clips.flatMap(\.tracks).map(\.target))
        var next = other, ids: [UUID: UUID] = [:]
        next.origin = way.transform(point: other.origin)
        for index in next.layers.indices {
            let layer = other.layers[index], twin = layer.twin.flatMap { own[$0] }, isAnimated = animated.contains(.layer(layer.id))
            ids[layer.id] = twin?.id ?? UUID()
            // A copy that somebody has made larger still has more tiles than the others.
            let scaling = LayerShape.Scaling(from: before[layer.id]?.shape, to: twin?.shape)
            if let twin, before[layer.id]?.mesh.revision == layer.mesh.revision {
                // Turning thousands of points takes time, and these are where they belong already.
                next.layers[index].mesh = twin.mesh
                next.layers[index].moveLevel(by: way)
                _ = next.layers[index].shape?.transform(by: way, scaling)
                next.layers[index].stance = layer.stance.after(way)
                next.layers[index].pivot = layer.pivot.map(way.transform(point:)) ?? (isAnimated ? twin.pivot : nil)
            } else {
                next.layers[index].transform(by: way, isAnimated: isAnimated, scaling)
            }
            next.layers[index].moveMemory(by: way)
        }
        next.rename(layers: ids)
        if other.skeleton == past.skeleton { next.skeleton = skeleton } else { next.skeleton.transform(by: way) }
        if other.clips == past.clips { next.clips = clips } else { for index in next.clips.indices { next.clips[index].transform(by: way) } }
        (next.id, next.isVisible, next.sinceCopy, next.stance, next.link, next.folder) = (id, isVisible, sinceCopy, stance, link, folder)
        next.rename(name)
        self = next
    }

    /// Gives layers other ids, everywhere in the object.
    mutating func rename(layers ids: [UUID: UUID]) {
        for index in layers.indices {
            layers[index].id = ids[layers[index].id] ?? layers[index].id
            layers[index].parent = layers[index].parent.flatMap { ids[$0] ?? $0 }
        }
        for clip in clips.indices {
            for track in clips[clip].tracks.indices {
                if case .layer(let old) = clips[clip].tracks[track].target, let new = ids[old] { clips[clip].tracks[track].target = .layer(new) }
            }
        }
    }

    /// Lets the object go its own way, alone or with others that get the same new link.
    mutating func unlink(into links: [UUID: UUID] = [:]) {
        if let group = link?.group, let next = links[group] { return link!.group = next }
        link = nil
        for index in layers.indices { layers[index].twin = nil }
    }

    /// Whether two objects have the same tiles, as far as that can be told at a glance.
    fileprivate func resembles(_ other: SceneObject) -> Bool {
        layers.map(\.twin) == other.layers.map(\.twin) && zip(layers, other.layers).allSatisfy {
            $0.mesh.vertices.count == $1.mesh.vertices.count && $0.mesh.faces.count == $1.mesh.faces.count
        }
    }
}

private nonisolated extension ModelLayer {
    func looksLike(_ other: ModelLayer) -> Bool {
        id == other.id && name == other.name && isVisible == other.isVisible && isLocked == other.isLocked && mesh.revision == other.mesh.revision
            && pivot == other.pivot && parent == other.parent && ignoresBones == other.ignoresBones && collision == other.collision && folder == other.folder
            && modifiers == other.modifiers && shape == other.shape
    }
}

/// Linked copies that are in the same folder.
nonisolated struct LinkPlace: Hashable {
    var folder: UUID?
    var group: UUID
}

nonisolated extension Project {
    /// All linked copies of an object, itself included. Only the object itself when there are no others.
    func linkedCopies(of id: UUID) -> [UUID] {
        guard let group = objects.first(where: { $0.id == id })?.link?.group else { return [id] }
        return objects.filter { $0.link?.group == group }.map(\.id)
    }

    /// All linked copies of several objects, these included. Those that have none are left out.
    func linkedCopies(of ids: Set<UUID>) -> Set<UUID> {
        let groups = Set(objects.filter { ids.contains($0.id) }.compactMap(\.link?.group))
        guard !groups.isEmpty else { return [] }
        let families = Dictionary(grouping: objects.filter { $0.link.map { groups.contains($0.group) } ?? false }) { $0.link!.group }
        return Set(families.values.filter { $0.count > 1 }.flatMap { $0.map(\.id) })
    }

    /// Links with so many copies in one folder that a row for each of them would fill the whole list.
    var crowdedLinks: Set<UUID> {
        let places = Dictionary(grouping: objects.filter { $0.link != nil }) { LinkPlace(folder: $0.folder, group: $0.link!.group) }
        return Set(places.filter { $0.value.count > 12 }.map(\.key.group))
    }

    /// New links for copies that have nothing to do with the originals. Those that were linked with each other still are.
    static func newLinks(for objects: [SceneObject]) -> [UUID: UUID] {
        Dictionary(grouping: objects.compactMap(\.link?.group)) { $0 }.filter { $0.value.count > 1 }.mapValues { _ in UUID() }
    }

    /// From now on, every copy of an object always looks the same as the object.
    mutating func prepareLink(of id: UUID) {
        updateObject(id) { object in
            if object.link == nil { object.link = ObjectLink(group: UUID()) }
            object.nameTwins()
        }
    }

    /// Makes a copy that will always look the same. Returns its id.
    mutating func addLinkedCopy(of id: UUID, named name: String) -> UUID? {
        prepareLink(of: id)
        guard let index = objectIndex(id) else { return nil }
        let copy = objects[index].copied(named: name)
        add(copy, after: id)
        return copy.id
    }

    /// Lets linked copies follow whatever has changed in one of them.
    mutating func followLinks(since past: Project) {
        guard objects.contains(where: { $0.link != nil }) else { return }
        let before = Dictionary(past.objects.map { ($0.id, $0) }) { first, _ in first }
        var done: Set<UUID> = []
        for index in objects.indices {
            guard let group = objects[index].link?.group, !done.contains(group), let old = before[objects[index].id], old.link?.group == group,
                  objects[index].differs(from: old) else { continue }
            done.insert(group)
            objects[index].nameTwins()
            let changed = objects[index]
            for other in objects.indices where other != index && objects[other].link?.group == group { objects[other].follow(changed, since: old) }
        }
    }

    /// Objects from elsewhere may name a link that exists here too, because both projects were one once. They only stay together
    /// when they still look the same.
    func separatingLinks(of incoming: [SceneObject]) -> [SceneObject] {
        var groups: [UUID: UUID] = [:]
        return incoming.map { object in
            guard let group = object.link?.group else { return object }
            if groups[group] == nil {
                let known = objects.first { $0.link?.group == group }
                groups[group] = known.map { $0.resembles(object) } ?? true ? group : UUID()
            }
            var object = object
            object.link?.group = groups[group]!
            return object
        }
    }
}
