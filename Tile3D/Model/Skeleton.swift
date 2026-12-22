import Foundation
import simd

/// A joint with a tip. Positions are in model space while the model is at rest.
nonisolated struct Bone: Codable, Identifiable, Sendable, Equatable {
    var id: Int
    var name: String
    var parent: Int?
    var head: SIMD3<Float>
    var tail: SIMD3<Float>

    var length: Float { simd_distance(head, tail) }
}

/// Bones ordered so that a parent always comes before its children.
nonisolated struct Skeleton: Codable, Sendable, Equatable {
    private(set) var bones: [Bone] = []
    private var nextID = 0

    var isEmpty: Bool { bones.isEmpty }

    func index(of id: Int?) -> Int? { bones.firstIndex { $0.id == id } }
    func bone(_ id: Int?) -> Bone? { bones.first { $0.id == id } }
    func children(of id: Int?) -> [Bone] { bones.filter { $0.parent == id } }

    func descendants(of id: Int) -> [Int] {
        children(of: id).flatMap { [$0.id] + descendants(of: $0.id) }
    }

    @discardableResult
    mutating func add(name: String? = nil, parent: Int?, head: SIMD3<Float>, tail: SIMD3<Float>) -> Int {
        let id = nextID
        nextID += 1
        bones.append(Bone(id: id, name: name ?? uniqueName(), parent: parent, head: head, tail: tail))
        return id
    }

    private func uniqueName() -> String {
        var number = bones.count + 1
        let used = Set(bones.map(\.name))
        while used.contains("Bone \(number)") { number += 1 }
        return "Bone \(number)"
    }

    mutating func update(_ id: Int, _ change: (inout Bone) -> Void) {
        guard let index = index(of: id) else { return }
        let before = bones[index]
        change(&bones[index])
        bones[index].id = before.id
        bones[index].parent = before.parent
    }

    /// Changes a bone's parent, unless that would make a loop.
    mutating func setParent(of id: Int, to parent: Int?) {
        guard let index = index(of: id), parent != id else { return }
        if let parent, descendants(of: id).contains(parent) { return }
        bones[index].parent = parent
        sort()
    }

    /// Removes a bone. Its children move up to its parent.
    mutating func remove(_ id: Int) {
        guard let bone = bone(id) else { return }
        for index in bones.indices where bones[index].parent == id { bones[index].parent = bone.parent }
        bones.removeAll { $0.id == id }
    }

    private mutating func sort() {
        var sorted: [Bone] = []
        func visit(_ parent: Int?) {
            for bone in bones where bone.parent == parent {
                sorted.append(bone)
                visit(bone.id)
            }
        }
        visit(nil)
        bones = sorted
    }
}
