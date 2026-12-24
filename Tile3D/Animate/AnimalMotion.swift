import Foundation
import simd

/// The way of a paw through a round. It keeps its pace on the ground, swings on behind the body, and is already on its way back when it
/// lands.
private nonisolated struct Gait {
    /// Half the way that the paw goes while it stands.
    var length: Float
    var lift: Float
    /// The share of the time that it stands.
    var ground: Float

    /// `phase` is 0 when the paw lands in front.
    func step(_ phase: Float) -> (place: Puppet.Footstep, stands: Bool) {
        let phase = phase - phase.rounded(.down)
        if phase < ground { return (Puppet.Footstep(forward: length * (1 - 2 * phase / ground), toes: Course((0, -6), (0.2, 0), (0.6, 0), (1, 24))[phase / ground]), true) }
        let u = (phase - ground) / (1 - ground), u2 = u * u, u3 = u2 * u, pace = 2 * (1 - ground) / ground
        let way = (6 * u2 - 4 * u3 - 1) - pace * (2 * u3 - 3 * u2 + u)
        return (Puppet.Footstep(forward: length * way, lift: lift * Course((0, 0), (0.45, 1), (1, 0))[u], toes: Course((0, 24), (0.3, 30), (0.8, -4), (1, -6))[u]), false)
    }
}

nonisolated extension Puppet {
    private var allLegs: [Leg] { legs + frontLegs }

    /// The place that an animal's body rocks around.
    private var middle: SIMD3<Float> {
        let joints = allLegs.map(\.hip)
        return joints.isEmpty ? root.map { ($0.head + $0.tail) / 2 } ?? .zero : joints.reduce(.zero, +) / Float(joints.count)
    }

    /// How far the shoulders are ahead of the hips.
    private var span: Float {
        guard let leg = legs.first, let front = frontLegs.first else { return height }
        return max(front.hip.z - leg.hip.z, leg.length * 0.3)
    }

    /// Long bodies on short legs must not tilt as much as others, from 0 to 1.
    private var ease: Float { min(pace / (span * 0.36), 1) }

    /// The length of the shorter legs, which all four have to keep up with.
    private var pace: Float { min(reach, frontLegs.first?.length ?? reach) }

    /// How high hips or shoulders are at a moment, measured from where they are at rest: as high as wanted, but never too high for a leg that
    /// stands. That keeps legs straight. A body is heavy, so it begins to sink before the next paw lands.
    private func ride(_ legs: [(leg: Leg, start: Float)], _ phase: Float, _ gait: Gait, wanted: (Float) -> Float) -> Float {
        let step: Float = 0.03, reach = 2
        let room = (-2 * reach...2 * reach).map { index -> Float in
            let phase = phase + Float(index) * step
            return legs.reduce(wanted(phase)) { low, leg in
                let (place, stands) = gait.step(phase + leg.start)
                return stands ? min(low, room(above: leg.leg, at: place)) : low
            }
        }
        return (0...2 * reach).reduce(0) { $0 + room[$1...$1 + 2 * reach].min()! } / Float(2 * reach + 1)
    }

    /// Hips and shoulders at their own height, with the body tilting between them.
    private mutating func carry(hips: Float, shoulders: Float, left: Float = 0, lean: Float = 0, turn: Float = 0, tilt: Float = 0) {
        body(left: left, up: (hips + shoulders) / 2, lean: lean + atan2(hips - shoulders, span) * 180 / .pi, turn: turn, tilt: tilt, around: middle)
    }

    /// Every part of the tail follows the one before it a little later.
    private var tail: [(late: Float, bone: Bone)] { skeleton.bones.filter { $0.role == .tail }.enumerated().map { (Float($0), $1) } }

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
        for (late, bone) in tail { turn(bone, lean: 8, turn: 20 * wave(phase * 5 - late * 0.16)) }
    }

    /// Four beats, one leg after the other: back left, front left, back right, front right. Three paws stand most of the time.
    mutating func animalWalk(_ phase: Float) {
        let gait = Gait(length: pace * (waddles ? 0.52 : 0.46), lift: pace * (waddles ? 0.2 : 0.13), ground: 2 / 3)
        let back = legs.map { (leg: $0, start: $0.isLeft ? 0 : 0.5 as Float) }, front = frontLegs.map { (leg: $0, start: $0.isLeft ? 0.75 : 0.25 as Float) }
        // Both ends sink while two legs share the weight.
        let hips = ride(back, phase, gait) { -pace * 0.06 * breath(2 * $0 + 0.33) }, shoulders = ride(front, phase, gait) { -pace * 0.06 * breath(2 * $0 - 0.17) }
        let pitch = atan2(hips - shoulders, span) * 180 / .pi
        // Weight goes over the legs that stand, first with the hips and then with the shoulders.
        carry(hips: hips, shoulders: shoulders, left: pace * 0.06 * swing(phase - 0.46), turn: 3 * wave(phase - 0.46), tilt: -2 * swing(phase - 0.46))
        turn(.spine, turn: -4 * swing(phase - 0.08))
        head(lean: -0.5 * pitch + 3.5 * swing(2 * (phase - 0.36)), turn: -3 * wave(phase - 0.5), tilt: 2 * swing(phase - 0.52))
        for (late, bone) in tail { turn(bone, lean: 5 + 4 * wave(2 * (phase - 0.14 - late * 0.1)), turn: 13 * wave(phase - 0.1 - late * 0.12)) }
        for (leg, start) in back + front { plant(leg, at: gait.step(phase + start).place) }
    }

    /// A gallop. The back legs push the body into a long leap, the front legs catch it, and all four gather below it for the next one.
    mutating func animalRun(_ phase: Float) {
        let gait = Gait(length: pace * (waddles ? 0.58 : 0.5), lift: pace * (waddles ? 0.26 : 0.42), ground: 0.25), rock = min(pace * 0.2, span * 0.13)
        let back = legs.map { (leg: $0, start: $0.isLeft ? 0 : -0.09 as Float) }, front = frontLegs.map { (leg: $0, start: $0.isLeft ? -0.62 : -0.53 as Float) }
        let hips = ride(back, phase, gait) { pace * (0.05 + 0.17 * swing($0 - 0.44)) + rock * swing($0 - 0.67) }
        let shoulders = ride(front, phase, gait) { pace * (0.05 + 0.17 * swing($0 - 0.44)) + rock * swing($0 - 0.2) }
        let pitch = atan2(hips - shoulders, span) * 180 / .pi, bent = skeleton.bone(.spine) == nil ? 0 : 16 * ease * swing(phase - 0.95)
        carry(hips: hips, shoulders: shoulders, lean: -bent / 2, turn: 2.5 * wave(phase))
        turn(.spine, lean: bent)
        head(lean: -0.85 * pitch - 0.5 * bent + 5 * swing(phase - 0.66))
        for (late, bone) in tail { turn(bone, lean: 26 + 20 * swing(phase - 0.62 - late * 0.13), turn: 5 * wave(phase - 0.2)) }
        for (leg, start) in back + front { plant(leg, at: gait.step(phase + start).place) }
    }

    private func stand(_ step: (Leg) -> Footstep = { _ in Footstep() }) -> [(leg: Leg, to: Footstep)] { allLegs.map { ($0, step($0)) } }
    private func isFront(_ leg: Leg) -> Bool { frontLegs.contains { $0.bones[0].id == leg.bones[0].id } }

    mutating func animalJump(_ frame: Float) {
        let top = height * 0.22 + reach * 0.6
        let crouch = Course((0, 0), (6, 1), (8, 0.9), (10, 0), (18, 0), (21, 0.8), (28, 0))[frame]
        let air = min(max((frame - 9) / 9, 0), 1), rise = 4 * air * (1 - air) * top
        body(
            forward: -reach * 0.12 * crouch, up: rise - reach * (waddles ? 0.17 : 0.3) * crouch,
            lean: ease * Course((0, 0), (6, 6), (8, -4), (11, -24), (14, -4), (18, 17), (22, 3), (28, 0))[frame], around: middle)
        turn(.spine, lean: ease * Course((0, 0), (6, 8), (10, -12), (15, 6), (19, 8), (28, 0))[frame])
        head(lean: Course((0, 0), (6, -14), (9, -8), (13, 6), (18, -16), (22, 9), (28, 0))[frame])
        for (late, bone) in tail { turn(bone, lean: Course((0, 0), (6, -14), (10, -26), (15, 34), (20, 48), (24, -8), (28, 0))[frame - late * 1.5]) }
        // The front legs leave the ground first, while the back legs push, and they are the first ones to come down.
        for leg in frontLegs {
            guard frame > 7, frame < 18 else { plant(leg, at: Footstep()); continue }
            hang(leg, length: Course((7, waddles ? 0.8 : 0.74), (12, 0.7), (18, 0.97))[frame], forward: Course((7, 0), (12.5, 0.75), (18, 0.2))[frame])
        }
        for leg in legs {
            guard frame > 9, frame < 19 else { plant(leg, at: Footstep()); continue }
            hang(leg, length: Course((9, 0.99), (14, 0.82), (19, 0.94))[frame], forward: Course((9, -0.5), (13, -0.7), (19, 0.12))[frame])
        }
    }

    /// Ducks, then snaps at something in front.
    mutating func animalAttack(_ frame: Float) {
        let push = Course((0, 0), (8, -0.3), (10, -0.3), (12.5, 0.45), (16, 0.42), (26, 0))[frame]
        let duck = Course((0, 0), (8, 0.24), (10, 0.22), (12.5, 0.05), (26, 0))[frame]
        body(forward: reach * push, up: -reach * duck * (waddles ? 0.7 : 1), lean: ease * Course((0, 0), (8, 8), (10, 8), (12, -9), (16, 3), (26, 0))[frame], around: middle)
        turn(.spine, lean: ease * Course((0, 0), (8, 7), (12, -6), (18, 0), (26, 0))[frame])
        head(
            lean: Course((0, 0), (8, 12), (10, 14), (12, -32), (14, 24), (17, 18), (26, 0))[frame],
            tilt: Course((0, 0), (10, 0), (13, 14), (17, 10), (26, 0))[frame])
        for (late, bone) in tail { turn(bone, lean: Course((0, 0), (8, -12), (13, 30), (18, 18), (26, 0))[frame - late * 1.5]) }
        let way = Course((0, 0), (10, 0), (13, 0.4), (17, 0.4), (24, 0))[frame], lift = Course((0, 0), (10, 0), (11.6, 0.2), (13, 0), (17, 0), (20.5, 0.1), (24, 0))[frame]
        plant(stand { isFront($0) ? Footstep(forward: reach * way, lift: reach * lift) : Footstep() })
    }

    // MARK: Eating

    private var headPart: Set<Int> { part(skeleton.bone(.neck) ?? skeleton.bone(.head)) }

    /// Lowers the head. Whoever cannot reach the ground with it goes down in front as well. `lowest` is as far as it will go, and `steps` how
    /// far each front leg has made room for that, left and right. A head that glides goes down along the chest meanwhile.
    private mutating func graze(_ down: Float, lowest: Float, glide: Float? = nil, steps: SIMD2<Float> = .one, nod: Float = 0, look: Float = 0) {
        let hasNeck = skeleton.bone(.neck) != nil, reach = min(down, 1), first: Float = hasNeck ? 0.7 : 0.3, drop = pace * (waddles ? 0.38 : 0.22)
        func bow(_ down: Float) -> Float { smooth(min(max((min(down, 1) - first) / (1 - first), 0), 1)) }
        func sinking(_ down: Float) -> Float { drop * bow(down) + pace * 0.5 * max(down - 1, 0) }
        carry(hips: -pace * 0.1 * bow(down), shoulders: -sinking(down))
        turn(.neck, lean: 150 * reach, turn: look * 0.4)
        turn(.head, lean: (hasNeck ? -76 : glide == nil ? 78 : 60) * reach + nod, turn: look, tilt: look * 0.4, up: -(glide ?? 0) * down)
        // Straight legs have to spread further than the chest comes down. The others put one ahead and one behind.
        let sunk = sinking(lowest), stride = pace * min(sunk / drop, 1)
        plant(stand { leg in
            guard isFront(leg) else { return Footstep() }
            let way = leg.isLeft ? steps.x : steps.y, side: Float = leg.isLeft ? 1 : -1, spread = 1.25 * sunk
            return Footstep(
                forward: way * (leg.canBend ? stride * (leg.isLeft ? 0.46 : -0.2) : spread * (leg.isLeft ? 0.86 : 0.72)), lift: stride * 0.6 * way * (1 - way),
                side: way * side * (leg.canBend ? stride * 0.14 : spread * 0.55))
        }.filter { !$0.leg.isStubby })
        for leg in allLegs where leg.isStubby { sink(leg) }
    }

    /// How far the head glides down along the chest. Nil for everyone who gets it to the ground by bowing. Sheep and others with a short head
    /// on a large body would have to lie down for that.
    private mutating func glide(bowing deepest: Float) -> Float? {
        guard deepest > 1, skeleton.bone(.neck) == nil, let joint = skeleton.bone(.head)?.head else { return nil }
        let head = headPart, core = core
        let found = limit("glide") { puppet in
            let belly = puppet.gap(below: core)
            puppet.graze(deepest, lowest: deepest)
            if puppet.gap(below: head) < puppet.height * 0.01, puppet.gap(below: core) > belly * 0.4 { return -1 }
            return puppet.lower(head, from: 0, to: max(joint.y - puppet.ground - belly, 0)) { $0.graze(1, lowest: 1, glide: $1) }
        }
        return found < 0 ? nil : found
    }

    /// The head goes down, takes three bites here and there, and comes up again to chew.
    mutating func animalEat(_ frame: Float) {
        let head = headPart
        var deepest = limit("eat") { $0.lower(head, from: 0, to: 1.8) { $0.graze($1, lowest: $1) } }
        let glide = glide(bowing: deepest)
        if glide != nil { deepest = 1 }
        let down = Course((0, 0), (4, -0.03), (17, 1), (24, 1), (28, 0.9), (33, 1), (42, 1), (46, 0.88), (52, 1), (60, 1), (65, 0.92), (69, 0.94), (83, -0.02), (89, 0), (96, 0))[frame]
        let look = Course((0, 0), (17, 0), (28, -9), (42, -9), (47, 10), (60, 10), (76, 0), (96, 0))[frame]
        // Jaws have no bones, so the whole head chews.
        let steps = SIMD2(Course((5, 0), (11, 1), (72, 1), (78, 0))[frame], Course((8, 0), (14, 1), (75, 1), (81, 0))[frame])
        graze(deepest * down, lowest: deepest, glide: glide, steps: steps, nod: Course((76, 0), (79, -6), (82, 2), (85, -6), (88, 2), (91, -4), (96, 0))[frame], look: look)
        for (late, bone) in tail {
            turn(bone, lean: 6 * breath(frame / 96 * 2 - late * 0.1), turn: 9 * wave(frame / 96 * 2 - late * 0.1) + 16 * Course((40, 0), (46, 1), (52, -0.8), (58, 0.3), (64, 0))[frame - late * 2])
        }
    }

    // MARK: Sitting

    /// Lets the body turn around the shoulders, with the front legs upright. Animals that are taller than long go down in front as well.
    private mutating func sit(_ angle: Float, tuck: Float) {
        guard let front = frontLegs.first else { return }
        let steepest: Float = 52, drop = max(angle - steepest, 0) / 90 * front.length
        body(up: -drop, lean: -min(angle, steepest), around: SIMD3(middle.x, front.hip.y, front.hip.z))
        for leg in frontLegs { plant(leg, at: Footstep()) }
        for leg in legs {
            // Knees come up beside the body.
            var leg = leg
            if tuck > 0 { leg.bend = .up + forward * 0.5 }
            let hip = ends(of: leg).hip, away = leg.canBend ? leg.length * 0.5 : max(leg.length * leg.length - pow(hip.y - ground, 2), 0).squareRoot()
            plant(leg, at: Footstep(forward: (hip.z + away - leg.ankle.z) * tuck, lift: reach * 0.7 * tuck * (1 - tuck)))
        }
    }

    /// Sits down, wags its tail and looks up with its head at an angle. It stays there until something else happens.
    mutating func animalSit(_ frame: Float) {
        // The back legs are in the way before the body touches the ground.
        let back = core.union(legs.flatMap { part($0.bones[0]) }), deepest = limit("sit") { $0.lower(back, from: 0, to: 110, slack: 0.012) { $0.sit($1, tuck: 1) } }
        let down = Course((0, 0), (4, -0.05), (13, 1), (15, 0.95), (18, 1), (48, 1))[frame], angle = deepest * down
        sit(angle, tuck: Course((0, 0), (4, 0), (12, 1), (48, 1))[frame])
        head(
            lean: min(angle, 52) * 0.92 + Course((0, 0), (4, 12), (12, 10), (17, -10), (24, -5), (48, -5))[frame], turn: Course((20, 0), (28, 9), (48, 9))[frame],
            tilt: Course((18, 0), (24, 15), (36, 15), (42, 10), (48, 10))[frame])
        let wag = Course((12, 0), (17, 1), (40, 1), (47, 0))[frame]
        for (late, bone) in tail {
            let wanted = Course((0, 0), (12, 16), (18, 4), (48, 4))[frame], swing = 30 * wag * wave((frame - 12) / 7 - late * 0.12)
            turn(bone, lean: wanted, turn: swing)
        }
    }
}
