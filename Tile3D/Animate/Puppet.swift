import Foundation
import simd

/// A rigged model that is posed the way an animator thinks: lean, look, step, swing.
///
/// It stands upright and faces positive z. Angles are in degrees.
nonisolated struct Puppet: Sendable {
    struct Leg: Sendable {
        /// From the hip to the ankle.
        var bones: [Bone]
        var foot: Bone?
        /// Where the leg turns at rest, from the hip to the ankle.
        var joints: [SIMD3<Float>]
        /// Corners of the sole at rest.
        var sole: [SIMD3<Float>]
        var isLeft: Bool
        /// Which way the knee points.
        var bend: SIMD3<Float>

        var hip: SIMD3<Float> { joints[0] }
        var ankle: SIMD3<Float> { joints.last! }
        var length: Float { zip(joints, joints.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }
        var canBend: Bool { bones.count > 1 }
        /// Nearly as wide as it is long. A block like that tips over when it stands at an angle or bends.
        var isStubby: Bool { ModelShape.Box(sole).map { max($0.size.x, $0.size.z) > length * 0.75 } ?? false }
        /// A shin without a foot tips onto its edge as soon as the knee bends, which makes the leg longer instead of shorter.
        var isStiff: Bool { canBend && foot == nil }
    }

    /// Where a foot goes, measured from where it stands at rest. `toes` turns it down in front.
    struct Footstep: Sendable {
        var forward: Float = 0
        var lift: Float = 0
        var side: Float = 0
        var toes: Float = 0
    }

    let skeleton: Skeleton
    private(set) var poses: [Int: Pose] = [:]
    let forward = SIMD3<Float>.forward
    let left = SIMD3<Float>.right
    /// Turns the puppet to where the model looks.
    let heading: simd_quatf
    /// The lowest place of the model at rest.
    let ground: Float
    let height: Float
    let legs: [Leg]
    let frontLegs: [Leg]
    /// How far the model can step, or a share of its height without legs.
    let reach: Float
    /// How much the head hides a raised hand from somebody who looks from the other side, from 0 to 1.
    let cover: Float
    /// The bone that carries everything else.
    let root: Bone?
    /// Bones that hang from nothing in the model. Here they follow the body.
    private let strays: Set<Int>
    /// From the hips to the neck.
    private let spine: [Bone]
    /// The points of every bone's part that stick out the farthest.
    private let outlines: [Int: [SIMD3<Float>]]
    /// How far something can go until it touches the ground. That takes a search, and is the same for every frame of a motion.
    private var limits: [String: Float] = [:]

    /// Takes a model that looks in any direction.
    init(skeleton: Skeleton, meshes: [Mesh]) {
        // Whoever stands on a floor moves on top of it, and does not take it along.
        var skeleton = skeleton.withRoles, meshes = meshes.map(\.withoutStillTiles)
        let heading = skeleton.facing.turn
        if skeleton.facing != .front {
            skeleton.transform(by: simd_float4x4(heading.inverse))
            for index in meshes.indices { meshes[index].transform(by: simd_float4x4(heading.inverse)) }
        }
        self.init(skeleton, meshes, places: meshes.flatMap { $0.vertices.map(\.position) }, heading: heading)
    }

    /// Takes the points of an upright model at rest. Without its tiles, nothing knows what touches the ground.
    init(skeleton: Skeleton, places: [SIMD3<Float>]) { self.init(skeleton.withRoles, [], places: places, heading: Facing.front.turn) }

    private init(_ original: Skeleton, _ meshes: [Mesh], places: [SIMD3<Float>], heading: simd_quatf) {
        self.heading = heading
        // The body is moved by the closest bone that everything with a role hangs from.
        var skeleton = original
        let tops = skeleton.bones.filter { $0.parent == nil }.map { top in (id: top.id, parts: ([top.id] + skeleton.descendants(of: top.id)).filter { skeleton.bone($0)?.role != nil }) }
        let main = tops.max { $0.parts.count < $1.parts.count }, root = main.flatMap { skeleton.commonAncestor(of: $0.parts) ?? $0.id }
        strays = Set(tops.map(\.id)).subtracting([main?.id].compactMap(\.self))
        for stray in strays { skeleton.setParent(of: stray, to: root) }
        self.skeleton = skeleton
        self.root = skeleton.bone(root)
        let chest = skeleton.bones.last { $0.role == .spine }
        spine = chest.map { skeleton.path(toRootFrom: $0.id).reversed().compactMap(skeleton.bone).filter { $0.role == .spine } } ?? []
        outlines = Outline.all(of: meshes, on: skeleton)

        var places = places
        if places.isEmpty { places = skeleton.bones.flatMap { [$0.head, $0.tail] } }
        let low = places.map(\.y).min() ?? 0
        ground = low
        height = max((places.map(\.y).max() ?? 1) - low, 1e-3)

        let ends = skeleton.bones.filter { [.thigh, .shin, .foot, .frontThigh, .frontShin].contains($0.role) }
        func below(_ bone: Bone, _ role: BoneRole) -> Bone? { skeleton.descendants(of: bone.id).lazy.compactMap(skeleton.bone).first { $0.role == role } }
        func legs(_ upper: BoneRole, _ lower: BoneRole, bend: SIMD3<Float>) -> [Leg] {
            [true, false].compactMap { isLeft in
                guard let first = skeleton.bone(upper, isLeft: isLeft) else { return nil }
                let bones = [first] + [below(first, lower)].compactMap(\.self), end = below(bones.last!, .foot)
                let joints = bones.map(\.head) + [end?.head ?? bones.last!.tail]
                let own = Set((bones + [end].compactMap(\.self)).map(\.id)), length = zip(joints, joints.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
                let near = places.filter { place in
                    place.y < low + max(length * 0.12, 1e-3)
                        && ends.min { $0.distance(to: place) < $1.distance(to: place) }.map { own.contains($0.id) } ?? false
                }
                let ankle = joints.last!, side = length * 0.12
                let box = ModelShape.Box(near) ?? ModelShape.Box([ankle - SIMD3(side, 0, side), ankle + SIMD3(side, 0, side)])!
                let sole = [box.min.x, box.max.x].flatMap { x in [box.min.z, box.max.z].map { SIMD3(x, min(box.min.y, ankle.y), $0) } }
                return Leg(bones: bones, foot: end, joints: joints, sole: sole, isLeft: isLeft, bend: bend)
            }
        }
        let isPerson = skeleton.kind == .person
        self.legs = legs(.thigh, .shin, bend: isPerson ? forward : -forward)
        frontLegs = legs(.frontThigh, .frontShin, bend: forward)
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

    mutating func rest() { poses = [:] }

    /// The pose of a bone in the model, where some bones hang from nothing.
    func pose(of id: Int) -> Pose {
        let pose = poses[id] ?? .rest
        guard strays.contains(id), let bone = skeleton.bone(id) else { return pose }
        let body = matrix(bone.parent)
        return Pose(
            translation: body.transform(point: bone.head + pose.translation) - bone.head, rotation: simd_normalize(body.turn * pose.rotation),
            scale: pose.scale * (root.flatMap { poses[$0.id] }?.scale ?? .one))
    }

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
        let row = role == .spine ? spine : [skeleton.bone(role)].compactMap(\.self)
        var share = rotation(lean: lean, turn: turn, tilt: tilt)
        // A back with several bones bends evenly.
        if row.count > 1 { share = simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), share, 1 / Float(row.count)) }
        for bone in row { poses[bone.id, default: .rest].rotation = share }
        if up != 0, let bone = row.first { poses[bone.id]?.translation = .up * up }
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
        guard let end = skeleton.descendants(of: bone.id).lazy.compactMap(skeleton.bone).first(where: { $0.role == lower }) else { return }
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

    mutating func step(_ leg: Leg, to step: Footstep) { self.step(leg, to: step, rollsAside: false) }

    private mutating func step(_ leg: Leg, to step: Footstep, rollsAside: Bool) {
        let turn = rotation(lean: step.toes)
        place(leg, at: ankle(of: leg, for: step, turned: leg.foot == nil ? rotation() : turn, rollsAside: rollsAside), foot: turn)
        guard leg.foot == nil, leg.canBend else { return }
        for _ in 0..<2 { place(leg, at: ankle(of: leg, for: step, turned: matrix(leg.bones.last!.id).turn, rollsAside: rollsAside), foot: turn) }
    }

    /// Brings a foot to its place. A leg without a knee moves up into the body for that, because it cannot get shorter.
    mutating func plant(_ leg: Leg, at step: Footstep, rollsAside: Bool = true) {
        guard !leg.canBend else { return self.step(leg, to: step, rollsAside: rollsAside) }
        let turn = rotation(lean: step.toes), base = matrix(leg.bones[0].parent), hip = base.transform(point: leg.hip)
        for round in 0..<5 {
            let target = ankle(of: leg, for: step, turned: leg.foot != nil ? turn : round == 0 ? rotation() : matrix(leg.bones[0].id).turn, rollsAside: rollsAside)
            place(leg, at: target, foot: turn)
            let away = target - hip, short = min(leg.length - simd_length(away), leg.length * 0.4)
            if short > 0 { poses[leg.bones[0].id]?.translation = -base.turn.inverse.act(away.normalizedOrZero) * short }
        }
    }

    /// Lets a leg stand the way it does at rest while the body comes down around it.
    mutating func sink(_ leg: Leg) {
        let back = matrix(leg.bones[0].parent).inverse
        for bone in leg.bones + [leg.foot].compactMap(\.self) { poses[bone.id] = .rest }
        poses[leg.bones[0].id] = Pose(translation: back.transform(point: leg.hip) - leg.hip, rotation: back.turn)
    }

    /// Brings several feet to their places, after the body has come down far enough for all of them.
    mutating func plant(_ steps: [(leg: Leg, to: Footstep)]) {
        settle(steps, share: 1, slides: true)
        for (leg, place) in steps { plant(leg, at: place) }
    }

    /// The lowest corner of a foot touches the ground, not the ankle. It must not slip while the foot rolls over it, forward or also to a side.
    private func ankle(of leg: Leg, for step: Footstep, turned rotation: simd_quatf, rollsAside: Bool = false) -> SIMD3<Float> {
        let corners = leg.sole.map { (rest: $0 - leg.ankle, now: rotation.act($0 - leg.ankle)) }, low = corners.min { $0.now.y < $1.now.y }!
        var place = leg.ankle + forward * (step.forward + dot(forward, low.rest - low.now)) + left * (step.side + (rollsAside ? dot(left, low.rest - low.now) : 0))
        place.y = ground + step.lift - low.now.y
        return place
    }

    /// How much higher the joint above a leg could be than at rest, with the foot still in its place and the leg straight.
    func room(above leg: Leg, at step: Footstep) -> Float {
        var target = leg.ankle + forward * step.forward, hip = leg.hip
        for _ in 0..<3 {
            let across = target.x - hip.x, along = target.z - hip.z, length = leg.length * (leg.canBend ? 0.995 : 1)
            hip.y = target.y + max(length * length - across * across - along * along, 0).squareRoot()
            // It stands on its edge as soon as the leg is at an angle, which lifts it.
            target = ankle(of: leg, for: step, turned: leg.foot == nil ? simd_quatf(turning: leg.ankle - leg.hip, to: target - hip) : rotation(lean: step.toes))
        }
        return hip.y - leg.hip.y
    }

    /// Brings the ankle to any place, also in the air.
    mutating func put(_ leg: Leg, at place: SIMD3<Float>, toes: Float) { self.place(leg, at: place, foot: rotation(lean: toes)) }

    /// Where the joint above a leg is right now, and where its ankle is.
    func ends(of leg: Leg) -> (hip: SIMD3<Float>, ankle: SIMD3<Float>) {
        (matrix(leg.bones[0].parent).transform(point: leg.hip), matrix(leg.bones.last!.id).transform(point: leg.ankle))
    }

    /// Lets a leg hang in the air. `length` is how far it is stretched, from 0 to 1.
    mutating func hang(_ leg: Leg, length: Float, forward: Float = 0, toes: Float = 0) {
        let base = matrix(leg.bones[0].parent)
        let hip = base.transform(point: leg.hip)
        let along = simd_normalize(-SIMD3<Float>.up + self.forward * forward)
        place(leg, at: hip + along * leg.length * length, foot: rotation(lean: toes))
        if !leg.canBend { poses[leg.bones[0].id]?.translation = -base.turn.inverse.act(along) * leg.length * min(1 - length, 0.3) }
    }

    private mutating func place(_ leg: Leg, at target: SIMD3<Float>, foot: simd_quatf) {
        let base = matrix(leg.bones[0].parent)
        let solved = LimbSolver.solve(leg.joints.map(base.transform(point:)), target: target, bend: base.turn.act(leg.bend))
        var parent = base.turn
        for (index, bone) in leg.bones.enumerated() {
            let wanted = parent.inverse.act(solved[index + 1] - solved[index])
            let rotation = simd_quatf(turning: leg.joints[index + 1] - leg.joints[index], to: wanted)
            poses[bone.id] = Pose(rotation: rotation)
            parent = parent * rotation
        }
        if let end = leg.foot { poses[end.id] = Pose(rotation: simd_normalize(parent.inverse * foot)) }
    }

    /// Lowers the body until feet can reach their places. Those in the air count too, or the body would drop when they land.
    mutating func settle(_ steps: [(leg: Leg, to: Footstep)], share: Float = 0.985, slides: Bool = false) {
        guard let root else { return }
        var drop: Float = 0
        for step in steps where step.leg.canBend || slides {
            let hip = matrix(step.leg.bones[0].parent).transform(point: step.leg.hip)
            let turn = rotation(lean: step.leg.foot == nil ? 0 : step.to.toes)
            let target = ankle(of: step.leg, for: step.to, turned: turn), away = target - hip
            let limit = step.leg.length * (step.leg.canBend ? share : 1), room = limit * limit - away.x * away.x - away.z * away.z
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

    /// Pulls a leg up into the body by the little that its foot needs to swing past without scraping over the ground.
    mutating func clear(_ leg: Leg, by gap: Float) {
        let depth = ground + gap - lowest(leg), up = matrix(leg.bones[0].parent).turn.inverse.act(.up)
        if depth > 0 { poses[leg.bones[0].id]?.translation += up * depth }
    }

    private func lowest(_ leg: Leg) -> Float {
        let matrix = matrix((leg.foot ?? leg.bones.last!).id)
        return leg.sole.map { matrix.transform(point: $0).y }.min()!
    }

    // MARK: Ground

    /// Whether a bone is part of a leg, or carries one.
    func reachesGround(with bone: Bone) -> Bool {
        let part = part(bone)
        return (legs + frontLegs).contains { leg in part.contains(leg.bones[0].id) || leg.bones.contains { $0.id == bone.id } || leg.foot?.id == bone.id }
    }

    /// A bone and everything that hangs from it.
    func part(_ bone: Bone?) -> Set<Int> { bone.map { Set([$0.id] + skeleton.descendants(of: $0.id)) } ?? [] }

    /// The body with everything that is worn on it, but without limbs, head and tail.
    var core: Set<Int> {
        let ends: Set<BoneRole> = [.neck, .head, .tail, .upperArm, .wing, .thigh, .frontThigh]
        return Set(skeleton.bones.map(\.id)).subtracting(skeleton.bones.filter { $0.role.map(ends.contains) ?? false }.flatMap { part($0) })
    }

    /// The room that the part of a bone takes at rest, without what hangs from it.
    func size(of bone: Bone?) -> SIMD3<Float>? { bone.flatMap { outlines[$0.id] }.flatMap { ModelShape.Box($0) }?.size }

    /// How far some bones, or everything, are above the ground right now.
    func gap(below bones: Set<Int>? = nil) -> Float {
        let matrices = skeleton.skinMatrices { poses[$0] ?? .rest }
        var low = Float.infinity
        for (bone, matrix) in zip(skeleton.bones, matrices) where bones?.contains(bone.id) ?? true {
            for point in outlines[bone.id] ?? [] { low = min(low, matrix.transform(point: point).y) }
        }
        return low.isFinite ? low - ground : 0
    }

    /// Goes on with a movement until some bones touch the ground. Returns how far it got, or the end when nothing was in the way.
    /// `slack` is a share of the height that they may sink in.
    @discardableResult
    mutating func lower(_ bones: Set<Int>, from start: Float, to end: Float, slack: Float = 1e-3, _ move: (inout Puppet, Float) -> Void) -> Float {
        search(bones, from: start, to: end, slack: slack, untilFree: false, move)
    }

    /// Stays as close to where a movement should be as the ground allows, and gives way toward the other end.
    mutating func giveWay(_ bones: Set<Int>, from wanted: Float, to end: Float, _ move: (inout Puppet, Float) -> Void) {
        search(bones, from: wanted, to: end, slack: 1e-3, untilFree: true, move)
    }

    /// Whatever arms hold, and wings and tails, must not go through the ground. They rise until they are free. `margin` is a share of the height.
    mutating func clearGround(margin: Float) {
        // Somebody with a long body on very short legs would dive into it.
        let depth = -gap(below: core.union(part(skeleton.bone(.neck) ?? skeleton.bone(.head)))) - height * 4e-3
        if depth > 0 { raise(depth) }
        for bone in skeleton.bones {
            guard let role = bone.role, [.upperArm, .wing, .tail].contains(role), !skeleton.path(toRootFrom: bone.id).dropFirst().contains(where: { skeleton.bone($0)?.role == role }) else { continue }
            let part = part(bone), pose = poses[bone.id]?.rotation ?? rotation(), way: Float = role == .upperArm ? -160 : 160
            guard gap(below: part) < height * margin else { continue }
            search(part, from: 0, to: way, slack: -margin, untilFree: true) { $0.set(bone, $0.rotation(lean: $1) * pose) }
        }
    }

    /// Goes ahead in steps first, because something long can be free, in the way and free again.
    @discardableResult
    private mutating func search(
        _ bones: Set<Int>, from start: Float, to end: Float, slack: Float, untilFree: Bool, _ move: (inout Puppet, Float) -> Void
    ) -> Float {
        func isFree(_ value: Float) -> Bool {
            move(&self, value)
            return gap(below: bones) > -height * slack
        }
        let steps = 20
        var last = start
        for index in 0...steps {
            let next = start + (end - start) * Float(index) / Float(steps)
            guard isFree(next) == untilFree else {
                last = next
                continue
            }
            guard index > 0 else { return start }
            var (before, after) = (last, next)
            for _ in 0..<8 {
                let middle = (before + after) / 2
                if isFree(middle) == untilFree { after = middle } else { before = middle }
            }
            let found = untilFree ? after : before
            move(&self, found)
            return found
        }
        move(&self, end)
        return end
    }

    /// Remembers what a search has found.
    mutating func limit(_ name: String, _ find: (inout Puppet) -> Float) -> Float {
        if let known = limits[name] { return known }
        let before = poses, found = find(&self)
        (poses, limits[name]) = (before, found)
        return found
    }

    /// Moves the body up or down.
    mutating func raise(_ amount: Float) {
        guard let root else { return }
        poses[root.id, default: .rest].translation.y += amount
    }
}

/// The few points of a part that can touch anything: those that stick out the farthest in many directions.
private nonisolated struct Outline {
    private static let directions: [SIMD3<Float>] = {
        let steps: [Float] = [-1, 0, 1], all = steps.flatMap { x in steps.flatMap { y in steps.map { SIMD3(x, y, $0) } } }
        return all.filter { $0 != .zero }.map { simd_normalize($0) }
    }()

    private var reach = [Float](repeating: -.infinity, count: 26)
    private var points = [SIMD3<Float>](repeating: .zero, count: 26)

    private mutating func add(_ point: SIMD3<Float>) {
        for index in 0..<26 {
            let reach = dot(point, Self.directions[index])
            if reach > self.reach[index] { (self.reach[index], points[index]) = (reach, point) }
        }
    }

    /// What follows each bone. Points between two bones go with the one that pulls harder, and those without any with the closest one.
    static func all(of meshes: [Mesh], on skeleton: Skeleton) -> [Int: [SIMD3<Float>]] {
        var result: [Int32: Outline] = [:]
        for mesh in meshes {
            var added = [Int32](repeating: -1, count: mesh.vertices.count)
            for face in mesh.faces {
                for corner in 0..<face.count {
                    let index = face[corner], vertex = mesh.vertices[index]
                    var bone = face.bone
                    if bone < 0, vertex.isWeighted { bone = vertex.bones[(0..<4).max { vertex.weights[$0] < vertex.weights[$1] }!] }
                    if bone < 0 { bone = skeleton.bones.min { $0.distance(to: vertex.position) < $1.distance(to: vertex.position) }.map { Int32($0.id) } ?? -1 }
                    guard added[index] != bone else { continue }
                    added[index] = bone
                    result[bone, default: Outline()].add(vertex.position)
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: result.map { (Int($0.key), Array(Set($0.value.points))) })
    }
}
