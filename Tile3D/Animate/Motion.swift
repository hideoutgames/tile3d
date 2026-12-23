import Foundation
import simd

/// Ready made motion for the ready made skeletons. Each one becomes a normal clip with as few keys as possible.
nonisolated enum Motion: String, CaseIterable, Identifiable, Sendable {
    case idle, walk, run, jump, wave, attack
    case fly, peck
    case sway, wiggle
    case spin, float, bounce, shake, pop

    var id: Self { self }

    static func all(for kind: SkeletonKind) -> [Motion] {
        switch kind {
        case .person: [.idle, .walk, .run, .jump, .wave, .attack]
        case .animal: [.idle, .walk, .run, .jump, .attack]
        case .bird: [.idle, .walk, .fly, .jump, .peck]
        case .chain: [.sway, .wiggle]
        case .object: [.spin, .float, .bounce, .shake, .pop]
        }
    }

    static let framesPerSecond = 24

    private var isOnce: Bool { [.jump, .attack, .peck, .pop].contains(self) }

    private func length(for kind: SkeletonKind) -> Int {
        switch self {
        case .idle: kind == .person ? 48 : 60
        case .walk: kind == .animal ? 28 : 24
        case .run: kind == .animal ? 14 : 16
        case .jump: kind == .person ? 32 : 28
        case .wave: 48
        case .attack: 26
        case .fly: 14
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
        guard !skeleton.isEmpty else { return nil }
        // Whatever stands differently is set upright first, and its motion is turned back in the end.
        let turn = skeleton.facing.turn, isUpright = skeleton.facing == .front
        var skeleton = skeleton, places = meshes.flatMap { $0.vertices.map(\.position) }
        if !isUpright {
            skeleton.transform(by: simd_float4x4(turn.inverse))
            places = places.map(turn.inverse.act)
        }
        var puppet = Puppet(skeleton: skeleton, places: places)
        let kind = puppet.skeleton.kind
        guard Motion.all(for: kind).contains(self) else { return nil }
        let count = length(for: kind)
        var poses: [Int: [Pose]] = [:]
        for frame in 0...count {
            puppet.rest()
            pose(&puppet, kind: kind, frame: Float(frame), phase: Float(frame) / Float(count))
            for bone in skeleton.bones { poses[bone.id, default: []].append(puppet.poses[bone.id] ?? .rest) }
        }
        var clip = Clip(name: name, frameCount: count, framesPerSecond: Self.framesPerSecond, loops: !isOnce)
        for bone in skeleton.bones {
            let all = poses[bone.id]!
            guard !all.allSatisfy({ $0.matches(.rest) }) else { continue }
            // Fast motion hides more than slow motion does.
            let isFast = isOnce || count < 20
            let finder = KeyFinder(
                poses: all, loops: clip.loops, step: isOnce ? 1 : 2, turn: isFast ? 4.5 : 2.2, distance: puppet.height * (isFast ? 0.012 : 0.005))
            clip.updateTrack(.bone(bone.id)) { track in finder.keys().forEach { track.setKey($0) } }
        }
        if !isUpright { clip.transform(by: simd_float4x4(turn)) }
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
        case (.animal, .idle): puppet.animalIdle(phase)
        case (.animal, .walk): puppet.animalWalk(phase)
        case (.animal, .run): puppet.animalRun(phase)
        case (.animal, .jump): puppet.animalJump(frame)
        case (.animal, .attack): puppet.animalAttack(frame)
        case (.bird, .idle): puppet.birdIdle(phase)
        case (.bird, .walk): puppet.birdWalk(phase)
        case (.bird, .fly): puppet.birdFly(phase)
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

    private var end: Int { poses.count - 1 }

    func keys() -> [Keyframe] {
        var track = Track(target: .bone(0))
        track.setKey(Keyframe(frame: 0, pose: poses[0]))
        if !loops { track.setKey(Keyframe(frame: end, pose: poses[end])) }
        while let frame = missing(in: track) {
            track.setKey(Keyframe(frame: frame, pose: poses[frame]))
            refine(&track)
        }
        // A key that was needed early on may have become useless.
        for key in inner(track) {
            var fewer = track
            fewer.removeKey(at: key.frame)
            refine(&fewer)
            if excess(fewer) <= excess(track) + 1e-3 { track = fewer }
        }
        return track.keys
    }

    /// The free frame closest to where the motion is the furthest off. The very worst place may lie between two keys, and then the
    /// next one has its turn.
    private func missing(in track: Track) -> Int? {
        let free = stride(from: 0, to: loops ? end : end + 1, by: step).filter { track.key(at: $0) == nil }
        for (frame, _) in errors(track).filter({ $0.error > 1 }).sorted(by: { $0.error > $1.error }) {
            if let place = free.min(by: { abs($0 - frame) < abs($1 - frame) }), abs(place - frame) <= step { return place }
        }
        return nil
    }

    private func excess(_ track: Track) -> Float { errors(track).reduce(0) { $0 + max($1.error - 1, 0) } }

    private func inner(_ track: Track) -> [Keyframe] { track.keys.filter { $0.frame != 0 && (loops || $0.frame != end) } }

    /// Moves every key to the frame next to it if that describes the motion better.
    private func refine(_ track: inout Track) {
        var least = worst(track)
        for key in inner(track) {
            for frame in [key.frame - step, key.frame + step] where frame > 0 && frame < end && track.key(at: frame) == nil {
                var moved = track
                moved.removeKey(at: key.frame)
                moved.setKey(Keyframe(frame: frame, pose: poses[frame]))
                let error = worst(moved)
                if error < least * 0.98 {
                    (track, least) = (moved, error)
                    break
                }
            }
        }
    }

    private func worst(_ track: Track) -> Float { errors(track).map(\.error).max() ?? 0 }

    /// How far the keys are from the motion at every frame. An error of 1 can just be accepted.
    private func errors(_ track: Track) -> [(frame: Int, error: Float)] {
        (0...end).map { frame in
            let pose = track.pose(at: Double(frame), loop: loops ? end : nil), wanted = poses[frame]
            let angle = 2 * acos(min(abs(dot(pose.rotation.vector, wanted.rotation.vector)), 1)) * 180 / .pi
            return (frame, max(angle / turn, simd_distance(pose.translation, wanted.translation) / distance, simd_distance(pose.scale, wanted.scale) / 0.02))
        }
    }
}
