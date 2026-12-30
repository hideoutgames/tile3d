import Foundation
import simd

/// Keeps objects together in the list of the scene. Each of them still stands on its own.
nonisolated struct SceneFolder: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    /// The folder that this one is in.
    var parent: UUID?
    /// What comes right below it. A folder with something in it is where its objects are, and an empty one keeps its place by this.
    var next: UUID?
    /// The point that everything in it stands on and turns around when it is taken as a whole. Nil until somebody has chosen one.
    var origin: SIMD3<Float>?
    /// How it has been moved as a whole since it was copied from another one. Nil for folders that are no copies.
    var sinceCopy: SceneObject.Movement?
}

/// The scene the way its list shows it.
///
/// Objects are a plain list, and each of them names its folder. So whoever only cares about objects never has to know about folders.
nonisolated extension Project {
    /// An object, or a folder with everything in it.
    struct SceneItem: Sendable {
        var id: UUID
        /// Nil for objects.
        var children: [SceneItem]?

        var isFolder: Bool { children != nil }
        /// All objects in here.
        var objects: [UUID] { children?.flatMap(\.objects) ?? [id] }

        fileprivate func contains(_ other: UUID) -> Bool { id == other || children?.contains { $0.contains(other) } == true }
    }

    var sceneTree: [SceneItem] {
        guard !folders.isEmpty else { return objects.map { SceneItem(id: $0.id) } }
        let known = Set(folders.map(\.id))
        var inside: [UUID?: [(item: SceneItem, place: Int)]] = [:], subfolders: [UUID?: [SceneFolder]] = [:]
        for (place, object) in objects.enumerated() { inside[object.folder.flatMap { known.contains($0) ? $0 : nil }, default: []].append((SceneItem(id: object.id), place)) }
        for folder in folders { subfolders[hasCircle(above: folder.id) ? nil : folder.parent.flatMap { known.contains($0) ? $0 : nil }, default: []].append(folder) }
        func items(in folder: UUID?) -> [(item: SceneItem, place: Int)] {
            var result = inside[folder] ?? [], empty: [SceneFolder] = []
            for sub in subfolders[folder] ?? [] {
                let children = items(in: sub.id)
                if let first = children.lazy.filter({ !$0.item.objects.isEmpty }).map(\.place).min() {
                    result.append((SceneItem(id: sub.id, children: children.map(\.item)), first))
                } else {
                    empty.append(sub)
                }
            }
            result.sort { $0.place < $1.place }
            // Empty folders may stand next to each other, so each waits until the one below it is there.
            while !empty.isEmpty {
                let index = empty.firstIndex { folder in folder.next == nil || result.contains { $0.item.id == folder.next } } ?? empty.count - 1
                let next = empty.remove(at: index), place = result.firstIndex { $0.item.id == next.next } ?? result.count
                result.insert((SceneItem(id: next.id, children: items(in: next.id).map(\.item)), result.last?.place ?? 0), at: place)
            }
            return result
        }
        return items(in: nil).map(\.item)
    }

    private func hasCircle(above id: UUID) -> Bool {
        var seen: Set<UUID> = [id], next = folder(id)?.parent
        while let parent = next {
            guard seen.insert(parent).inserted else { return true }
            next = folder(parent)?.parent
        }
        return false
    }

    /// Puts everything in the order and into the folders of a changed tree. Folders that are missing there are gone.
    private mutating func arrange(_ tree: [SceneItem]) {
        var order: [UUID: Int] = [:], homes: [UUID: UUID] = [:], kept: [SceneFolder] = []
        func visit(_ items: [SceneItem], in folder: UUID?) {
            for (index, item) in items.enumerated() {
                if let children = item.children, var next = self.folder(item.id) {
                    (next.parent, next.next) = (folder, index + 1 < items.count ? items[index + 1].id : nil)
                    kept.append(next)
                    visit(children, in: item.id)
                } else {
                    (order[item.id], homes[item.id]) = (order.count, folder)
                }
            }
        }
        visit(tree, in: nil)
        folders = kept
        let last = order.count
        objects = objects.enumerated().sorted { (order[$0.element.id] ?? last, $0.offset) < (order[$1.element.id] ?? last, $1.offset) }.map(\.element)
        for index in objects.indices { objects[index].folder = homes[objects[index].id] }
    }

    // MARK: Folders

    func folder(_ id: UUID?) -> SceneFolder? { folders.first { $0.id == id } }

    private func item(_ id: UUID, in items: [SceneItem]) -> SceneItem? {
        for item in items {
            if item.id == id { return item }
            if let children = item.children, let found = self.item(id, in: children) { return found }
        }
        return nil
    }

    /// Everything in the same folder as something else, that included, from top to bottom.
    func items(besides id: UUID) -> [SceneItem] {
        let tree = sceneTree
        return home(of: id).map { item($0, in: tree)?.children ?? [] } ?? tree
    }

    /// Some objects as the list would move them: a folder when everything in it is among them, and otherwise the objects themselves.
    func wholeItems(_ objects: Set<UUID>) -> Set<UUID> {
        func visit(_ items: [SceneItem]) -> [UUID] {
            items.flatMap { item -> [UUID] in
                guard let children = item.children else { return objects.contains(item.id) ? [item.id] : [] }
                return !item.objects.isEmpty && objects.isSuperset(of: item.objects) ? [item.id] : visit(children)
            }
        }
        return Set(visit(sceneTree))
    }

    /// Every object in a folder and in the folders inside of it, in the order of the list.
    func objects(inFolder id: UUID) -> [UUID] { item(id, in: sceneTree)?.objects ?? [] }

    /// The same in no order. This is much faster, and the list asks for every row.
    func contents(ofFolder id: UUID) -> Set<UUID> {
        let homes = family(ofFolder: id)
        return Set(objects.lazy.filter { $0.folder.map(homes.contains) == true }.map(\.id))
    }

    /// A folder and all folders inside of it.
    func family(ofFolder id: UUID) -> Set<UUID> {
        var family: Set<UUID> = [id], count = 0
        while count != family.count {
            count = family.count
            for folder in folders where folder.parent.map(family.contains) == true { family.insert(folder.id) }
        }
        return family
    }

    /// The folders that an object is in, the innermost first.
    func folders(around id: UUID) -> [UUID] {
        var result: [UUID] = [], next = objects.first { $0.id == id }?.folder
        while let id = next, !result.contains(id), let folder = folder(id) { (result, next) = (result + [id], folder.parent) }
        return result
    }

    /// The topmost thing in a folder.
    func firstItem(inFolder id: UUID) -> UUID? { item(id, in: sceneTree)?.children?.first?.id }

    /// The folder that an object or a folder is in.
    func home(of id: UUID) -> UUID? { Self.home(of: id, in: sceneTree) ?? nil }

    /// Moves objects and folders above something else, or below everything in the same folder. They keep their order.
    mutating func place(_ ids: [UUID], in folder: UUID?, above sibling: UUID?) {
        let tree = sceneTree, moved = Self.items(Set(ids), in: tree)
        guard !moved.isEmpty, folder.map({ folder in !moved.contains { $0.contains(folder) } }) ?? true else { return }
        // When that is one of those that move, they go above the next one that stays.
        let home = folder.map { item($0, in: tree)?.children ?? [] } ?? tree, start = home.firstIndex { $0.id == sibling }
        let sibling = start.map { home[$0...].first { !ids.contains($0.id) }?.id } ?? sibling
        arrange(Self.inserting(moved, into: Self.removing(Set(ids), from: tree), folder: folder, above: sibling))
    }

    /// Makes a folder for some objects and folders where the first of them is, or an empty one above the object in hand. Returns its id.
    mutating func addFolder(with ids: Set<UUID> = [], named name: String? = nil) -> UUID {
        let tree = sceneTree, folder = SceneFolder(name: name ?? freeFolderName), place = ids.isEmpty ? activeObjectID : Self.first(of: ids, in: tree)
        folders.append(folder)
        let next = Self.inserting([SceneItem(id: folder.id, children: Self.items(ids, in: tree))], into: tree, folder: place.flatMap { Self.home(of: $0, in: tree) } ?? nil, above: place)
        arrange(Self.removing(ids, from: next, except: folder.id))
        return folder.id
    }

    /// Takes a folder away and leaves what was in it right there.
    mutating func dissolveFolder(_ id: UUID) {
        func visit(_ items: [SceneItem]) -> [SceneItem] {
            items.flatMap { item -> [SceneItem] in
                guard let children = item.children else { return [item] }
                return item.id == id ? visit(children) : [SceneItem(id: item.id, children: visit(children))]
            }
        }
        arrange(visit(sceneTree))
    }

    /// Takes a folder away with everything in it. A scene always keeps one object.
    mutating func removeFolder(_ id: UUID) {
        let inside = Set(objects(inFolder: id))
        if inside.count >= objects.count { add(SceneObject.empty(named: String(localized: "Layer 1"))) }
        arrange(Self.removing([id], from: sceneTree))
        removeObjects(inside)
    }

    /// A copy of a folder with copies of everything in it, right above it. Either all of them are linked, or none is linked with an original.
    /// When asked to, it goes on the way that this one was moved since it was copied itself. Returns its id.
    mutating func duplicateFolder(_ id: UUID, linked: Bool = false, repeatsMovement: Bool = false) -> UUID? {
        let tree = sceneTree
        guard let original = item(id, in: tree) else { return nil }
        let movement = repeatsMovement ? folder(id)?.sinceCopy?.matrix : nil
        var copies: Set<UUID> = []
        if linked { for object in original.objects { prepareLink(of: object) } }
        let inside = Set(original.objects), links = linked ? [:] : Self.newLinks(for: objects.filter { inside.contains($0.id) })
        func copy(_ item: SceneItem) -> SceneItem {
            if let children = item.children, let folder = folder(item.id) {
                let next = SceneFolder(name: item.id == id ? freeFolderName(like: folder.name) : folder.name, origin: folder.origin, sinceCopy: SceneObject.Movement(.identity))
                folders.append(next)
                return SceneItem(id: next.id, children: children.map(copy))
            }
            guard let object = objects.first(where: { $0.id == item.id }) else { return item }
            var next = object.copied(named: freeObjectName(like: object.name))
            next.sinceCopy = SceneObject.Movement(.identity)
            if !linked { next.unlink(into: links) }
            objects.append(next)
            copies.insert(next.id)
            return SceneItem(id: next.id)
        }
        let result = copy(original)
        arrange(Self.inserting([result], into: tree, folder: Self.home(of: id, in: tree) ?? nil, above: id))
        if let movement, movement != .identity { transformObjects(copies, by: movement) }
        return result.id
    }

    /// Removes objects. Folders that lose their last one stay where they are.
    mutating func removeObjects(_ ids: Set<UUID>) {
        let tree = folders.isEmpty ? nil : sceneTree
        for id in ids { removeObject(id) }
        if let tree { arrange(Self.removing(ids.subtracting(objects.map(\.id)), from: tree)) }
    }

    var freeFolderName: String { freeFolderName(like: String(localized: "Folder")) }

    /// A folder may well be called like something inside of it.
    func freeFolderName(like name: String, around inside: Set<UUID> = []) -> String {
        let names = Set(folders.lazy.filter { !inside.contains($0.id) }.map(\.name)).union(objects.lazy.filter { !inside.contains($0.id) }.map(\.name))
        guard names.contains(name) else { return name }
        let stem = name.replacing(/\s\d+$/, with: "")
        var number = 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    // MARK: Origin

    /// The space that everything in a folder takes up.
    func bounds(ofFolder id: UUID) -> BoundingBox? {
        let inside = contents(ofFolder: id), boxes = objects.lazy.filter { inside.contains($0.id) }.compactMap(\.bounds)
        return boxes.first.map { first in boxes.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) } }
    }

    /// Where a folder is held as a whole. As long as nobody has chosen another point, that is the middle of its bottom. The only thing in a folder
    /// has a point of its own already.
    func origin(ofFolder id: UUID) -> SIMD3<Float>? {
        if let chosen = folder(id)?.origin { return chosen }
        let inside = contents(ofFolder: id)
        if inside.count == 1 { return objects.first { inside.contains($0.id) }?.origin }
        return bounds(ofFolder: id).map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) }
    }

    /// Moves, turns or scales objects.
    mutating func transformObjects(_ ids: Set<UUID>, by matrix: simd_float4x4) {
        for index in objects.indices where ids.contains(objects[index].id) { objects[index].transform(by: matrix) }
        moveFolders(with: ids, by: matrix)
    }

    /// Tells folders when everything in them has been moved. Whatever is locked has stayed where it was.
    mutating func moveFolders(with ids: Set<UUID>, by matrix: simd_float4x4) {
        for index in folders.indices where folders[index].origin != nil || folders[index].sinceCopy != nil {
            let inside = contents(ofFolder: folders[index].id), loose = objects.filter { inside.contains($0.id) && !$0.isLocked }
            guard !loose.isEmpty, loose.allSatisfy({ ids.contains($0.id) }) else { continue }
            folders[index].origin = folders[index].origin.map { matrix.transform(point: $0).settled }
            folders[index].sinceCopy = folders[index].sinceCopy.map { SceneObject.Movement(matrix * $0.matrix) }
        }
    }

    // MARK: Trees

    private static func removing(_ ids: Set<UUID>, from items: [SceneItem], except folder: UUID? = nil) -> [SceneItem] {
        items.filter { !ids.contains($0.id) }.map { item in
            guard let children = item.children, item.id != folder else { return item }
            return SceneItem(id: item.id, children: removing(ids, from: children, except: folder))
        }
    }

    private static func inserting(_ new: [SceneItem], into items: [SceneItem], folder: UUID?, above sibling: UUID?, at home: UUID? = nil) -> [SceneItem] {
        var result = items.map { item in
            SceneItem(id: item.id, children: item.children.map { inserting(new, into: $0, folder: folder, above: sibling, at: item.id) })
        }
        if home == folder { result.insert(contentsOf: new, at: result.firstIndex { $0.id == sibling } ?? result.count) }
        return result
    }

    /// The folder that something is in. Nil outside of all folders, and nothing at all when it is not there.
    private static func home(of id: UUID, in items: [SceneItem], folder: UUID? = nil) -> UUID?? {
        for item in items {
            if item.id == id { return .some(folder) }
            if let children = item.children, let found = home(of: id, in: children, folder: item.id) { return found }
        }
        return nil
    }

    private static func first(of ids: Set<UUID>, in items: [SceneItem]) -> UUID? {
        for item in items {
            if ids.contains(item.id) { return item.id }
            if let children = item.children, let found = first(of: ids, in: children) { return found }
        }
        return nil
    }

    /// Some items in the order of the list. What is inside of one of them comes along with it.
    private static func items(_ ids: Set<UUID>, in items: [SceneItem]) -> [SceneItem] {
        items.flatMap { item in ids.contains(item.id) ? [item] : self.items(ids, in: item.children ?? []) }
    }
}
