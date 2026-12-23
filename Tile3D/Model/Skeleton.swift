import Foundation
import simd

/// A joint with a tip. Positions are in model space while the model is at rest.
nonisolated struct Bone: Codable, Identifiable, Sendable, Equatable {
    var id: Int
    var name: String
    var parent: Int?
    var head: SIMD3<Float>
    var tail: SIMD3<Float>
    /// What the bone is for. Ready made motion looks for this. Nil for bones that were placed by hand.
    var role: BoneRole?

    var length: Float { simd_distance(head, tail) }
}

nonisolated enum BoneRole: String, Codable, Sendable {
    /// The body of anything that is not a person, and the lower end of a person's body.
    case hips
    case spine, neck, head
    case upperArm, forearm, thigh, shin, foot
    /// Front legs of an animal. Its back legs are `thigh` and `shin`.
    case frontThigh, frontShin
    case wing, wingTip, tail
    /// Part of a chain.
    case link
}

/// How the model follows its bones.
nonisolated enum WeightStyle: String, Codable, Sendable {
    /// Every tile follows a single bone and keeps its shape.
    case rigid
    /// Points near a joint follow both bones a little.
    case smooth
}

/// Bones ordered so that a parent always comes before its children.
nonisolated struct Skeleton: Sendable, Equatable {
    private(set) var bones: [Bone] = []
    private var nextID = 0
    var facing = Facing.front
    /// How far the plane between left and right is away from the middle of the scene, toward the left side of the model.
    /// Nil when nobody has looked yet.
    var center: Float?
    var weightStyle: WeightStyle?
    /// Weights that were painted by hand stay as they are when bones change.
    var isPainted: Bool?

    var isEmpty: Bool { bones.isEmpty }

    func index(of id: Int?) -> Int? { bones.firstIndex { $0.id == id } }
    func bone(_ id: Int?) -> Bone? { bones.first { $0.id == id } }
    func children(of id: Int?) -> [Bone] { bones.filter { $0.parent == id } }

    func descendants(of id: Int) -> [Int] {
        children(of: id).flatMap { [$0.id] + descendants(of: $0.id) }
    }

    @discardableResult
    mutating func add(name: String? = nil, role: BoneRole? = nil, parent: Int?, head: SIMD3<Float>, tail: SIMD3<Float>) -> Int {
        let id = nextID
        nextID += 1
        bones.append(Bone(id: id, name: name ?? uniqueName(), parent: parent, head: head, tail: tail, role: role))
        return id
    }

    /// Adds bones that only stand for matrices, with ids that are not taken.
    mutating func append(_ ids: [Int]) {
        bones += ids.map { Bone(id: $0, name: "", parent: nil, head: .zero, tail: .zero) }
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

    /// Hangs a bone from another one, above one of its siblings or below all of them. Nothing changes when that would make a loop.
    mutating func hang(_ id: Int, from parent: Int?, above sibling: Int? = nil) {
        guard let index = index(of: id), parent != id, sibling != id else { return }
        if let parent, descendants(of: id).contains(parent) { return }
        var bone = bones.remove(at: index)
        bone.parent = parent
        bones.insert(bone, at: self.index(of: sibling) ?? bones.count)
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

nonisolated extension Skeleton: Codable {
    private enum CodingKeys: String, CodingKey {
        case bones, nextID, direction, middle, weightStyle, isPainted
        /// The middle along an axis of the scene, from when models only had four directions.
        case center
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bones = try container.decode([Bone].self, forKey: .bones)
        nextID = try container.decode(Int.self, forKey: .nextID)
        facing = try container.decodeIfPresent(Facing.self, forKey: .direction) ?? .front
        center = try container.decodeIfPresent(Float.self, forKey: .middle)
        if center == nil, let old = try container.decodeIfPresent(Float.self, forKey: .center) { center = old * facing.side.sum() }
        weightStyle = try container.decodeIfPresent(WeightStyle.self, forKey: .weightStyle)
        isPainted = try container.decodeIfPresent(Bool.self, forKey: .isPainted)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bones, forKey: .bones)
        try container.encode(nextID, forKey: .nextID)
        try container.encode(facing, forKey: .direction)
        try container.encodeIfPresent(center, forKey: .middle)
        try container.encodeIfPresent(weightStyle, forKey: .weightStyle)
        try container.encodeIfPresent(isPainted, forKey: .isPainted)
    }
}
