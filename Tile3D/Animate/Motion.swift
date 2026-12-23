import Foundation
import simd

/// Ready made motion for the ready made skeletons. Each one becomes a normal clip with as few keys as possible.
nonisolated enum Motion: String, CaseIterable, Identifiable, Sendable {
    case idle, walk, run, jump, wave, attack, hurt, fall, dance
    case eat, sit
    case fly, glide, flap, peck
    case sway, wiggle
    case spin, float, bounce, shake, pop

    var id: Self { self }

    static func all(for kind: SkeletonKind) -> [Motion] {
        switch kind {
        case .person: [.idle, .walk, .run, .jump, .wave, .dance, .attack, .hurt, .fall]
        case .animal: [.idle, .walk, .run, .jump, .eat, .sit, .attack]
        case .bird: [.idle, .walk, .fly, .glide, .flap, .jump, .peck]
        case .chain: [.sway, .wiggle]
        case .object: [.spin, .float, .bounce, .shake, .pop]
        }
    }

    /// Without wings there is nothing to beat, and without arms nothing to wave.
    static func all(for skeleton: Skeleton) -> [Motion] {
        let skeleton = skeleton.withRoles, roles = Set(skeleton.bones.compactMap(\.role))
        return all(for: skeleton.kind).filter { motion in
            switch motion {
            case .wave: roles.contains(.upperArm)
            case .fly, .glide, .flap: roles.contains(.wing)
            default: true
            }
        }
    }

    static let framesPerSecond = 24

    private var isOnce: Bool { [.jump, .attack, .hurt, .fall, .sit, .peck, .pop].contains(self) }

    private func length(for kind: SkeletonKind) -> Int {
        switch self {
        case .idle: kind == .person ? 48 : 60
        case .walk: 24
        case .run: 16
        case .jump: kind == .person ? 32 : 28
        case .wave: 48
        case .attack: 26
        case .hurt: 22
        case .fall: 36
        case .dance: 48
        case .eat: 96
        case .sit: 48
        case .fly: 16
        case .glide: 96
        case .flap: 24
        case .peck: 22
        case .sway: 48
        case .wiggle: 24
        case .spin, .float: 48
        case .bounce: 20
        case .shake: 20
        case .pop: 16
        }
    }

    /// The motion for a model, or nil when its bones do not fit.
    func clip(named name: String, skeleton: Skeleton, meshes: [Mesh]) -> Clip? {
        skeleton.isEmpty ? nil : clip(named: name, for: Puppet(skeleton: skeleton, meshes: meshes))
    }

    func clip(named name: String, for puppet: Puppet) -> Clip? {
        var puppet = puppet
        let kind = puppet.skeleton.kind
        guard Motion.all(for: puppet.skeleton).contains(self) else { return nil }
        let count = length(for: kind)
        var poses: [Int: [Pose]] = [:]
        for frame in 0...count {
            puppet.rest()
            pose(&puppet, kind: kind, frame: Float(frame), phase: Float(frame) / Float(count))
            // Only somebody who lies down really touches the ground with arms or a tail.
            puppet.clearGround(margin: [.fall, .sit].contains(self) ? -1e-3 : 0.012)
            for bone in puppet.skeleton.bones { poses[bone.id, default: []].append(puppet.pose(of: bone.id)) }
        }
        var clip = Clip(name: name, frameCount: count, framesPerSecond: Self.framesPerSecond, loops: !isOnce)
        for bone in puppet.skeleton.bones {
            let all = poses[bone.id]!
            guard !all.allSatisfy({ $0.matches(.rest) }) else { continue }
            // Fast motion hides more than slow motion does, but in a loop everybody sees a foot that slips.
            let isFast = isOnce || count < 20, holdsFeet = clip.loops && puppet.reachesGround(with: bone), share: Float = holdsFeet ? 0.6 : 1
            let finder = KeyFinder(
                poses: all, loops: clip.loops, step: isOnce ? 1 : 2, turn: (isFast ? 4.5 : 2.2) * share, distance: puppet.height * (isFast ? 0.012 : 0.005) * share)
            clip.updateTrack(.bone(bone.id)) { track in finder.keys().forEach { track.setKey($0) } }
        }
        // Whatever stands differently was set upright, and its motion is turned back in the end.
        if puppet.heading != Facing.front.turn { clip.transform(by: simd_float4x4(puppet.heading)) }
        return clip
    }

    private func pose(_ puppet: inout Puppet, kind: SkeletonKind, frame: Float, phase: Float) {
        switch (kind, self) {
        case (.person, .idle): puppet.personIdle(phase)
        case (.person, .walk): puppet.personWalk(phase)
        case (.person, .run): puppet.personRun(phase)
        case (.person, .jump): puppet.personJump(frame)
        case (.person, .wave): puppet.personWave(frame)
        case (.person, .attack): puppet.personAttack(frame)
        case (.person, .hurt): puppet.personHurt(frame)
        case (.person, .fall): puppet.personFall(frame)
        case (.person, .dance): puppet.personDance(phase)
        case (.animal, .idle): puppet.animalIdle(phase)
        case (.animal, .walk): puppet.animalWalk(phase)
        case (.animal, .run): puppet.animalRun(phase)
        case (.animal, .jump): puppet.animalJump(frame)
        case (.animal, .attack): puppet.animalAttack(frame)
        case (.animal, .eat): puppet.animalEat(frame)
        case (.animal, .sit): puppet.animalSit(frame)
        case (.bird, .idle): puppet.birdIdle(phase)
        case (.bird, .walk): puppet.birdWalk(phase)
        case (.bird, .fly): puppet.birdFly(phase)
        case (.bird, .glide): puppet.birdGlide(phase)
        case (.bird, .flap): puppet.birdFlap(phase)
        case (.bird, .jump): puppet.birdJump(frame)
        case (.bird, .peck): puppet.birdPeck(frame)
        case (.chain, .sway): puppet.chain(phase, amount: 7, delay: 0.09)
        case (.chain, .wiggle): puppet.chain(phase, amount: 20, delay: 0.17)
        case (_, .spin): puppet.body(turn: phase * 360)
        case (_, .float): puppet.objectFloat(phase)
        case (_, .bounce): puppet.objectBounce(phase)
        case (_, .shake): puppet.objectShake(phase)
        case (_, .pop): puppet.objectPop(frame)
        default: break
        }
    }
}

/// A value that passes through given points without swinging beyond them.
nonisolated struct Course: Sendable {
    private let stops: [(at: Float, value: Float)]

    init(_ stops: (Float, Float)...) { self.stops = stops.map { ($0.0, $0.1) } }

    subscript(time: Float) -> Float {
        guard let next = stops.firstIndex(where: { $0.at > time }) else { return stops.last!.value }
        guard next > 0 else { return stops[0].value }
        func slope(_ index: Int) -> Float { (stops[index + 1].value - stops[index].value) / (stops[index + 1].at - stops[index].at) }
        func flow(_ index: Int) -> Float {
            guard index > 0, index < stops.count - 1 else { return 0 }
            let a = slope(index - 1), b = slope(index)
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        let a = stops[next - 1], b = stops[next], length = b.at - a.at, t = (time - a.at) / length
        let t2 = t * t, t3 = t2 * t
        return a.value + (b.value - a.value) * (3 * t2 - 2 * t3) + length * (flow(next - 1) * (t3 - 2 * t2 + t) + flow(next) * (t3 - t2))
    }
}

/// Finds the few keys that describe a motion which is known at every frame.
nonisolated struct KeyFinder {
    /// The pose at every frame, with the last one at the end of the clip.
    let poses: [Pose]
    let loops: Bool
    /// Keys only sit on every second or third frame, so that those of different bones line up.
    let step: Int
    /// How much a turn, in degrees, and a place may differ from the motion.
    let turn: Float
    let distance: Float

    /// Keys, and how far they are from the motion at every frame. An error of 1 can just be accepted.
    private struct Draft {
        var track = Track(target: .bone(0))
        var errors: [Float]

        var worst: Float { errors.max() ?? 0 }
        var excess: Float { errors.reduce(0) { $0 + max($1 - 1, 0) } }
    }

    private var end: Int { poses.count - 1 }

    func keys() -> [Keyframe] {
        var draft = Draft(errors: Array(repeating: 0, count: poses.count))
        draft.track.setKey(Keyframe(frame: 0, pose: poses[0]))
        if !loops { draft.track.setKey(Keyframe(frame: end, pose: poses[end])) }
        for frame in 0...end { draft.errors[frame] = error(draft.track, frame) }
        while let frame = missing(in: draft) {
            change(&draft, around: frame) { $0.setKey(Keyframe(frame: frame, pose: poses[frame])) }
            refine(&draft)
        }
        // A key that was needed early on may have become useless.
        for key in inner(draft.track) {
            var fewer = draft
            change(&fewer, around: key.frame) { $0.removeKey(at: key.frame) }
            refine(&fewer)
            if fewer.excess <= draft.excess + 1e-3 { draft = fewer }
        }
        return draft.track.keys
    }

    /// The free frame closest to where the motion is the furthest off. The very worst place may lie between two keys, and then the
    /// next one has its turn.
    private func missing(in draft: Draft) -> Int? {
        let free = stride(from: 0, to: loops ? end : end + 1, by: step).filter { draft.track.key(at: $0) == nil }
        for (frame, _) in draft.errors.enumerated().filter({ $0.element > 1 }).sorted(by: { $0.element > $1.element }) {
            if let place = free.min(by: { abs($0 - frame) < abs($1 - frame) }), abs(place - frame) <= step { return place }
        }
        return nil
    }

    private func inner(_ track: Track) -> [Keyframe] { track.keys.filter { $0.frame != 0 && (loops || $0.frame != end) } }

    /// Moves every key to the frame next to it if that describes the motion better.
    private func refine(_ draft: inout Draft) {
        var least = draft.worst
        for key in inner(draft.track) {
            for frame in [key.frame - step, key.frame + step] where frame > 0 && frame < end && draft.track.key(at: frame) == nil {
                var moved = draft
                change(&moved, around: key.frame) {
                    $0.removeKey(at: key.frame)
                    $0.setKey(Keyframe(frame: frame, pose: poses[frame]))
                }
                if moved.worst < least * 0.98 {
                    (draft, least) = (moved, moved.worst)
                    break
                }
            }
        }
    }

    /// Changes keys close to a frame. Only what lies between the two keys before and the two after it can be different then.
    private func change(_ draft: inout Draft, around frame: Int, _ body: (inout Track) -> Void) {
        let old = draft.track.keys.map(\.frame)
        body(&draft.track)
        let frames = Set(old).intersection(draft.track.keys.map(\.frame)).sorted()
        let before = frames.filter { $0 < frame - step }.suffix(3), after = frames.filter { $0 > frame + step }.prefix(3)
        // In a loop, the last key leads on to the first one.
        guard before.count == 3, after.count == 3 else {
            for frame in 0...end { draft.errors[frame] = error(draft.track, frame) }
            return
        }
        for frame in before.first!...after.last! { draft.errors[frame] = error(draft.track, frame) }
    }

    private func error(_ track: Track, _ frame: Int) -> Float {
        let pose = track.pose(at: Double(frame), loop: loops ? end : nil), wanted = poses[frame]
        let angle = 2 * acos(min(abs(dot(pose.rotation.vector, wanted.rotation.vector)), 1)) * 180 / .pi
        return max(angle / turn, simd_distance(pose.translation, wanted.translation) / distance, simd_distance(pose.scale, wanted.scale) / 0.02)
    }
}
