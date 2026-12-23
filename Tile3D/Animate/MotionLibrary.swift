import Foundation
import simd

/// Swings from -1 to 1 and back once per round.
private nonisolated func wave(_ phase: Float) -> Float { sin(phase * 2 * .pi) }
private nonisolated func swing(_ phase: Float) -> Float { cos(phase * 2 * .pi) }
private nonisolated func share(_ phase: Float) -> Float { phase - phase.rounded(.down) }
private nonisolated func smooth(_ t: Float) -> Float { t * t * (3 - 2 * t) }

/// The path of one foot through a step.
private nonisolated struct Stride {
    /// Half the length of a step.
    var length: Float
    var lift: Float
    /// The share of the time that the foot is on the ground.
    var ground: Float
    var heel: Float = -18
    var push: Float = 30
    /// How far everything is behind. Runners land close below the body, and push off far behind it.
    var back: Float = 0

    /// How far a runner has come between two steps, from 0 to 1. Nobody touches the ground then. It is 0 while one foot stands.
    func flight(_ phase: Float) -> Float { max((share(phase * 2) - 2 * ground) / (1 - 2 * ground), 0) }

    /// `phase` is 0 when the foot touches the ground in front. A leap takes the foot along while it is in the air.
    func step(_ phase: Float, leap: Float = 0) -> Puppet.Footstep {
        let phase = share(phase)
        if phase < ground {
            let u = phase / ground
            return Puppet.Footstep(forward: length * (1 - 2 * u) - back, toes: Course((0, heel), (0.16, 0), (0.62, 0), (1, push))[u])
        }
        let u = (phase - ground) / (1 - ground)
        return Puppet.Footstep(
            forward: -length + 2 * length * smooth(u) - back, lift: lift * Course((0, 0), (0.42, 1), (1, 0))[u] + leap,
            toes: Course((0, push), (0.25, push * 1.2), (0.72, heel * 0.4), (1, heel))[u])
    }
}

// MARK: Person

nonisolated extension Puppet {
    /// Legs without a knee cannot make way for each other, so the body rocks from side to side instead.
    private var waddles: Bool { !(legs.first?.canBend ?? true) }

    private func leg(isLeft: Bool) -> Leg? { legs.first { $0.isLeft == isLeft } }

    /// Lets both feet walk, with the left one touching the ground at 0, and brings the body to the right height.
    private mutating func walk(_ phase: Float, _ stride: Stride) {
        let steps = legs.map { (leg: $0, to: stride.step(phase + ($0.isLeft ? 0 : 0.5))) }
        settle(steps)
        for (leg, place) in steps { step(leg, to: place) }
        if waddles { stand(on: steps) }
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
            for (leg, place) in steps { step(leg, to: place) }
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
        for leg in legs {
            // The left foot steps into the strike and back again.
            let way = Course((0, 0), (7.5, 0), (11, 0.5), (18, 0.5), (24, 0))[frame] * (leg.isLeft ? 1 : 0)
            let lift = Course((0, 0), (7.5, 0), (9.3, 0.14), (11, 0), (18, 0), (21, 0.08), (24, 0))[frame] * (leg.isLeft ? 1 : 0)
            step(leg, forward: reach * way, lift: reach * lift, toes: leg.isLeft ? 0 : Course((9, 0), (12, 22), (17, 20), (23, 0))[frame])
        }
        if waddles { stand(on: legs) }
    }
}

// MARK: Animal

nonisolated extension Puppet {
    /// The place that an animal's body rocks around.
    private var middle: SIMD3<Float> {
        let joints = (legs + frontLegs).map { $0.bones[0].head }
        return joints.isEmpty ? root.map { ($0.head + $0.tail) / 2 } ?? .zero : joints.reduce(.zero, +) / Float(joints.count)
    }

    private var allLegs: [Leg] { legs + frontLegs }

    /// Every part of the tail follows the one before it a little later.
    private mutating func tail(_ angle: (Float) -> (lean: Float, turn: Float)) {
        for (index, bone) in skeleton.bones.filter({ $0.role == .tail }).enumerated() {
            let value = angle(Float(index))
            turn(bone, lean: value.lean, turn: value.turn)
        }
    }

    private mutating func head(lean: Float = 0, turn: Float = 0, tilt: Float = 0) {
        let hasNeck = skeleton.bone(.neck) != nil
        self.turn(.neck, lean: lean * 0.6, turn: turn * 0.5)
        self.turn(.head, lean: lean * (hasNeck ? 0.4 : 1), turn: turn * (hasNeck ? 0.5 : 1), tilt: tilt)
    }

    /// The body stands still, because straight legs would bend with every breath.
    mutating func animalIdle(_ phase: Float) {
        // Looks around, and stays curious for a moment on each side.
        let look = Course((0, 0), (0.12, 0), (0.2, 18), (0.42, 18), (0.52, -14), (0.74, -14), (0.84, 0), (1, 0))[phase]
        let tilt = Course((0, 0), (0.14, 0), (0.24, 9), (0.42, 9), (0.54, -7), (0.74, -7), (0.86, 0), (1, 0))[phase]
        head(lean: 3 * (0.5 - 0.5 * swing(phase * 2 - 0.15)), turn: look, tilt: tilt)
        tail { index in (8, 20 * wave(phase * 5 - index * 0.16)) }
    }

    /// One leg after the other: back left, front left, back right, front right.
    mutating func animalWalk(_ phase: Float) {
        body(
            left: height * 0.012 * wave(phase + 0.1), up: reach * 0.025 * (swing(2 * (phase - 0.1)) - 1), lean: 1.6 * wave(2 * phase + 0.1),
            turn: 2.5 * swing(phase), tilt: (waddles ? 3.5 : 2) * wave(phase + 0.1), around: middle)
        turn(.spine, turn: -5 * swing(phase - 0.04))
        head(lean: 4.5 * wave(2 * (phase - 0.1)), turn: -2.5 * swing(phase - 0.06), tilt: -2.5 * wave(phase + 0.02))
        tail { index in (5 + 4 * wave(2 * (phase - 0.14 - index * 0.1)), 13 * wave(phase - 0.1 - index * 0.12)) }
        let stride = Stride(length: reach * (waddles ? 0.42 : 0.4), lift: reach * 0.2, ground: 0.6)
        let steps = legs.map { (leg: $0, to: stride.step(phase + ($0.isLeft ? 0 : 0.5))) } + frontLegs.map { (leg: $0, to: stride.step(phase + ($0.isLeft ? 0.75 : 0.25))) }
        settle(steps)
        for (leg, place) in steps { step(leg, to: place) }
        if waddles { stand(on: steps) }
    }

    /// Both back legs push, both front legs catch.
    mutating func animalRun(_ phase: Float) {
        let hop = reach * 0.2 + height * 0.025
        body(up: hop * swing(phase - 0.42) - reach * 0.04, lean: -11 * wave(phase + 0.1), around: middle)
        turn(.spine, lean: 14 * wave(phase + 0.16))
        head(lean: 10 * wave(phase + 0.03))
        tail { index in (24 + 18 * wave(phase - 0.12 - index * 0.14), 0) }
        let stride = Stride(length: reach * 0.8, lift: reach * 0.36, ground: 0.34)
        for (leg, start) in legs.map({ ($0, $0.isLeft ? Float(0) : -0.09) }) + frontLegs.map({ ($0, $0.isLeft ? Float(-0.5) : -0.59) }) {
            if leg.canBend {
                // A gallop has one leap per round, and every foot joins it when it leaves the ground.
                var place = stride.step(phase + start)
                place.lift += max(hop * swing(phase - 0.42), 0) * min(place.lift / stride.lift * 3, 1)
                step(leg, to: place)
            } else {
                step(leg, forward: stride.length * swing(phase + start - 0.05))
            }
        }
        if waddles { stand(on: allLegs, lift: hop * max(swing(phase - 0.42), 0)) }
    }

    mutating func animalJump(_ frame: Float) {
        let top = height * 0.22 + reach * 0.6
        let crouch = Course((0, 0), (6, 1), (8, 0.9), (10, 0), (18, 0), (21, 0.8), (28, 0))[frame]
        let air = min(max((frame - 9) / 9, 0), 1), rise = 4 * air * (1 - air) * top
        body(
            forward: -reach * 0.12 * crouch, up: rise - reach * (waddles ? 0 : 0.3) * crouch,
            lean: Course((0, 0), (6, 7), (8, -4), (11, -24), (14, -4), (18, 17), (22, 3), (28, 0))[frame], around: middle)
        turn(.spine, lean: Course((0, 0), (6, 8), (10, -12), (15, 6), (19, 8), (28, 0))[frame])
        head(lean: Course((0, 0), (6, -14), (9, -8), (13, 6), (18, -16), (22, 9), (28, 0))[frame])
        tail { index in (Course((0, 0), (6, -14), (10, -26), (15, 34), (20, 48), (24, -8), (28, 0))[frame - index * 1.5], 0) }
        let isInAir = frame > 9 && frame < 18
        for leg in legs {
            if isInAir { hang(leg, length: Course((9, 0.99), (13, 0.86), (18, 0.94))[frame], forward: Course((9, -0.5), (13, -0.7), (18, 0.1))[frame]) } else { step(leg) }
        }
        for leg in frontLegs {
            if isInAir { hang(leg, length: Course((9, 0.8), (12, 0.72), (18, 0.97))[frame], forward: Course((9, 0.5), (13, 0.75), (18, 0.2))[frame]) } else { step(leg) }
        }
        if waddles { stand(on: isInAir ? allLegs : frame < 12 ? legs : allLegs, lift: rise) }
    }

    /// Ducks, then snaps at something in front.
    mutating func animalAttack(_ frame: Float) {
        let push = Course((0, 0), (8, -0.3), (10, -0.3), (12.5, 0.45), (16, 0.42), (26, 0))[frame]
        let duck = Course((0, 0), (8, 0.24), (10, 0.22), (12.5, 0.05), (26, 0))[frame]
        body(
            forward: reach * push, up: -reach * (waddles ? 0 : 1) * duck,
            lean: Course((0, 0), (8, 8), (10, 8), (12, -9), (16, 3), (26, 0))[frame], around: middle)
        turn(.spine, lean: Course((0, 0), (8, 7), (12, -6), (18, 0), (26, 0))[frame])
        head(
            lean: Course((0, 0), (8, 12), (10, 14), (12, -32), (14, 24), (17, 18), (26, 0))[frame],
            tilt: Course((0, 0), (10, 0), (13, 14), (17, 10), (26, 0))[frame])
        tail { index in (Course((0, 0), (8, -12), (13, 30), (18, 18), (26, 0))[frame - index * 1.5], 0) }
        for leg in legs { step(leg) }
        for leg in frontLegs {
            step(leg, forward: reach * Course((0, 0), (10, 0), (13, 0.4), (17, 0.4), (24, 0))[frame], lift: reach * Course((0, 0), (10, 0), (11.6, 0.2), (13, 0), (17, 0), (20.5, 0.1), (24, 0))[frame])
        }
        if waddles { stand(on: allLegs) }
    }
}

// MARK: Bird

nonisolated extension Puppet {
    /// Folded wings lie on the body. `spread` opens them to the side, up to 90 degrees.
    private mutating func wings(spread: Float, flap: Float = 0, tip: Float = 0) {
        for isLeft in [true, false] {
            guard let bone = skeleton.bone(.wing, isLeft: isLeft) else { continue }
            let rest = asin(min(max((bone.tail - bone.head).normalizedOrZero.y, -1), 1)) * 180 / .pi
            // Wings that are built open only move from there.
            let open = rest > -45 ? spread + rest : spread
            let side: Float = isLeft ? 1 : -1
            func roll(_ degrees: Float) -> simd_quatf { simd_quatf(angle: degrees * side * .pi / 180, axis: forward) }
            set(bone, roll(rest > -45 ? flap : open + flap))
            if let end = skeleton.children(of: bone.id).first(where: { $0.role == .wingTip }) { set(end, roll(tip)) }
        }
    }

    mutating func birdIdle(_ phase: Float) {
        let breath = 0.5 - 0.5 * swing(phase * 2)
        body(lean: 2 * wave(phase * 2 - 0.1))
        // Birds move their heads in quick jerks and then hold still.
        let look = Course((0, 0), (0.1, 0), (0.14, 34), (0.36, 34), (0.4, -10), (0.56, -10), (0.6, -38), (0.8, -38), (0.85, 0), (1, 0))[phase]
        let tilt = Course((0, 0), (0.22, 0), (0.26, 16), (0.36, 16), (0.41, 0), (0.66, 0), (0.7, -14), (0.8, -14), (0.86, 0), (1, 0))[phase]
        turn(.head, turn: look, tilt: tilt)
        wings(spread: 4 + 3 * breath, flap: 3 * breath)
        turn(.tail, lean: Course((0, 0), (0.44, 0), (0.48, 16), (0.53, -4), (0.57, 10), (0.62, 0), (1, 0))[phase])
        for leg in legs { step(leg) }
        if waddles { stand(on: legs) }
    }

    mutating func birdWalk(_ phase: Float) {
        // The head stays behind and catches up twice per round.
        let thrust = wave(2 * phase + 0.1)
        body(left: height * 0.02 * wave(phase), up: height * 0.008 * swing(2 * (phase - 0.3)), lean: 5 + 3 * thrust, turn: -5 * swing(phase), tilt: 7 * wave(phase))
        turn(.head, lean: -5 - 9 * wave(2 * phase + 0.02), turn: 5 * swing(phase), tilt: -7 * wave(phase))
        wings(spread: 8, flap: 4 * swing(2 * (phase - 0.3)))
        turn(.tail, lean: 6 * wave(2 * phase), turn: 8 * swing(phase - 0.1))
        walk(phase, Stride(length: reach * 0.6, lift: reach * 0.3, ground: 0.55))
    }

    mutating func birdFly(_ phase: Float) {
        // The body rises while the wings push down, and the tips arrive late.
        body(up: height * (0.45 - 0.07 * wave(phase - 0.02)), lean: 22 + 4 * swing(phase - 0.05))
        turn(.head, lean: -18 - 5 * swing(phase - 0.12))
        wings(spread: 88, flap: 6 + 46 * swing(phase), tip: 34 * swing(phase - 0.17))
        turn(.tail, lean: -4 + 10 * swing(phase - 0.2))
        for leg in legs { hang(leg, length: 0.86, forward: -1.2 - 0.12 * swing(phase - 0.1), toes: 50) }
    }

    mutating func birdJump(_ frame: Float) {
        let crouch = Course((0, 0), (6, 1), (8, 0.9), (10, 0), (18, 0), (21, 0.8), (28, 0))[frame]
        let air = min(max((frame - 9) / 9, 0), 1), rise = 4 * air * (1 - air) * height * 0.5
        body(up: rise - reach * (waddles ? 0 : 0.35) * crouch, lean: Course((0, 0), (6, 16), (10, -12), (16, 5), (21, 14), (28, 0))[frame])
        turn(.head, lean: Course((0, 0), (6, -14), (11, 4), (17, -8), (22, -10), (28, 0))[frame])
        wings(
            spread: Course((0, 3), (6, 10), (9, 82), (18, 78), (24, 8), (28, 3))[frame],
            flap: Course((0, 0), (6, 0), (9, 34), (11.5, -38), (14, 34), (16.5, -30), (19, 18), (23, 0), (28, 0))[frame], tip: Course((0, 0), (9, -14), (12, 30), (14.5, -26), (17, 26), (20, -10), (28, 0))[frame])
        turn(.tail, lean: Course((0, 0), (6, 10), (11, -18), (17, 16), (22, -8), (28, 0))[frame])
        for leg in legs {
            if frame > 9, frame < 18 { hang(leg, length: Course((9, 0.99), (13, 0.7), (18, 0.98))[frame], toes: 25) } else { step(leg) }
        }
        if waddles, frame <= 9 || frame >= 18 { stand(on: legs) }
    }

    mutating func birdPeck(_ frame: Float) {
        body(lean: Course((0, 0), (5, -14), (7, -15), (9.5, 46), (11.5, 34), (13.5, 46), (15, 36), (22, 0))[frame])
        turn(.head, lean: Course((0, 0), (6, -16), (9.5, 34), (11.5, 6), (13.5, 34), (16, 0), (22, 0))[frame])
        wings(spread: Course((0, 3), (6, 14), (10, 24), (15, 18), (22, 3))[frame], flap: Course((0, 0), (6, 8), (10, 18), (22, 0))[frame])
        turn(.tail, lean: Course((0, 0), (6, 14), (10, -22), (15, -14), (22, 0))[frame])
        for leg in legs { step(leg) }
        if waddles { stand(on: legs) }
    }
}

// MARK: Chain and object

nonisolated extension Puppet {
    /// A wave that travels along the chain and grows toward its end.
    mutating func chain(_ phase: Float, amount: Float, delay: Float) {
        guard let first = skeleton.bones.first, let last = skeleton.bones.last else { return }
        let along = (last.tail - first.head).normalizedOrZero
        // Things that lie on the ground move sideways, everything else swings.
        let axis = abs(along.y) < 0.6 ? SIMD3<Float>.up : forward
        for (index, bone) in skeleton.bones.enumerated() {
            let size = amount * (0.55 + 0.75 * Float(index) / Float(max(skeleton.bones.count - 1, 1)))
            set(bone, simd_quatf(angle: size * wave(phase - Float(index) * delay) * .pi / 180, axis: axis))
        }
    }

    mutating func objectFloat(_ phase: Float) {
        body(up: height * (0.12 + 0.09 * wave(phase)), lean: 2.5 * wave(phase + 0.2), turn: 10 * wave(phase - 0.1), tilt: 3 * swing(phase))
    }

    /// Flattens on the ground and stretches on its way up.
    mutating func objectBounce(_ phase: Float) {
        let air = Course((0, 0), (0.12, 0), (1, 1))[phase]
        body(up: 4 * air * (1 - air) * height * 0.6)
        stretch(Course((0, 0.92), (0.06, 0.72), (0.2, 1.14), (0.5, 1), (0.88, 1.1), (1, 0.92))[phase])
    }

    mutating func objectShake(_ phase: Float) {
        let strength = Course((0, 0), (0.2, 1), (0.6, 0.8), (1, 0))[phase]
        body(left: height * 0.025 * strength * wave(phase * 5), up: height * 0.02 * strength * abs(wave(phase * 5)), tilt: -9 * strength * wave(phase * 5 - 0.08))
    }

    mutating func objectPop(_ frame: Float) {
        body(up: height * 0.12 * Course((0, 0), (5, 1), (9, 0), (16, 0))[frame], turn: Course((0, -120), (7, 6), (12, 0), (16, 0))[frame])
        scale(Course((0, 0.02), (5, 1.2), (8, 0.92), (11, 1.04), (14, 1), (16, 1))[frame])
    }
}
