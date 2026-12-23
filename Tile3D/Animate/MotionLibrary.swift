import Foundation
import simd

nonisolated extension Puppet {
    /// Swings from -1 to 1 and back once per round.
    func wave(_ phase: Float) -> Float { sin(phase * 2 * .pi) }
    func swing(_ phase: Float) -> Float { cos(phase * 2 * .pi) }
    /// Rises from 0 to 1 and comes back once per round.
    func breath(_ phase: Float) -> Float { 0.5 - 0.5 * swing(phase) }
    func share(_ phase: Float) -> Float { phase - phase.rounded(.down) }
    func smooth(_ t: Float) -> Float { t * t * (3 - 2 * t) }

    /// Legs without a knee cannot make way for each other, so the body rocks from side to side instead.
    var waddles: Bool { !(legs.first?.canBend ?? true) }
}

/// The path of one foot through a step.
nonisolated struct Stride {
    /// Half the length of a step.
    var length: Float
    var lift: Float
    /// The share of the time that the foot is on the ground.
    var ground: Float
    var heel: Float = -18
    var push: Float = 30
    /// How far everything is behind. Runners land close below the body, and push off far behind it.
    var back: Float = 0

    private func share(_ phase: Float) -> Float { phase - phase.rounded(.down) }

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
            forward: -length + 2 * length * u * u * (3 - 2 * u) - back, lift: lift * Course((0, 0), (0.42, 1), (1, 0))[u] + leap,
            toes: Course((0, push), (0.25, push * 1.2), (0.72, heel * 0.4), (1, heel))[u])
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
