import Foundation
import simd

nonisolated extension Skeleton {
    /// The bone with a role, on one side for limbs.
    func bone(_ role: BoneRole, isLeft: Bool? = nil) -> Bone? {
        bones.first { bone in
            guard bone.role == role else { return false }
            guard let isLeft else { return true }
            return (dot(bone.head - mirrored(bone.head), facing.side) > 0) == isLeft
        }
    }

    /// What kind of body the bones make up.
    var kind: SkeletonKind {
        let roles = Set(bones.compactMap(\.role))
        if roles.contains(.frontThigh) { return .animal }
        if roles.contains(.wing) { return .bird }
        if !roles.isDisjoint(with: [.thigh, .upperArm, .spine]) { return .person }
        return roles.contains(.link) ? .chain : .object
    }

    /// Bones that were placed by hand, or come from another app, get their roles from their names.
    var withRoles: Skeleton {
        guard !bones.contains(where: { $0.role != nil }) else { return self }
        let words: [(BoneRole, [String])] = [
            (.frontShin, ["frontshin", "frontlower"]), (.frontThigh, ["frontleg", "frontthigh", "foreleg", "frontupper"]),
            (.forearm, ["forearm", "lowerarm", "elbow"]), (.upperArm, ["arm"]),
            (.shin, ["shin", "calf", "lowerleg", "knee"]), (.foot, ["foot", "toe"]), (.thigh, ["thigh", "leg"]),
            (.wingTip, ["wingtip"]), (.wing, ["wing"]), (.tail, ["tail"]), (.neck, ["neck"]), (.head, ["head"]),
            (.hips, ["hip", "pelvis", "body"]), (.spine, ["spine", "chest", "torso"]), (.link, ["link", "chain", "rope"])
        ]
        var result = self
        for bone in bones {
            let name = bone.name.lowercased().filter(\.isLetter).replacing("armature", with: "")
            guard var role = words.first(where: { $0.1.contains { name.contains($0) } })?.0 else { continue }
            // Some apps call the upper part of a leg just that, and the lower one the leg.
            let above = result.path(toRootFrom: bone.id).dropFirst().compactMap { result.bone($0)?.role }
            if role == .thigh, above.contains(.thigh) { role = .shin }
            if role == .upperArm, above.contains(.upperArm) { role = .forearm }
            result.update(bone.id) { $0.role = role }
        }
        return result
    }
}

/// A rigged model that is posed the way an animator thinks: lean, look, step, swing.
///
/// It stands upright and faces positive z. Angles are in degrees.
nonisolated struct Puppet {
    struct Leg {
        /// From the hip to the ankle.
        var bones: [Bone]
        var foot: Bone?
        /// Corners of the sole at rest.
        var sole: [SIMD3<Float>]
        var isLeft: Bool
        /// Which way the knee points.
        var bend: SIMD3<Float>

        var ankle: SIMD3<Float> { bones.last!.tail }
        var length: Float { bones.reduce(0) { $0 + $1.length } }
        var canBend: Bool { bones.count > 1 }
    }

    /// Where a foot goes, measured from where it stands at rest. `toes` turns it down in front.
    struct Footstep {
        var forward: Float = 0
        var lift: Float = 0
        var side: Float = 0
        var toes: Float = 0
    }

    let skeleton: Skeleton
    private(set) var poses: [Int: Pose] = [:]
    let forward = SIMD3<Float>.forward
    let left = SIMD3<Float>.right
    /// The lowest place of the model at rest.
    let ground: Float
    let height: Float
    let legs: [Leg]
    let frontLegs: [Leg]
    /// How far the model can step, or a share of its height without legs.
    let reach: Float
    /// How much the head hides a raised hand from somebody who looks from the other side, from 0 to 1.
    let cover: Float

    /// Takes the points of the model at rest.
    init(skeleton: Skeleton, places: [SIMD3<Float>]) {
        let skeleton = skeleton.withRoles
        self.skeleton = skeleton
        var places = places
        if places.isEmpty { places = skeleton.bones.flatMap { [$0.head, $0.tail] } }
        let low = places.map(\.y).min() ?? 0
        ground = low
        height = max((places.map(\.y).max() ?? 1) - low, 1e-3)

        let ends = skeleton.bones.filter { [.thigh, .shin, .foot, .frontThigh, .frontShin].contains($0.role) }
        func legs(_ upper: BoneRole, _ lower: BoneRole, _ foot: BoneRole?, bend: SIMD3<Float>) -> [Leg] {
            [true, false].compactMap { isLeft in
                guard let first = skeleton.bone(upper, isLeft: isLeft) else { return nil }
                let bones = [first] + skeleton.children(of: first.id).filter { $0.role == lower }.prefix(1)
                let end = foot.flatMap { role in skeleton.children(of: bones.last!.id).first { $0.role == role } }
                let own = Set((bones + [end].compactMap(\.self)).map(\.id)), length = bones.reduce(0) { $0 + $1.length }
                let near = places.filter { place in
                    place.y < low + max(length * 0.12, 1e-3)
                        && ends.min { $0.distance(to: place) < $1.distance(to: place) }.map { own.contains($0.id) } ?? false
                }
                let ankle = bones.last!.tail, side = length * 0.12
                let box = ModelShape.Box(near) ?? ModelShape.Box([ankle - SIMD3(side, 0, side), ankle + SIMD3(side, 0, side)])!
                let sole = [box.min.x, box.max.x].flatMap { x in [box.min.z, box.max.z].map { SIMD3(x, min(box.min.y, ankle.y), $0) } }
                return Leg(bones: Array(bones), foot: end, sole: sole, isLeft: isLeft, bend: bend)
            }
        }
        let isAnimal = skeleton.kind == .animal
        self.legs = legs(.thigh, .shin, .foot, bend: isAnimal || skeleton.kind == .bird ? -forward : forward)
        frontLegs = legs(.frontThigh, .frontShin, nil, bend: forward)
        reach = self.legs.first?.length ?? height * 0.4
        if let head = skeleton.bone(.head), let arm = skeleton.bone(.upperArm, isLeft: true) {
            let top = places.filter { $0.y > head.head.y }.map { $0 - head.head }
            let size = (top.map { abs($0.x) }.max() ?? 0) + (top.map(\.z).max() ?? 0) * 0.7
            let length = skeleton.descendants(of: arm.id).compactMap(skeleton.bone).reduce(arm.length) { $0 + $1.length }
            cover = min(max((size / max(abs(arm.head.x - head.head.x) + length * 0.6, 1e-4) - 0.65) / 0.3, 0), 1)
        } else {
            cover = 0
        }
    }

    /// The bone that carries everything else.
    var root: Bone? { skeleton.bone(.hips) ?? skeleton.bones.first }

    mutating func rest() { poses = [:] }

    // MARK: Turning

    /// Forward lean, a turn toward the left, and a tilt toward the left.
    func rotation(lean: Float = 0, turn: Float = 0, tilt: Float = 0) -> simd_quatf {
        func degrees(_ value: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: value * .pi / 180, axis: axis) }
        return degrees(turn, .up) * degrees(lean, left) * degrees(-tilt, forward)
    }

    mutating func turn(_ bone: Bone?, lean: Float = 0, turn: Float = 0, tilt: Float = 0) {
        guard let bone else { return }
        poses[bone.id, default: .rest].rotation = rotation(lean: lean, turn: turn, tilt: tilt)
    }

    mutating func turn(_ role: BoneRole, lean: Float = 0, turn: Float = 0, tilt: Float = 0, up: Float = 0) {
        self.turn(skeleton.bone(role), lean: lean, turn: turn, tilt: tilt)
        if up != 0, let bone = skeleton.bone(role) { poses[bone.id]?.translation = .up * up }
    }

    /// Moves the whole body, and turns it around a place other than its first joint if one is given.
    mutating func body(forward: Float = 0, left: Float = 0, up: Float = 0, lean: Float = 0, turn: Float = 0, tilt: Float = 0, around center: SIMD3<Float>? = nil) {
        guard let root else { return }
        let rotation = rotation(lean: lean, turn: turn, tilt: tilt), arm = center.map { $0 - root.head } ?? .zero
        poses[root.id] = Pose(translation: self.forward * forward + self.left * left + .up * up + arm - rotation.act(arm), rotation: rotation)
    }

    /// Makes the whole body wider or taller, keeping its volume.
    mutating func stretch(_ amount: Float) {
        guard let root else { return }
        let wide = 1 / amount.squareRoot()
        poses[root.id, default: .rest].scale = SIMD3(wide, amount, wide)
    }

    mutating func scale(_ size: Float) {
        guard let root else { return }
        poses[root.id, default: .rest].scale = SIMD3(repeating: size)
    }

    mutating func set(_ bone: Bone, _ rotation: simd_quatf) { poses[bone.id, default: .rest].rotation = rotation }

    // MARK: Arms

    /// Swings an arm or a wing, starting from where it hangs straight down. `out` lifts it to the side, `ahead` brings a lifted arm
    /// to the front, and `bend` folds the lower part forward.
    mutating func arm(
        isLeft: Bool, swing: Float, out: Float = 4, ahead: Float = 0, bend: Float = 0, twist: Float = 0,
        upper: BoneRole = .upperArm, lower: BoneRole = .forearm
    ) {
        guard let bone = skeleton.bone(upper, isLeft: isLeft) else { return }
        let hang = simd_quatf(turning: bone.tail - bone.head, to: -.up)
        func degrees(_ value: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: value * .pi / 180, axis: axis) }
        let side: Float = isLeft ? 1 : -1
        poses[bone.id] = Pose(rotation: degrees(-swing, left) * degrees(-ahead * side, .up) * degrees(out * side, forward) * hang)
        guard let end = skeleton.children(of: bone.id).first(where: { $0.role == lower }) else { return }
        poses[end.id] = Pose(rotation: hang.inverse * degrees(twist * side, forward) * degrees(-bend, left) * hang)
    }

    // MARK: Legs

    private func matrix(_ bone: Int?) -> simd_float4x4 {
        var result = simd_float4x4.identity
        var next = skeleton.bone(bone)
        while let bone = next {
            let pose = poses[bone.id] ?? .rest
            result = simd_float4x4(translation: bone.head + pose.translation, rotation: pose.rotation, scale: pose.scale)
                * simd_float4x4(translation: -bone.head) * result
            next = skeleton.bone(bone.parent)
        }
        return result
    }

    mutating func step(_ leg: Leg, forward: Float = 0, lift: Float = 0, side: Float = 0, toes: Float = 0) {
        step(leg, to: Footstep(forward: forward, lift: lift, side: side, toes: toes))
    }

    mutating func step(_ leg: Leg, to step: Footstep) {
        let turn = rotation(lean: step.toes)
        place(leg, at: ankle(of: leg, for: step, turned: leg.foot == nil ? rotation() : turn), foot: turn)
        guard leg.foot == nil, leg.canBend else { return }
        for _ in 0..<2 { place(leg, at: ankle(of: leg, for: step, turned: matrix(leg.bones.last!.id).turn), foot: turn) }
    }

    /// The lowest corner of a foot touches the ground, not the ankle. It must not slip while the foot rolls over it.
    private func ankle(of leg: Leg, for step: Footstep, turned rotation: simd_quatf) -> SIMD3<Float> {
        let corners = leg.sole.map { (rest: $0 - leg.ankle, now: rotation.act($0 - leg.ankle)) }, low = corners.min { $0.now.y < $1.now.y }!
        var place = leg.ankle + forward * (step.forward + dot(forward, low.rest - low.now)) + left * step.side
        place.y = ground + step.lift - low.now.y
        return place
    }

    /// Lets a leg hang in the air. `length` is how far it is stretched, from 0 to 1.
    mutating func hang(_ leg: Leg, length: Float, forward: Float = 0, toes: Float = 0) {
        let base = matrix(leg.bones[0].parent)
        let hip = base.transform(point: leg.bones[0].head)
        let along = simd_normalize(-SIMD3<Float>.up + self.forward * forward)
        place(leg, at: hip + along * leg.length * length, foot: rotation(lean: toes))
    }

    private mutating func place(_ leg: Leg, at target: SIMD3<Float>, foot: simd_quatf) {
        let base = matrix(leg.bones[0].parent)
        let joints = (leg.bones.map(\.head) + [leg.ankle]).map(base.transform(point:))
        let solved = LimbSolver.solve(joints, target: target, bend: base.turn.act(leg.bend))
        var parent = base.turn
        for (index, bone) in leg.bones.enumerated() {
            let wanted = parent.inverse.act(solved[index + 1] - solved[index])
            let rotation = simd_quatf(turning: bone.tail - bone.head, to: wanted)
            poses[bone.id] = Pose(rotation: rotation)
            parent = parent * rotation
        }
        if let end = leg.foot { poses[end.id] = Pose(rotation: simd_normalize(parent.inverse * foot)) }
    }

    /// Lowers the body until feet can reach their places. Those in the air count too, or the body would drop when they land.
    mutating func settle(_ steps: [(leg: Leg, to: Footstep)], share: Float = 0.985) {
        guard let root else { return }
        var drop: Float = 0
        for step in steps where step.leg.canBend {
            let hip = matrix(step.leg.bones[0].parent).transform(point: step.leg.bones[0].head)
            let turn = rotation(lean: step.leg.foot == nil ? 0 : step.to.toes)
            let target = ankle(of: step.leg, for: step.to, turned: turn), away = target - hip
            let limit = step.leg.length * share, room = limit * limit - away.x * away.x - away.z * away.z
            drop = max(drop, hip.y - target.y - max(room, 0).squareRoot())
        }
        if drop > 0 { poses[root.id, default: .rest].translation.y -= drop }
    }

    /// Moves the body up or down until the lowest of these feet stands on the ground.
    mutating func stand(on legs: [Leg], lift: Float = 0) {
        guard let root, let low = legs.map(lowest).min() else { return }
        poses[root.id, default: .rest].translation.y += ground + lift - low
    }

    /// The same for legs that walk. The ones in the air count less and less, so that the body never drops at once.
    mutating func stand(on steps: [(leg: Leg, to: Footstep)]) {
        guard let root, let low = steps.map({ lowest($0.leg) + $0.to.lift }).min() else { return }
        poses[root.id, default: .rest].translation.y += ground - low
    }

    private func lowest(_ leg: Leg) -> Float {
        let matrix = matrix((leg.foot ?? leg.bones.last!).id)
        return leg.sole.map { matrix.transform(point: $0).y }.min()!
    }
}
