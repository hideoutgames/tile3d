import Foundation
import simd

nonisolated extension Puppet {
    private var isStiff: Bool { legs.first?.isStiff ?? false }
    private func leg(isLeft: Bool) -> Leg? { legs.first { $0.isLeft == isLeft } }

    /// Lets both feet walk, with the left one touching the ground at 0, and brings the body to the right height.
    mutating func walk(_ phase: Float, _ stride: Stride) {
        let steps = legs.map { (leg: $0, to: stride.step(phase + ($0.isLeft ? 0 : 0.5))) }
        settle(steps)
        for (leg, place) in steps { step(leg, to: place) }
        guard waddles else { return }
        stand(on: steps)
        for (leg, place) in steps { clear(leg, by: min(place.lift * 0.35, height * 0.015)) }
    }

    mutating func personIdle(_ phase: Float) {
        let breath = 0.5 - 0.5 * swing(phase), late = 0.5 - 0.5 * swing(phase - 0.08)
        // Only the upper body breathes. The legs stand still.
        turn(.spine, lean: 1.6 - 2.8 * late, tilt: 1.1 * wave(phase), up: -height * 0.012 * breath)
        turn(.head, lean: -1.5 + 3.2 * (0.5 - 0.5 * swing(phase - 0.16)), turn: 4 * wave(phase - 0.08), tilt: 1.8 * wave(phase - 0.14))
        for isLeft in [true, false] {
            arm(isLeft: isLeft, swing: 2 + 3 * (0.5 - 0.5 * swing(phase - 0.14)), out: 5 + 3 * late, bend: 9 + 4 * (0.5 - 0.5 * swing(phase - 0.2)))
        }
    }

    mutating func personWalk(_ phase: Float) {
        let stubby = min(max(0.55 - reach / height, 0), 0.4) / 0.4
        let beat = swing(2 * (phase - 0.32)), side = wave(phase)
        // Weight goes over the standing leg. The hips lead, and the shoulders turn against them.
        body(
            left: height * (waddles ? 0.02 : 0.014) * side, up: reach * 0.03 * (beat - 1), lean: 2, turn: -7 * swing(phase),
            tilt: waddles ? (4 + 5 * stubby) * side : -3 * side)
        turn(.spine, lean: 3 + 1.6 * swing(2 * (phase - 0.12)), turn: 15 * swing(phase - 0.03), tilt: waddles ? -2 * side : 4.5 * wave(phase - 0.04))
        turn(.head, lean: -4 + 2.4 * swing(2 * (phase - 0.17)), turn: -8 * swing(phase - 0.05), tilt: (waddles ? -3 : -1.5) * wave(phase - 0.09))
        for isLeft in [true, false] {
            let own = isLeft ? phase : phase + 0.5
            arm(isLeft: isLeft, swing: -33 * swing(own - 0.04), out: 6 + 2 * stubby, bend: 14 + 20 * (0.5 - 0.5 * swing(own - 0.1)))
        }
        walk(phase, Stride(length: reach * (waddles ? 0.52 : 0.46), lift: reach * 0.16, ground: 0.54))
    }

    mutating func personRun(_ phase: Float) {
        let beat = swing(2 * (phase - 0.42)), side = wave(phase)
        let hop = waddles ? reach * 0.16 + height * 0.02 : reach * 0.1 + height * 0.012
        body(
            left: height * 0.01 * side, up: hop * beat - reach * (waddles ? 0 : 0.07), lean: 9, turn: -11 * swing(phase - 0.04),
            tilt: waddles ? 5 * side : -4 * side)
        turn(.spine, lean: 9 - 3 * beat, turn: 24 * swing(phase - 0.05), tilt: 3 * wave(phase - 0.06))
        turn(.head, lean: -13 + 4 * swing(2 * (phase - 0.5)), turn: -14 * swing(phase - 0.07), tilt: -3 * wave(phase - 0.08))
        for isLeft in [true, false] {
            let own = isLeft ? phase : phase + 0.5
            arm(isLeft: isLeft, swing: -6 - 56 * swing(own - 0.03), out: 8, bend: 78 + 22 * (0.5 - 0.5 * swing(own - 0.09)))
        }
        let hasFeet = legs.contains { $0.foot != nil }
        let stride = Stride(
            length: reach * (waddles ? 0.8 : hasFeet ? 0.56 : 0.48), lift: reach * 0.42, ground: 0.36, heel: -8, push: 46, back: reach * (hasFeet ? 0.14 : 0.04))
        guard waddles else {
            let flight = stride.flight(phase), leap = hop * 4 * flight * (1 - flight)
            let steps = legs.map { (leg: $0, to: stride.step(phase + ($0.isLeft ? 0 : 0.5), leap: leap)) }
            settle(steps)
            for (leg, place) in steps { plant(leg, at: place) }
            return
        }
        for leg in legs { step(leg, forward: stride.length * swing(phase + (leg.isLeft ? 0 : 0.5) - 0.04)) }
        stand(on: legs, lift: hop * max(beat, 0) * 1.3)
    }

    /// Down, up and down again. The arms throw the body into the air and catch it.
    mutating func personJump(_ frame: Float) {
        let top = height * 0.2 + reach * 0.55
        let crouch = Course((0, 0), (7, 1), (9, 0.92), (11.5, -0.08), (21, 0), (24, 0.95), (32, 0))[frame]
        let air = min(max((frame - 11) / 10, 0), 1), rise = 4 * air * (1 - air) * top
        let isInAir = frame > 11 && frame < 21
        body(forward: reach * -0.05 * max(crouch, 0), up: rise - reach * (waddles ? 0 : 0.36) * max(crouch, 0), lean: 13 * max(crouch, 0))
        if waddles { stretch(1 - 0.16 * crouch + 0.1 * Course((9, 0), (12, 1), (16, 0), (20, 0.5), (21.5, 0), (32, 0))[frame]) }
        turn(.spine, lean: Course((0, 0), (7, 24), (9, 20), (12, -10), (16, 6), (21, -2), (24.5, 22), (29, -3), (32, 0))[frame])
        turn(.head, lean: Course((0, 0), (6, -20), (9, -24), (13, -12), (17, 14), (21, 8), (25, -14), (29, 4), (32, 0))[frame])
        let throwing = Course((0, 0), (7, -58), (9, -52), (12.5, 158), (16, 128), (20.5, 95), (24.5, -26), (28.5, 9), (32, 0))[frame]
        let out = Course((0, 5), (7, 12), (12, 10), (16, 34), (20.5, 42), (25, 14), (32, 5))[frame]
        for isLeft in [true, false] {
            arm(isLeft: isLeft, swing: throwing, out: out, bend: Course((0, 9), (7, 26), (12, 6), (17, 26), (22, 34), (26, 22), (32, 9))[frame])
        }
        for leg in legs {
            if isInAir {
                let tuck = Course((11, 0.99), (12.5, 0.98), (16, 0.72), (21, 0.97))[frame]
                hang(leg, length: tuck, forward: Course((11, -0.05), (16, leg.isLeft ? 0.42 : 0.12), (21, 0.04))[frame], toes: Course((11, 42), (15, 24), (20, -8), (21, 0))[frame])
            } else {
                step(leg, toes: Course((0, 0), (9, 0), (11, 34), (12, 34), (20.9, -6), (22, 0), (32, 0))[frame])
            }
        }
        if waddles { stand(on: legs, lift: rise) }
    }

    /// Raises the left arm, which the viewer sees better, and waves with a loose hand.
    mutating func personWave(_ frame: Float) {
        let up = Course((0, 0), (3, -0.06), (11, 1), (38, 1), (47, 0), (48, 0))[frame]
        let shaking = Course((0, 0), (8, 0), (12, 1), (34, 1), (39, 0), (48, 0))[frame]
        let beat = sin((frame - 10) / 8 * 2 * .pi), late = sin((frame - 11.4) / 8 * 2 * .pi)
        turn(.spine, lean: -2 * up, turn: 8 * up, tilt: -7 * up - 1.4 * shaking * late, up: -height * 0.006 * shaking * (1 + late))
        turn(.head, lean: -3 * up, turn: -4 * up, tilt: 13 * up - 2.5 * shaking * late)
        // A big head would hide the hand, so the arm stays below it and comes to the front.
        let bends = skeleton.bone(.forearm, isLeft: true) != nil, usual: Float = bends ? 118 : 148, high = usual + (84 - usual) * cover
        let lift = Course((0, 5), (3, 1), (11, high), (38, high), (47, 5), (48, 5))[frame]
        arm(
            isLeft: true, swing: 8 * up, out: lift + shaking * (bends ? 5 : 17) * beat, ahead: 48 * cover * up, bend: 9 * (1 - up),
            twist: 30 * up + 27 * shaking * late)
        arm(isLeft: false, swing: -5 * up, out: 5 + 7 * up, bend: 9 + 9 * up)
    }

    /// Swings something down from above: a long look back, a very short strike, and time to recover.
    mutating func personAttack(_ frame: Float) {
        let turning = Course((0, 0), (7, -34), (9, -36), (12, 30), (16, 32), (26, 0))[frame]
        let push = Course((0, 0), (7, -0.16), (9, -0.16), (12, 0.3), (16, 0.3), (25, 0))[frame]
        body(forward: reach * push, up: -reach * (waddles ? 0 : 1) * Course((0, 0), (7, 0.06), (9, 0.05), (12, 0.17), (16, 0.17), (26, 0))[frame], turn: turning * 0.4)
        turn(.spine, lean: Course((0, 0), (7, -13), (9, -14), (11.7, 27), (16, 24), (26, 0))[frame], turn: turning * 0.7, tilt: Course((0, 0), (8, 6), (12, -5), (26, 0))[frame])
        turn(.head, lean: Course((0, 0), (8, 7), (12, -12), (17, -10), (26, 0))[frame], turn: -turning * 0.9)
        arm(
            isLeft: false, swing: Course((0, 0), (7.5, 176), (9, 184), (11.6, 28), (13.5, -4), (16.5, -2), (26, 0))[frame],
            out: Course((0, 5), (7, 16), (12, -10), (16, -8), (26, 5))[frame], bend: Course((0, 9), (8, 74), (9.5, 70), (11.8, 4), (16, 10), (26, 9))[frame])
        arm(
            isLeft: true, swing: Course((0, 0), (8, 46), (9.5, 44), (12.5, -38), (17, -32), (26, 0))[frame],
            out: Course((0, 5), (8, 22), (13, 18), (26, 5))[frame], bend: Course((0, 9), (8, 40), (13, 48), (26, 9))[frame])
        // The left foot steps into the strike and back again.
        let way = Course((0, 0), (7.5, 0), (11, 0.5), (18, 0.5), (24, 0))[frame], lift = Course((0, 0), (7.5, 0), (9.3, 0.14), (11, 0), (18, 0), (21, 0.08), (24, 0))[frame]
        let toes = Course((9, 0), (12, 22), (17, 20), (23, 0))[frame], steps = legs.map { (leg: $0, to: $0.isLeft ? Footstep(forward: reach * way, lift: reach * lift) : Footstep(toes: toes)) }
        guard !waddles else { return plant(steps) }
        for (leg, place) in steps { step(leg, to: place) }
    }

    /// Blocks that turn against each other come apart on one side. The upper one goes down until nobody can see through.
    private mutating func bend(lean: Float, turn: Float, tilt: Float) {
        let size = size(of: skeleton.bone(.spine)) ?? .zero
        self.turn(.spine, lean: lean, turn: turn, tilt: tilt, up: -0.5 * (size.z * abs(sin(lean * .pi / 180)) + size.x * abs(sin(tilt * .pi / 180))))
    }

    /// A blow from the front throws the chest back. Head and arms are late, and one foot steps behind to catch the body.
    mutating func personHurt(_ frame: Float) {
        let blow = Course((0, 0), (3, 1), (6, 0.85), (11.5, 0.05), (15, -0.12), (22, 0))[frame]
        body(
            forward: -reach * 0.17 * Course((0, 0), (5, 1), (9, 0.95), (16, 0.1), (22, 0))[frame],
            up: -reach * (waddles ? 0.06 : isStiff ? 0 : 0.12) * Course((0, 0), (3, 0.2), (7.5, 1), (13, 0.4), (22, 0))[frame], lean: -8 * blow, turn: -9 * blow)
        bend(lean: -27 * blow, turn: -15 * Course((0, 0), (4, 1), (8, 0.7), (14, -0.1), (22, 0))[frame], tilt: 6 * blow)
        turn(.head, lean: Course((0, 0), (2, 19), (5, -17), (9, 13), (14, -4), (22, 0))[frame], turn: 12 * blow, tilt: Course((0, 0), (4, -12), (10, 5), (22, 0))[frame])
        for isLeft in [true, false] {
            let share: Float = isLeft ? 1 : 0.72
            arm(
                isLeft: isLeft, swing: share * Course((0, 0), (1.5, -8), (5, 74), (8, 52), (13, -10), (22, 0))[frame],
                out: Course((0, 5), (4.5, 40), (8, 30), (14, 7), (22, 5))[frame] * (isLeft ? 1 : 1.15), bend: Course((0, 9), (4, 14), (7.5, 58), (13, 24), (22, 9))[frame])
        }
        let way = Course((0, 0), (1.5, 0), (5.5, -0.42), (11.5, -0.42), (18, 0), (22, 0))[frame], lift = Course((1.5, 0), (3.5, 0.13), (5.5, 0), (11.5, 0), (15, 0.09), (18, 0))[frame]
        plant(legs.map { leg in
            leg.isLeft ? (leg, Footstep()) : (leg, Footstep(forward: reach * way, lift: reach * lift, toes: Course((1.5, 0), (3.5, 16), (5.5, 12), (9, 0), (12, 0), (15, 14), (18, 0))[frame]))
        })
    }

    // MARK: Falling

    /// Lies on its back with the body at an angle. The head keeps lying flat, so a large one is a pillow.
    private mutating func lie(_ angle: Float) {
        body(lean: angle)
        turn(.head, lean: -90 - angle)
        raise(-gap(below: core.union(part(skeleton.bone(.head)))))
    }

    /// The legs give way, the body sits down hard and rolls onto its back. In the end everything lies on the ground.
    mutating func personFall(_ frame: Float) {
        let core = core, head = part(skeleton.bone(.head))
        // Somebody with a large head lies with the shoulders a little higher, until the hips touch the ground as well.
        let angle = limit("lie") { puppet in
            puppet.lie(-90)
            guard puppet.gap(below: core) > puppet.height * 0.004 else { return -90 }
            var low: Float = -90, high: Float = -50
            for _ in 0..<12 {
                let middle = (low + high) / 2
                puppet.lie(middle)
                if puppet.gap(below: core) > puppet.height * 0.002 { low = middle } else { high = middle }
            }
            return high
        }
        // A small head goes back until it touches the ground.
        let rest = limit("pillow") { puppet in
            puppet.lie(angle)
            return puppet.skeleton.bone(.head).map { bone in puppet.lower(head, from: -90 - angle, to: -130 - angle) { $0.turn(bone, lean: $1) } } ?? 0
        }
        let lean = Course((0, 0), (2.5, -5), (9, 11), (13, 0), (16.5, -30), (20.5, angle), (22.5, angle + 6), (25, angle), (36, angle))[frame]
        body(forward: -reach * Course((0, 0), (3, 0.04), (13, 0.32), (20, 0.4), (36, 0.4))[frame], lean: lean, turn: Course((0, 0), (8, 5), (16, -3), (24, 0), (36, 0))[frame])
        bend(lean: Course((0, 0), (2.5, -13), (8, 14), (13, 24), (17, 12), (20.5, -4), (23, 3), (26, 0))[frame], turn: 0, tilt: Course((0, 0), (9, 5), (18, -3), (24, 0))[frame])

        // Falls faster and faster until something is in the way.
        let time = max(frame - 3, 0) / 10
        raise(-max(reach, height * 0.3) * 1.6 * time * time + height * 0.03 * Course((20.5, 0), (22.5, 1), (24.5, 0))[frame])
        let gap = gap(below: core)
        if gap < 0 || frame > 20 { raise(-gap + height * 0.03 * Course((20.5, 0), (22.5, 1), (24.5, 0))[frame]) }

        // A large head would hide the whole body if it went as far as a small one.
        let calm = 1 - 0.6 * cover
        let nod = Course((0, 0), (2.5, 15 * calm), (5, -18 * calm), (10, 12 * calm), (14, 22 * calm), (18, 36 * calm), (21, rest), (23, rest + 12 * calm), (26, rest), (36, rest))[frame]
        if let turned = skeleton.bone(.head) { giveWay(head, from: nod, to: nod + 90) { $0.turn(turned, lean: $1) } }
        for isLeft in [true, false] {
            guard let shoulder = skeleton.bone(.upperArm, isLeft: isLeft) else { continue }
            let late: Float = isLeft ? 0 : 0.8, out = Course((0, 5), (4, 24), (12, 30), (18, 38), (23, 50), (36, 50))[frame - late]
            let bend = Course((0, 9), (5, 34), (13, 26), (19, 40), (23, 12), (36, 12))[frame - late]
            // Stays up while the body goes down, and drops to the ground behind it.
            let swing = Course((0, 0), (3, 34), (8, 62), (13, 88), (18, 104), (23, -70), (25, -40), (27.5, -70), (36, -70))[frame - late]
            giveWay(part(shoulder), from: swing, to: swing + 170) { $0.arm(isLeft: isLeft, swing: $1, out: out, bend: bend) }
        }
        let thighs = Set(legs.flatMap { part($0.bones[0]) })
        for _ in 0..<4 {
            for leg in legs { drop(leg, frame) }
            // Somebody who sits down does so on the thighs.
            let depth = -self.gap(below: thighs)
            guard depth > height * 2e-3 else { break }
            raise(depth)
        }
    }

    /// The feet stay while the knees give way. Then the leg stretches, flies up a little and comes to rest on the ground.
    private mutating func drop(_ leg: Leg, _ frame: Float) {
        let hip = ends(of: leg).hip, high = max(hip.y - ground, 0), away = max(leg.length * leg.length - high * high, 0).squareRoot() + hip.z - leg.ankle.z
        let toes = Course((0, 0), (6, 0), (13, -16), (20, -58), (26, -84), (36, -84))[frame]
        // Without a knee, the feet slip away as soon as the body goes down.
        plant(leg, at: Footstep(forward: away * (leg.canBend ? Course((0, 0), (4, 0), (13, 0.36), (17, 0.5), (24, 0.6))[frame] : 1), toes: toes), rollsAside: false)
        let rests = Course((13, 0), (24, 1))[frame], kick = Course((14, 0), (19, 17), (21.5, 20), (25.5, 0))[frame] * (leg.isLeft ? 1 : 0.7)
        guard rests > 0 else { return }
        let bent = ends(of: leg).ankle, splay: Float = leg.isLeft ? 0.17 : -0.11
        func along(_ degrees: Float) -> SIMD3<Float> {
            let angle = degrees * .pi / 180
            return hip + simd_normalize(SIMD3(splay, sin(angle), cos(angle))) * leg.length
        }
        let flat = lower(part(leg.bones[0]), from: 60, to: -40) { $0.put(leg, at: along($1), toes: toes) }
        put(leg, at: simd_mix(bent, along(flat + kick), SIMD3(repeating: rests)), toes: toes)
    }

    // MARK: Dancing

    /// Four beats: the weight goes from side to side, first with one arm in the air after the other, and then with both of them.
    mutating func personDance(_ phase: Float) {
        let beat = share(4 * phase), side = swing(2 * phase), late = swing(2 * phase - 0.07)
        let dip = Course((0, 0.4), (0.22, 1), (0.66, 0), (1, 0.4))[beat], both = Course((0, 0), (0.42, 0), (0.54, 1), (0.92, 1), (1, 0))[phase]
        // Stiff legs bounce up where others dip down.
        let hop = reach * (0.16 * both + (isStiff ? 0.06 : 0) * (1 - both)) * Course((0, 0), (0.4, 0), (0.7, 1), (1, 0))[beat]
        body(left: reach * 0.09 * side, up: hop - reach * (waddles ? 0.05 : isStiff ? 0 : 0.09) * dip, turn: -9 * late, tilt: (waddles ? 7 : -5) * side)
        bend(lean: 4 * dip - 2, turn: 17 * late, tilt: (waddles ? 3 : 12) * side)
        turn(.head, lean: 9 * Course((0, 0.7), (0.3, 1), (0.75, -0.4), (1, 0.7))[beat] - 4, turn: -7 * late, tilt: 9 * swing(2 * phase - 0.12))
        let bends = skeleton.bone(.forearm, isLeft: true) != nil, usual: Float = bends ? 142 : 152, high = usual + (88 - usual) * cover
        for isLeft in [true, false] {
            // The arm away from the standing leg goes up.
            let own = isLeft ? -late : late, up = smooth(min(max(0.5 + 0.62 * own, 0), 1)), sway = (isLeft ? 1 : -1) * 20 * late
            let one = (out: 24 + (high - 24) * up, bend: 96 - 78 * up), two = (out: high - 6 + sway, bend: 16 + 14 * dip)
            arm(
                isLeft: isLeft, swing: 12 * (1 - up) * (1 - both), out: one.out + (two.out - one.out) * both, ahead: 50 * cover * (up + (1 - up) * both),
                bend: one.bend + (two.bend - one.bend) * both, twist: (8 * dip - 4) * both)
        }
        plant(legs.map { leg in
            // The free foot taps beside the body and then takes the weight.
            let free = smooth(min(max(0.5 + 0.7 * (leg.isLeft ? -side : side), 0), 1))
            return (leg, Footstep(forward: reach * 0.08 * free, lift: reach * 0.34 * free * (1 - free) + hop, side: reach * 0.2 * free * (leg.isLeft ? 1 : -1), toes: 20 * free))
        })
    }
}
