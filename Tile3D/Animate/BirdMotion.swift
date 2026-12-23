import Foundation
import simd

/// How a wing is held, in degrees where nothing else is said.
private nonisolated struct Wing {
    /// 0 lies on the body, 1 is stretched out to the side.
    var open: Float
    var up: Float = 0
    /// Toward the tail.
    var back: Float = 0
    /// Lowers the front edge.
    var twist: Float = 0
    /// Bends the outer part up.
    var tip: Float = 0
}

nonisolated extension Puppet {
    /// Wings move the same way no matter how they were built: folded on the body, stretched out or raised. `level` is how far the body leans
    /// forward, so that the air is still below them.
    private mutating func hold(_ wing: Wing, isLeft: Bool, level: Float = 0) {
        guard let bone = skeleton.bone(.wing, isLeft: isLeft) else { return }
        let sign: Float = isLeft ? 1 : -1, side = left * sign, along = (bone.tail - bone.head).normalizedOrZero
        // The upper side of a wing that lies on the body looks outward.
        let above = cross(forward * sign, along), normal = simd_length(above) > 0.3 ? above : side
        func frame(_ along: SIMD3<Float>, _ normal: SIMD3<Float>) -> simd_quatf {
            let up = normal.across(along).normalizedOrZero
            return simd_quatf(simd_float3x3(along, up, cross(along, up)))
        }
        func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }
        let rest = frame(along, normal).inverse, isBuiltOpen = dot(along, side) > 0.5 || along.y > 0.5
        let folded = isBuiltOpen ? frame(simd_normalize(SIMD3(0, -0.2, -1)), side) * rest : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let pose = simd_slerp(folded, frame(side, .up) * rest, min(max(wing.open, 0), 1))
        set(bone, turn(-level, left) * turn(wing.up * sign, forward) * turn(wing.back * sign, .up) * turn(wing.twist, left) * pose)
        guard let end = skeleton.descendants(of: bone.id).lazy.compactMap(skeleton.bone).first(where: { $0.role == .wingTip }) else { return }
        set(end, turn(wing.tip, cross(along, normal).normalizedOrZero))
    }

    private mutating func hold(_ wings: Wing, level: Float = 0) { for isLeft in [true, false] { hold(wings, isLeft: isLeft, level: level) } }

    private mutating func stand() { for leg in legs { plant(leg, at: Footstep()) } }

    /// One beat of the wings, from their highest point. The way down is short and strong. On the way up, they fold and slip through the air.
    private func beat(_ phase: Float) -> Wing {
        let phase = share(phase), hasTip = skeleton.bones.contains { $0.role == .wingTip }, more: Float = hasTip ? 1 : 1.5
        return Wing(
            open: 1, up: Course((0, 54), (0.36, -36), (1, 54))[phase], back: more * Course((0, 4), (0.2, -9), (0.4, 2), (0.66, 17), (1, 4))[phase],
            twist: more * Course((0, -4), (0.18, 15), (0.38, 2), (0.64, -17), (1, -4))[phase], tip: Course((0, 12), (0.15, 27), (0.36, 4), (0.6, -50), (0.86, -14), (1, 12))[phase])
    }

    /// Birds that stand upright lie flat on the air when they fly.
    private var flightLean: Float {
        guard let size = size(of: root) else { return 16 }
        return 14 + 44 * min(max(size.y / max(size.z, 1e-4) - 0.9, 0), 1)
    }

    private mutating func tuck(_ sway: Float = 0) { for leg in legs { hang(leg, length: 0.86, forward: -1.3 - 0.12 * sway, toes: 50) } }

    mutating func birdIdle(_ phase: Float) {
        body(lean: 2 * wave(phase * 2 - 0.1))
        // Birds move their heads in quick jerks and then hold still.
        let look = Course((0, 0), (0.1, 0), (0.14, 34), (0.36, 34), (0.4, -10), (0.56, -10), (0.6, -38), (0.8, -38), (0.85, 0), (1, 0))[phase]
        let tilt = Course((0, 0), (0.22, 0), (0.26, 16), (0.36, 16), (0.41, 0), (0.66, 0), (0.7, -14), (0.8, -14), (0.86, 0), (1, 0))[phase]
        turn(.head, turn: look, tilt: tilt)
        hold(Wing(open: 0.04 + 0.05 * breath(phase * 2)))
        turn(.tail, lean: Course((0, 0), (0.44, 0), (0.48, 16), (0.53, -4), (0.57, 10), (0.62, 0), (1, 0))[phase])
        stand()
    }

    mutating func birdWalk(_ phase: Float) {
        // The head stays behind and catches up twice per round.
        let thrust = wave(2 * phase + 0.1)
        body(left: height * 0.02 * wave(phase), up: height * 0.008 * swing(2 * (phase - 0.3)), lean: 5 + 3 * thrust, turn: -5 * swing(phase), tilt: 7 * wave(phase))
        turn(.head, lean: -5 - 9 * wave(2 * phase + 0.02), turn: 5 * swing(phase), tilt: -7 * wave(phase))
        hold(Wing(open: 0.09 + 0.04 * swing(2 * (phase - 0.3))))
        turn(.tail, lean: 6 * wave(2 * phase), turn: 8 * swing(phase - 0.1))
        walk(phase, Stride(length: reach * 0.6, lift: reach * 0.3, ground: 0.55))
    }

    mutating func birdFly(_ phase: Float) {
        // Every stroke throws the body up, and it sinks until the next one.
        let lean = flightLean + Course((0, 1), (0.22, -5), (0.6, 4), (1, 1))[phase]
        body(up: height * (0.5 + 0.09 * Course((0, -0.7), (0.1, -1), (0.5, 1), (1, -0.7))[phase]), lean: lean)
        turn(.head, lean: 4 - 0.9 * lean + 4 * swing(phase - 0.16))
        hold(beat(phase), level: lean)
        turn(.tail, lean: Course((0, 2), (0.3, -14), (0.62, 9), (1, 2))[phase])
        tuck(swing(phase - 0.3))
    }

    /// The wings carry it. It leans from one side to the other, and only the tips feel the air.
    mutating func birdGlide(_ phase: Float) {
        let bank = 11 * wave(phase), late = wave(phase - 0.09), lean = flightLean + 2.5 * wave(2 * phase - 0.1)
        body(up: height * (0.5 + 0.035 * wave(2 * phase + 0.2)), lean: lean, turn: 7 * wave(phase - 0.05), tilt: bank)
        turn(.head, lean: 4 - 0.9 * lean, turn: 9 * wave(phase + 0.06), tilt: -0.75 * bank)
        for isLeft in [true, false] {
            // The lower wing meets more air and bends.
            let load = isLeft ? late : -late
            hold(Wing(open: 1, up: 9 + 4 * load, back: 5 - 3 * load, twist: 2 * wave(2 * phase), tip: 9 + 7 * load + 2.5 * wave(3 * phase + 0.1)), isLeft: isLeft, level: lean)
        }
        turn(.tail, lean: -2 + 3 * wave(2 * phase - 0.2), turn: -7 * late, tilt: -9 * late)
        tuck()
    }

    /// Stands tall and beats its wings twice, the second time not quite as hard. Every stroke pulls it up on its toes.
    mutating func birdFlap(_ phase: Float) {
        let stroke = share(2 * phase), strength: Float = phase < 0.5 ? 1 : 0.86, pull = Course((0, 0.1), (0.1, 0), (0.42, 1), (1, 0.1))[stroke] * strength
        let lean = -9 - 6 * pull + 3 * wave(phase)
        body(up: -reach * (waddles ? 0.22 : 0.3) * (1 - pull), lean: lean, tilt: 2.5 * wave(phase))
        turn(.head, lean: 7 + 5 * Course((0, 0), (0.25, 1), (0.6, -0.6), (1, 0))[stroke], turn: 14 * wave(phase - 0.08), tilt: 6 * wave(phase - 0.14))
        var wings = beat(stroke - 0.02)
        (wings.up, wings.tip) = (wings.up * strength + 8, wings.tip * strength)
        hold(wings, level: lean)
        turn(.tail, lean: 12 - 22 * pull, tilt: -3 * wave(phase - 0.1))
        for leg in legs { plant(leg, at: Footstep(toes: 16 * pull)) }
    }

    mutating func birdJump(_ frame: Float) {
        let crouch = Course((0, 0), (6, 1), (8, 0.9), (10, 0), (18, 0), (21, 0.8), (28, 0))[frame]
        let air = min(max((frame - 9) / 9, 0), 1), rise = 4 * air * (1 - air) * height * 0.5
        body(up: rise - reach * (waddles ? 0.25 : 0.35) * crouch, lean: Course((0, 0), (6, 16), (10, -12), (16, 5), (21, 14), (28, 0))[frame])
        turn(.head, lean: Course((0, 0), (6, -14), (11, 4), (17, -8), (22, -10), (28, 0))[frame])
        hold(Wing(
            open: Course((0, 0.04), (6, 0.12), (9, 0.95), (18, 0.9), (24, 0.1), (28, 0.04))[frame],
            up: Course((0, 0), (5.5, 0), (8.5, 42), (12.5, -38), (17.5, 36), (22, 0), (28, 0))[frame],
            tip: Course((0, 0), (8, -12), (10.5, 28), (14.5, -30), (18.5, 16), (23, 0), (28, 0))[frame]))
        turn(.tail, lean: Course((0, 0), (6, 10), (11, -18), (17, 16), (22, -8), (28, 0))[frame])
        for leg in legs {
            if frame > 9, frame < 18 { hang(leg, length: Course((9, 0.99), (13, 0.7), (18, 0.98))[frame], toes: 25) } else { plant(leg, at: Footstep()) }
        }
    }

    private mutating func bow(_ body: Float, _ head: Float) {
        self.body(lean: body)
        turn(.head, lean: head)
        stand()
    }

    /// Looks up and pecks twice. The body leans until it is in the way, and the head goes on from there to the ground.
    mutating func birdPeck(_ frame: Float) {
        let core = core, head = part(skeleton.bone(.head)), lean = limit("bow") { $0.lower(core, from: 0, to: 48) { $0.bow($1, 0) } }
        let nod = limit("peck") { $0.lower(head, from: 0, to: 96 - lean) { $0.bow(lean, $1) } }
        bow(
            Course((0, 0), (5, -14), (7, -15), (9.5, lean), (11.5, lean * 0.74), (13.5, lean), (15, lean * 0.78), (22, 0))[frame],
            Course((0, 0), (6, -16), (9.5, nod), (11.5, nod * 0.3), (13.5, nod), (16, 0), (22, 0))[frame])
        hold(Wing(open: Course((0, 0.04), (6, 0.18), (10, 0.36), (15, 0.24), (22, 0.04))[frame]))
        turn(.tail, lean: Course((0, 0), (6, 14), (10, -22), (15, -14), (22, 0))[frame])
    }
}
