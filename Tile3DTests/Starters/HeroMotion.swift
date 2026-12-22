import Foundation
import simd
@testable import Tile3D

/// What the hero can do. Every clip is acted out frame by frame, and then only the keys that matter are kept.
struct HeroMotion {
    private let skeleton: Skeleton
    private let puppet: Puppet
    private static let speed = 24

    init(_ skeleton: Skeleton, places: [SIMD3<Float>]) {
        self.skeleton = skeleton
        puppet = Puppet(skeleton: skeleton, places: places)
    }

    func clips() -> [Clip] {
        [
            clip("Idle", frames: 72, wind: 0.9, blinks: [31, 58], idle),
            clip("Walk", frames: 24, wind: 2.2, blinks: [15], walk),
            clip("Run", frames: 16, wind: 5.5, run),
            clip("Jump", frames: 34, loops: false, jump),
            clip("Strike", frames: 32, loops: false, strike)
        ]
    }

    // MARK: Acting

    /// The body with everything that a plain puppet does not know: hands, and arms that turn around themselves.
    private struct Actor {
        var body: Puppet

        /// Angles in degrees, starting from an arm that hangs down: forward, out to the side, turned inward, and bent at the
        /// elbow. `wrist` lifts what the hand holds, and `roll` turns it around itself.
        mutating func arm(isLeft: Bool, forward: Float = 0, out: Float = 5, inward: Float = 0, bend: Float = 0, wrist: Float = 0, roll: Float = 0) {
            guard let upper = body.skeleton.bone(.upperArm, isLeft: isLeft), let lower = body.skeleton.children(of: upper.id).first,
                  let hand = body.skeleton.children(of: lower.id).first else { return }
            let side: Float = isLeft ? 1 : -1
            func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }
            // Away from the body first, so that a raised arm does not end up in the head.
            body.set(upper, turn(-forward, .right) * turn(out * side, .forward) * turn(-inward * side, .up))
            body.set(lower, turn(-bend, .right))
            body.set(hand, turn(-wrist, .right) * turn(roll, .forward))
        }
    }

    private func clip(_ name: String, frames: Int, loops: Bool = true, wind: Float = 0, blinks: [Int] = [], _ act: (inout Actor, Float) -> Void) -> Clip {
        var poses = (0...frames).map { frame in
            var actor = Actor(body: puppet)
            act(&actor, Float(frame))
            return actor.body.poses
        }
        for (frame, scarf) in drape(poses, loops: loops, wind: wind).enumerated() { poses[frame].merge(scarf) { $1 } }
        var clip = Clip(name: name, frameCount: frames, framesPerSecond: Self.speed, loops: loops)
        clip.id = UUID(named: "hero \(name)")
        for bone in skeleton.bones {
            let all = poses.map { $0[bone.id] ?? .rest }
            guard all.contains(where: { !$0.matches(.rest) }) else { continue }
            // Cloth may be a little off, but feet belong on the ground.
            let isLeg = [.hips, .thigh, .shin, .foot].contains(bone.role)
            let finder = KeyFinder(
                poses: all, loops: loops, step: loops && frames > 20 && !isLeg ? 2 : 1, turn: isLeg ? 0.5 : bone.role == .link ? 5 : 2.2,
                distance: (isLeg ? 0.06 : 0.15) / 16)
            clip.updateTrack(.bone(bone.id)) { track in finder.keys().forEach { track.setKey($0) } }
        }
        blink(&clip, at: blinks)
        return clip
    }

    /// The closed eyes come out for a moment, without any way in between.
    private func blink(_ clip: inout Clip, at frames: [Int]) {
        guard !frames.isEmpty, let lids = skeleton.bones.first(where: { $0.name == "Eyelids" }) else { return }
        clip.updateTrack(.bone(lids.id)) { track in
            track.setKey(Keyframe(frame: 0, pose: .rest, easing: .hold))
            for frame in frames {
                track.setKey(Keyframe(frame: frame, pose: Pose(translation: .forward * 1.1 / 16), easing: .hold))
                track.setKey(Keyframe(frame: frame + 3, pose: .rest, easing: .hold))
            }
        }
    }

    // MARK: Cloth

    /// Lets the ends of the scarf hang, swing and fly after the chest like chains of small weights.
    private func drape(_ poses: [[Int: Pose]], loops: Bool, wind: Float) -> [[Int: Pose]] {
        let ends = ["L", "R"].map { side in skeleton.bones.filter { $0.role == .link && $0.name.hasSuffix(".\(side)") } }
        guard let chest = skeleton.bone(.spine), let place = skeleton.index(of: chest.id) else { return [] }
        let bodies = poses.map { pose in skeleton.skinMatrices { pose[$0] ?? .rest }[place] }
        let rest = ends.map { bones in [bones[0].head] + bones.map(\.tail) }
        var points = rest.map { $0.map(bodies[0].transform(point:)) }, last = points, result = [[Int: Pose]](repeating: [:], count: poses.count)
        let steps = 10, time = 1 / Float(Self.speed * steps)

        // A loop runs a few rounds first, until the cloth does the same in every round.
        for round in 0..<(loops ? 5 : 2) {
            // Something that happens once begins at rest.
            for frame in 0..<(!loops && round == 0 ? 40 : poses.count) {
                let isWaiting = !loops && round == 0
                for step in 1...steps where frame > 0 || step == steps {
                    let share = Float(step) / Float(steps)
                    let body = isWaiting ? bodies[0] : frame == 0 ? bodies[0] : Self.mix(bodies[frame - 1], bodies[frame], share)
                    let gust = 1 + 0.25 * sin(Float(frame) / Float(poses.count - 1) * 4 * .pi)
                    for end in points.indices {
                        for index in 1..<points[end].count {
                            let now = points[end][index], speed = (now - last[end][index]) / time
                            let air = SIMD3<Float>(0, 0, -wind * gust) - speed
                            last[end][index] = now
                            points[end][index] = now + (speed + (SIMD3(0, -26, 0) + air * 5) * time) * time
                        }
                        points[end][0] = body.transform(point: rest[end][0])
                        for _ in 0..<6 {
                            for index in 1..<points[end].count {
                                // The back is in the way.
                                var inside = body.inverse.transform(point: points[end][index])
                                inside.z = min(inside.z, rest[end][index].z)
                                inside.x = simd_clamp(inside.x, rest[end][index].x - 0.1, rest[end][index].x + 0.1)
                                points[end][index] = body.transform(point: inside)
                                let before = index == 1 ? body.transform(direction: -.up) : simd_normalize(points[end][index - 1] - points[end][index - 2])
                                let way = Self.bent(points[end][index] - points[end][index - 1], from: before, atMost: index == 1 ? 95 : 48)
                                points[end][index] = points[end][index - 1] + way * simd_distance(rest[end][index], rest[end][index - 1])
                            }
                        }
                    }
                }
                guard !isWaiting else { continue }
                for (end, bones) in ends.enumerated() {
                    var parent = simd_quatf(simd_float3x3(bodies[frame].columns.0.xyz, bodies[frame].columns.1.xyz, bodies[frame].columns.2.xyz))
                    for (index, bone) in bones.enumerated() {
                        let way = simd_normalize(points[end][index + 1] - points[end][index])
                        let turn = simd_quatf(from: -.up, to: parent.inverse.act(way))
                        result[frame][bone.id] = Pose(rotation: turn)
                        parent = parent * turn
                    }
                }
            }
        }
        if loops { result[result.count - 1] = result[0] }
        return result
    }

    /// A direction that is not too far away from another one. Angles are in degrees.
    private static func bent(_ way: SIMD3<Float>, from before: SIMD3<Float>, atMost limit: Float) -> SIMD3<Float> {
        let way = way.normalizedOrZero, most = limit * .pi / 180
        guard dot(way, before) < cos(most) else { return way }
        return before * cos(most) + (way - before * dot(way, before)).normalizedOrZero * sin(most)
    }

    private static func mix(_ a: simd_float4x4, _ b: simd_float4x4, _ t: Float) -> simd_float4x4 { a * (1 - t) + b * t }

    // MARK: Clips

    /// Goes from 0 to 1 and back once per round, `late` by a part of it.
    private func breath(_ phase: Float, late: Float = 0) -> Float { 0.5 - 0.5 * cos((phase - late) * 2 * .pi) }
    private func wave(_ phase: Float) -> Float { sin(phase * 2 * .pi) }

    private func leg(_ actor: Actor, isLeft: Bool) -> Puppet.Leg { actor.body.legs.first { $0.isLeft == isLeft }! }

    /// Ready for anything, with the weight on the back foot.
    private func idle(_ actor: inout Actor, _ frame: Float) {
        let phase = frame / 72, slow = wave(phase)
        actor.body.body(left: 0.02 * slow, up: -0.05 - 0.02 * breath(phase), turn: -16, tilt: 1.2 * slow)
        actor.body.turn(.spine, lean: 3 - 2.5 * breath(phase, late: 0.06), turn: -4 + 1.5 * slow, tilt: -1.5 * slow)
        actor.body.turn(.head, lean: -2 + 2.5 * breath(phase, late: 0.14), turn: 20 + 5 * wave(phase - 0.1), tilt: 2.5 * wave(phase - 0.12))
        actor.arm(isLeft: true, forward: 4 + 3 * breath(phase, late: 0.1), out: 17, inward: 24, bend: 48 + 4 * breath(phase, late: 0.16))
        actor.arm(isLeft: false, forward: -10 - 3 * breath(phase, late: 0.1), out: 15, bend: 58 + 5 * breath(phase, late: 0.18), wrist: -4 + 4 * breath(phase, late: 0.24))
        actor.body.step(leg(actor, isLeft: true), forward: 0.12, side: 0.03)
        actor.body.step(leg(actor, isLeft: false), forward: -0.12, side: -0.03)
    }

    /// The hips lead over the standing leg, and the shoulders turn against them.
    private func walk(_ actor: inout Actor, _ frame: Float) {
        let phase = frame / 24, beat = cos((phase - 0.3) * 4 * .pi), side = wave(phase), swing = cos((phase - 0.03) * 2 * .pi)
        actor.body.body(left: 0.035 * side, up: 0.02 * (beat - 1), lean: 2, turn: -7 * swing, tilt: -2.5 * side)
        actor.body.turn(.spine, lean: 3 + 1.6 * cos((phase - 0.12) * 4 * .pi), turn: 13 * swing, tilt: 4 * wave(phase - 0.04))
        actor.body.turn(.head, lean: -4 + 2.4 * cos((phase - 0.17) * 4 * .pi), turn: -6.5 * cos((phase - 0.05) * 2 * .pi), tilt: -1.8 * wave(phase - 0.09))
        actor.arm(isLeft: true, forward: -20 * swing + 2, out: 11, inward: 10, bend: 30 + 8 * breath(phase, late: 0.1))
        actor.arm(isLeft: false, forward: 16 * swing - 6, out: 13, inward: -6, bend: 40 - 8 * breath(phase, late: 0.1), wrist: 4 * wave(2 * phase - 0.2))
        stride(&actor, phase, length: 0.25, lift: 0.1, ground: 0.56, push: 26)
    }

    /// Moves both feet, half a round apart, and lowers the body until those on the ground can reach it.
    private func stride(_ actor: inout Actor, _ phase: Float, length: Float, lift: Float, ground: Float, push: Float, hop: Float = 0) {
        let steps = actor.body.legs.map { leg in (leg: leg, place: step(phase + (leg.isLeft ? 0 : 0.5), length: length, lift: lift, ground: ground, push: push)) }
        actor.body.settle(steps.filter { $0.place.lift == 0 }.map { ($0.leg, $0.place.forward) })
        for (leg, place) in steps { actor.body.step(leg, forward: place.forward, lift: place.lift + (place.lift > 0 ? max(hop, 0) : 0), toes: place.toes) }
    }

    /// The path of a foot. It lands on its heel at 0, keeps its pace on the ground, and leaves with its toes.
    private func step(_ phase: Float, length: Float, lift: Float, ground: Float, push: Float) -> (forward: Float, lift: Float, toes: Float) {
        let phase = phase - phase.rounded(.down)
        if phase < ground {
            let t = phase / ground
            return (length * (1 - 2 * t), 0, Course((0, -10), (0.2, 0), (0.62, 0), (1, push))[t])
        }
        let t = (phase - ground) / (1 - ground)
        return (
            -length + 2 * length * t * t * (3 - 2 * t), lift * max(Course((0, 0), (0.4, 1), (1, 0))[t], 1e-4),
            Course((0, push), (0.25, push * 1.2), (0.75, -5), (1, -10))[t])
    }

    /// Leans into the wind, with the shield in front and the blade up.
    private func run(_ actor: inout Actor, _ frame: Float) {
        let phase = frame / 16, beat = cos((phase - 0.2) * 4 * .pi), side = wave(phase), swing = cos((phase - 0.04) * 2 * .pi)
        actor.body.body(left: 0.02 * side, up: 0.075 * beat - 0.05, lean: 8, turn: -10 * swing, tilt: -3 * side)
        actor.body.turn(.spine, lean: 8 - 3 * beat, turn: 20 * swing, tilt: 3 * wave(phase - 0.06))
        actor.body.turn(.head, lean: -11 + 4 * cos((phase - 0.3) * 4 * .pi), turn: -11 * swing, tilt: -3 * wave(phase - 0.08))
        actor.arm(isLeft: true, forward: -24 * swing + 14, out: 14, inward: 24, bend: 72)
        actor.arm(isLeft: false, forward: 24 * swing - 14, out: 14, inward: -12, bend: 70, wrist: -4 + 7 * wave(2 * phase - 0.1))
        stride(&actor, phase, length: 0.33, lift: 0.13, ground: 0.4, push: 34, hop: 0.075 * beat)
    }

    /// Gathers, leaps with the blade held high, and catches the weight with bent knees.
    private func jump(_ actor: inout Actor, _ frame: Float) {
        let crouch = Course((0, 0), (7, 1), (9, 0.92), (11.5, -0.06), (21, 0), (24, 0.95), (34, 0))[frame]
        let air = min(max((frame - 11) / 10, 0), 1), rise = 4 * air * (1 - air) * 0.85, isInAir = frame > 11 && frame < 21
        actor.body.body(forward: -0.03 * max(crouch, 0), up: rise - 0.14 * max(crouch, 0), lean: 10 * max(crouch, 0))
        actor.body.turn(.spine, lean: Course((0, 0), (7, 20), (9, 17), (12, -9), (16, 5), (21, -2), (24.5, 19), (30, -2), (34, 0))[frame])
        actor.body.turn(.head, lean: Course((0, 0), (6, -17), (9, -20), (13, -11), (17, 10), (21, 6), (25, -12), (30, 3), (34, 0))[frame])
        actor.arm(
            isLeft: true, forward: Course((0, 0), (7, -34), (9, -30), (13, 62), (17, 50), (21, 40), (25, 4), (30, 6), (34, 0))[frame],
            out: Course((0, 0), (7, 16), (13, 22), (18, 34), (22, 34), (26, 20), (34, 0))[frame],
            inward: Course((0, 0), (9, 0), (14, 26), (21, 20), (27, 8), (34, 0))[frame],
            bend: Course((0, 0), (7, 34), (13, 48), (17, 62), (22, 48), (26, 30), (34, 0))[frame])
        actor.arm(
            isLeft: false, forward: Course((0, 0), (7, -38), (9, -34), (13, 96), (17, 104), (21, 74), (25, 4), (29, -4), (34, 0))[frame],
            out: Course((0, 0), (7, 18), (13, 30), (18, 34), (22, 30), (26, 20), (34, 0))[frame],
            inward: Course((0, 0), (9, 0), (13, -26), (18, -34), (23, -30), (28, -10), (34, 0))[frame],
            bend: Course((0, 0), (7, 58), (10, 52), (14, 18), (18, 26), (22, 40), (26, 46), (30, 26), (34, 0))[frame],
            wrist: Course((0, 0), (8, 14), (12, -20), (16, 4), (21, 6), (25, 10), (34, 0))[frame])
        for leg in actor.body.legs {
            if isInAir {
                let length = Course((11, 0.99), (12.5, 0.98), (16, 0.76), (21, 0.97))[frame]
                actor.body.hang(leg, length: length, forward: Course((11, -0.05), (16, leg.isLeft ? 0.4 : 0.1), (21, 0.04))[frame], toes: Course((11, 42), (15, 24), (20, -8), (21, 0))[frame])
            } else {
                actor.body.step(leg, toes: Course((0, 0), (9, 0), (11, 34), (12, 34), (20.9, -6), (22, 0), (34, 0))[frame])
            }
        }
    }

    /// Winds up over the right shoulder, steps in and cuts down to the left. The hand leads and the blade follows.
    private func strike(_ actor: inout Actor, _ frame: Float) {
        let turning = Course((0, 0), (3, 4), (9, -40), (12, -42), (15, 34), (18, 38), (23, 30), (32, 0))[frame]
        let weight = Course((0, 0), (9, -0.09), (12, -0.10), (15, 0.17), (20, 0.18), (32, 0))[frame]
        actor.body.body(forward: weight, up: Course((0, 0), (9, -0.04), (12, -0.02), (15, -0.12), (20, -0.13), (32, 0))[frame], turn: turning * 0.45)
        actor.body.turn(.spine, lean: Course((0, 0), (9, -9), (12, -11), (15, 19), (19, 17), (32, 0))[frame], turn: turning * 0.65,
                        tilt: Course((0, 0), (10, 7), (15, -7), (20, -5), (32, 0))[frame])
        actor.body.turn(.head, lean: Course((0, 0), (10, 4), (15, -9), (20, -8), (32, 0))[frame], turn: -turning * 0.85)
        actor.arm(
            isLeft: false, forward: Course((0, 0), (3, -8), (9, 98), (12, 103), (13.8, 84), (15.6, 50), (19, 46), (26, 24), (32, 0))[frame],
            out: Course((0, 0), (9, 40), (12, 40), (14, 28), (16, 6), (22, 6), (32, 0))[frame],
            inward: Course((0, 0), (9, -34), (12, -38), (13.8, -26), (16, 30), (20, 34), (26, 12), (32, 0))[frame],
            bend: Course((0, 0), (4, 20), (9.5, 66), (12, 72), (13.8, 30), (15.4, 8), (18, 6), (24, 16), (32, 0))[frame],
            wrist: Course((0, 0), (9, 4), (12.5, 14), (13.8, 6), (16.5, -34), (20, -30), (32, 0))[frame])
        actor.arm(
            isLeft: true, forward: Course((0, 0), (9, 46), (12, 48), (15.5, -28), (20, -24), (32, 0))[frame],
            out: Course((0, 0), (9, 16), (15, 30), (20, 28), (32, 0))[frame],
            inward: Course((0, 0), (9, 34), (12, 34), (16, 0), (32, 0))[frame],
            bend: Course((0, 0), (9, 56), (12, 58), (16, 34), (21, 30), (32, 0))[frame])
        // The left foot steps into the cut and back again. The right one pushes on its toes.
        actor.body.step(
            leg(actor, isLeft: true), forward: Course((0, 0), (9, 0), (13.5, 0.34), (22, 0.34), (29, 0), (32, 0))[frame],
            lift: Course((0, 0), (9, 0), (11.5, 0.12), (13.5, 0), (22, 0), (25.5, 0.07), (29, 0))[frame])
        actor.body.step(leg(actor, isLeft: false), forward: Course((0, 0), (32, 0))[frame], toes: Course((12, 0), (15.5, 24), (21, 22), (28, 0))[frame])
    }
}
