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
    /// Also knows other common ways to write a side, such as `_l`.
    static func swapped(_ name: String) -> String? {
        let pairs = [(".L", ".R"), ("_L", "_R"), (".l", ".r"), ("_l", "_r")]
        for (left, right) in pairs {
            if name.hasSuffix(left) { return name.dropLast(2) + right }
            if name.hasSuffix(right) { return name.dropLast(2) + left }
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

    /// Whether a bone or something that hangs from it lies beside the middle, so that it has another side.
    func canMirror(_ id: Int) -> Bool {
        ([id] + descendants(of: id)).contains { bone($0).map { !isCentered($0) } ?? false }
    }

    private func isCentered(_ bone: Bone) -> Bool {
        abs(bone.head.x) < Self.touchDistance && abs(bone.tail.x) < Self.touchDistance
    }

    private func isMirrored(_ a: Bone, _ b: Bone) -> Bool {
        let flip = SIMD3<Float>(-1, 1, 1)
        return simd_distance(a.head * flip, b.head) < Self.touchDistance && simd_distance(a.tail * flip, b.tail) < Self.touchDistance
    }

    /// Builds the other side of a limb across x, or updates it when it is already there.
    /// Bones in the middle stay as they are. Returns the bone that matches the given one.
    @discardableResult
    mutating func mirror(_ id: Int) -> Int? {
        let flip = SIMD3<Float>(-1, 1, 1)
        var match: [Int: Int] = [:]
        var written: Set<Int> = []
        for source in [id] + descendants(of: id) {
            guard var bone = bone(source), !written.contains(source) else { continue }
            if isCentered(bone) {
                match[source] = source
                continue
            }
            if BoneSide(name: bone.name) == nil {
                let side: BoneSide = bone.head.x + bone.tail.x >= 0 ? .left : .right
                let twin = bones.first { $0.id != source && $0.parent == bone.parent && isMirrored(bone, $0) }
                bone.name = availableName(bone.name + side.rawValue, for: source)
                update(source) { $0.name = bone.name }
                // Two sides that were placed by hand become a pair instead of a third bone.
                if let twin, BoneSide(name: twin.name) == nil { update(twin.id) { $0.name = BoneSide.swapped(bone.name)! } }
            }
            let name = BoneSide.swapped(bone.name)!
            let parent = bone.parent.map { match[$0] ?? counterpart(of: $0) ?? $0 }
            let twin: Int
            if let existing = bones.first(where: { $0.name == name })?.id {
                twin = existing
                update(twin) { ($0.head, $0.tail) = (bone.head * flip, bone.tail * flip) }
                setParent(of: twin, to: parent)
            } else {
                twin = add(name: name, parent: parent, head: bone.head * flip, tail: bone.tail * flip)
            }
            match[source] = twin
            written.insert(twin)
        }
        return match[id]
    }

    /// The bone with the same name on the other side.
    private func counterpart(of id: Int) -> Int? {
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
            guard !affected.isEmpty else { continue }
            layers[layer].mesh.updateVertices(affected) { _, vertex in vertex.replaceBone(id, with: bone.parent) }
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
