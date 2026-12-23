import simd

/// One end of a bone.
nonisolated struct Joint: Hashable, Sendable {
    enum End: Sendable { case head, tail }

    var bone: Int
    var end: End
}

/// The naming convention for limbs that come in pairs: Arm.L and Arm.R.
nonisolated enum BoneSide: String, Sendable {
    /// The model faces positive z, so its left is at positive x.
    case left = ".L"
    case right = ".R"

    var opposite: BoneSide { self == .left ? .right : .left }

    init?(name: String) {
        if name.hasSuffix(Self.left.rawValue) { self = .left } else if name.hasSuffix(Self.right.rawValue) { self = .right } else { return nil }
    }

    /// The same name for the other side, or nil when the name has no side.
    ///
    /// Also knows other common ways to write a side, such as `_l`, `LeftArm` or `Bip L Arm`.
    static func swapped(_ name: String) -> String? {
        let pairs = [(".L", ".R"), ("_L", "_R"), (".l", ".r"), ("_l", "_r")]
        for (left, right) in pairs {
            if name.hasSuffix(left) { return name.dropLast(2) + right }
            if name.hasSuffix(right) { return name.dropLast(2) + left }
        }
        for (left, right) in [("Left", "Right"), ("left", "right"), ("_L_", "_R_"), ("_l_", "_r_"), (" L ", " R ")] {
            if name.contains(left) { return name.replacing(left, with: right, maxReplacements: 1) }
            if name.contains(right) { return name.replacing(right, with: left, maxReplacements: 1) }
        }
        return nil
    }
}

nonisolated extension Bone {
    func position(_ end: Joint.End) -> SIMD3<Float> { end == .head ? head : tail }

    /// The place on the bone that is closest to a point.
    func closestPoint(to point: SIMD3<Float>) -> SIMD3<Float> {
        let along = tail - head
        let length = max(length_squared(along), 1e-10)
        return head + along * min(max(dot(point - head, along) / length, 0), 1)
    }

    func distance(to point: SIMD3<Float>) -> Float { simd_distance(closestPoint(to: point), point) }
}

nonisolated extension Skeleton {
    /// Joints closer than this are the same place, and bones shorter than this are not kept.
    static let touchDistance: Float = 1e-3

    // MARK: Reading

    /// Bones in the order of a tree, with how deep each one sits.
    var tree: [(bone: Bone, depth: Int)] {
        func rows(_ parent: Int?, _ depth: Int) -> [(bone: Bone, depth: Int)] {
            children(of: parent).flatMap { [($0, depth)] + rows($0.id, depth + 1) }
        }
        return rows(nil, 0)
    }

    /// The bone itself, its parent, and so on up to the root.
    func path(toRootFrom id: Int) -> [Int] {
        var result: [Int] = []
        var next: Int? = id
        while let bone = bone(next) {
            result.append(bone.id)
            next = bone.parent
        }
        return result
    }

    /// The closest bone that all the given bones hang from. It can be one of them.
    func commonAncestor(of ids: [Int]) -> Int? {
        guard let first = ids.first else { return nil }
        let others = ids.dropFirst().map { Set(path(toRootFrom: $0)) }
        return path(toRootFrom: first).first { candidate in others.allSatisfy { $0.contains(candidate) } }
    }

    /// Ends of related bones at the same place, including the joint itself.
    func joints(touching joint: Joint) -> Set<Joint> {
        guard let bone = bone(joint.bone), let root = path(toRootFrom: joint.bone).last else { return [] }
        let place = bone.position(joint.end)
        var result: Set<Joint> = []
        for id in [root] + descendants(of: root) {
            guard let other = self.bone(id) else { continue }
            for end in [Joint.End.head, .tail] where simd_distance(other.position(end), place) < Self.touchDistance {
                result.insert(Joint(bone: id, end: end))
            }
        }
        return result
    }

    /// A name that no other bone uses.
    func availableName(_ name: String, for id: Int? = nil) -> String {
        let used = Set(bones.filter { $0.id != id }.map(\.name))
        guard used.contains(name) else { return name }
        let side = BoneSide(name: name)?.rawValue ?? ""
        let base = name.dropLast(side.count)
        var number = 2
        while used.contains("\(base) \(number)\(side)") { number += 1 }
        return "\(base) \(number)\(side)"
    }

    // MARK: Editing

    /// Places joints. Nothing changes when that would leave a bone without length.
    @discardableResult
    mutating func place(_ joints: [Joint: SIMD3<Float>]) -> Bool {
        var next = self
        for (joint, position) in joints {
            next.update(joint.bone) { bone in
                if joint.end == .head { bone.head = position } else { bone.tail = position }
            }
        }
        guard !joints.keys.contains(where: { next.bone($0.bone)?.length ?? 0 < Self.touchDistance }) else { return false }
        self = next
        return true
    }

    /// Continues a bone with a child of the same length and direction.
    @discardableResult
    mutating func extend(_ id: Int) -> Int? {
        guard let bone = bone(id) else { return nil }
        return add(parent: id, head: bone.tail, tail: bone.tail + (bone.tail - bone.head))
    }

    /// How far the plane between left and right is away from the middle of the scene, toward the left side of the model.
    var middle: Float {
        if let center { return center }
        let side = facing.side
        let pairs = bones.compactMap { bone -> Float? in
            guard BoneSide(name: bone.name) == .left, let other = bones.first(where: { $0.name == BoneSide.swapped(bone.name) }) else { return nil }
            return dot(bone.head + other.head, side) / 2
        }
        return pairs.isEmpty ? 0 : pairs.reduce(0, +) / Float(pairs.count)
    }

    /// The same place on the other side of the model.
    func mirrored(_ point: SIMD3<Float>, middle: Float? = nil) -> SIMD3<Float> {
        let side = facing.side
        return point + side * (2 * ((middle ?? self.middle) - dot(point, side)))
    }

    /// The closest place between left and right.
    func centered(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let side = facing.side
        return point + side * (middle - dot(point, side))
    }

    /// The joint on the other side that belongs to this one, if both sides look the same right now.
    func twin(of joint: Joint) -> Joint? {
        guard let bone = bone(joint.bone), let other = counterpart(of: bone.id).flatMap({ self.bone($0) }) else { return nil }
        return simd_distance(mirrored(bone.position(joint.end)), other.position(joint.end)) < Self.touchDistance * 4 ? Joint(bone: other.id, end: joint.end) : nil
    }

    func isInMiddle(_ point: SIMD3<Float>) -> Bool { simd_distance(mirrored(point), point) < Self.touchDistance * 2 }

    /// Whether a bone or something that hangs from it lies beside the middle, so that it has another side.
    func canMirror(_ id: Int) -> Bool {
        ([id] + descendants(of: id)).contains { bone($0).map { !isCentered($0) } ?? false }
    }

    private func isCentered(_ bone: Bone) -> Bool { isInMiddle(bone.head) && isInMiddle(bone.tail) }

    private func isMirrored(_ a: Bone, _ b: Bone) -> Bool {
        simd_distance(mirrored(a.head), b.head) < Self.touchDistance && simd_distance(mirrored(a.tail), b.tail) < Self.touchDistance
    }

    /// Builds the other side of a limb, or updates it when it is already there.
    /// Bones in the middle stay as they are. Returns the bone that matches the given one.
    @discardableResult
    mutating func mirror(_ id: Int) -> Int? {
        let middle = middle, side = facing.side
        var match: [Int: Int] = [:]
        var written: Set<Int> = []
        for source in [id] + descendants(of: id) {
            guard var bone = bone(source), !written.contains(source) else { continue }
            if isCentered(bone) {
                match[source] = source
                continue
            }
            if BoneSide(name: bone.name) == nil {
                let place = (bone.head + bone.tail) / 2
                let side: BoneSide = dot(place - mirrored(place, middle: middle), side) >= 0 ? .left : .right
                let twin = bones.first { $0.id != source && $0.parent == bone.parent && isMirrored(bone, $0) }
                bone.name = availableName(bone.name + side.rawValue, for: source)
                update(source) { $0.name = bone.name }
                // Two sides that were placed by hand become a pair instead of a third bone.
                if let twin, BoneSide(name: twin.name) == nil { update(twin.id) { $0.name = BoneSide.swapped(bone.name)! } }
            }
            let name = BoneSide.swapped(bone.name)!
            let parent = bone.parent.map { match[$0] ?? counterpart(of: $0) ?? $0 }
            let head = mirrored(bone.head, middle: middle), tail = mirrored(bone.tail, middle: middle)
            let twin: Int
            if let existing = bones.first(where: { $0.name == name })?.id {
                twin = existing
                update(twin) { ($0.head, $0.tail) = (head, tail) }
                setParent(of: twin, to: parent)
            } else {
                twin = add(name: name, role: bone.role, parent: parent, head: head, tail: tail)
            }
            match[source] = twin
            written.insert(twin)
        }
        return match[id]
    }

    /// The bone with the same name on the other side.
    func counterpart(of id: Int) -> Int? {
        guard let name = bone(id).flatMap({ BoneSide.swapped($0.name) }) else { return nil }
        return bones.first { $0.name == name }?.id
    }
}

nonisolated extension Project {
    /// Removes a bone. What it moved now follows its parent.
    mutating func removeBone(_ id: Int) {
        guard let bone = skeleton.bone(id) else { return }
        for layer in layers.indices {
            let affected = layers[layer].mesh.vertices.indices.filter { layers[layer].mesh.vertices[$0].weight(of: id) > 0 }
            if !affected.isEmpty { layers[layer].mesh.updateVertices(affected) { _, vertex in vertex.replaceBone(id, with: bone.parent) } }
            guard layers[layer].mesh.faces.contains(where: { $0.bone == Int32(id) }) else { continue }
            layers[layer].mesh.updateFaces { if $1.bone == Int32(id) { $1.bone = Int32(bone.parent ?? -1) } }
        }
        skeleton.remove(id)
        for clip in clips.indices { clips[clip].tracks.removeAll { $0.target == .bone(id) } }
    }
}

nonisolated extension Vertex {
    mutating func replaceBone(_ old: Int, with new: Int?) {
        guard let new else { return removeBone(old) }
        let total = weight(of: old) + weight(of: new)
        for slot in 0..<4 {
            if bones[slot] == Int32(new) {
                (bones[slot], weights[slot]) = (-1, 0)
            } else if bones[slot] == Int32(old) {
                (bones[slot], weights[slot]) = (Int32(new), total)
            }
        }
    }
}
