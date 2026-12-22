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

/// Where the front of a model is.
nonisolated enum Facing: String, Codable, CaseIterable, Sendable {
    /// Along positive z, which is where models face unless something else is known.
    case front
    /// Along positive x, then negative z, then negative x.
    case right, back, left

    var forward: SIMD3<Float> {
        switch self {
        case .front: .forward
        case .right: .right
        case .back: -.forward
        case .left: -.right
        }
    }

    /// Toward the model's own left side.
    var side: SIMD3<Float> { cross(.up, forward) }

    /// 0 when left and right differ along x, 2 when they differ along z.
    var mirrorAxis: Int { self == .front || self == .back ? 0 : 2 }

    /// Turns something that faces positive z so that it faces this way.
    var turn: simd_quatf {
        let quarters: Float = switch self {
        case .front: 0
        case .right: 1
        case .back: 2
        case .left: 3
        }
        return simd_quatf(angle: quarters * .pi / 2, axis: .up)
    }

    var next: Facing { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % 4] }
}

/// How the model follows its bones.
nonisolated enum WeightStyle: String, Codable, Sendable {
    /// Every tile follows a single bone and keeps its shape.
    case rigid
    /// Points near a joint follow both bones a little.
    case smooth
}

/// Bones ordered so that a parent always comes before its children.
nonisolated struct Skeleton: Codable, Sendable, Equatable {
    private(set) var bones: [Bone] = []
    private var nextID = 0
    /// Nil in files from before this was stored.
    private var direction: Facing?
    /// Where the plane between left and right stands, along the axis across the model. Nil when nobody has looked yet.
    var center: Float?
    var weightStyle: WeightStyle?
    /// Weights that were painted by hand stay as they are when bones change.
    var isPainted: Bool?

    var isEmpty: Bool { bones.isEmpty }

    /// Adds the bones of another object under other ids, only to draw both at once.
    mutating func append(_ other: Skeleton, movingIDsBy offset: Int) {
        bones += other.bones.map { bone in
            var bone = bone
            bone.id += offset
            bone.parent = bone.parent.map { $0 + offset }
            return bone
        }
    }

    var facing: Facing {
        get { direction ?? .front }
        set { direction = newValue }
    }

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
