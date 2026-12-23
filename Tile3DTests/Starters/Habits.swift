import Foundation
import simd
@testable import Tile3D

/// Something that a thing does all the time, without a beginning or an end. It moves the parts of the thing by their names.
struct Habit {
    typealias Setter = (_ part: String, _ frame: Int, _ pose: Pose, _ easing: Easing) -> Void

    let name: String
    let frames: Int
    let act: (Setter) -> Void

    /// Goes around once. `pose` tells where a part is at an angle from 0 to 2 pi.
    static func around(_ name: String, _ parts: [String], frames: Int = 96, every step: Int = 8, pose: @escaping (_ part: String, _ angle: Float) -> Pose) -> Habit {
        Habit(name: name, frames: frames) { set in
            for part in parts { for frame in stride(from: 0, through: frames, by: step) { set(part, frame, pose(part, Float(frame) / Float(frames) * 2 * .pi), .smooth) } }
        }
    }

    // MARK: Fire

    /// A flame of pixels does not bend. It turns over, hops to the side and sinks into the embers, like the pictures of an old game.
    private static func flicker(_ part: String, frames: Int, wait: Int, reach: Int, along side: SIMD3<Float> = .right, seed: UInt64, _ set: Setter) {
        var dice = Dice(seed), frame = 0, isTurned = false
        while frame < frames - wait / 2 {
            let hop = frame == 0 ? 0 : dice.roll(-reach...reach), sink = frame == 0 ? 0 : dice.roll(0...(1 + reach))
            set(part, frame, Pose(translation: (side * Float(hop) - .up * Float(sink)) / 16, rotation: turn(isTurned ? 180 : 0, .up)), .hold)
            isTurned.toggle()
            frame += wait + dice.roll(0...2)
        }
    }

    /// The flames are called "Flame 1" and so on, from the largest to the smallest one. Every other one can stand across.
    static func burn(_ count: Int = 3, isCrossed: Bool = false) -> Habit {
        Habit(name: "Burn", frames: 60) { set in
            for index in 1...count {
                flicker("Flame \(index)", frames: 60, wait: max(6 - index, 3), reach: 1, along: isCrossed && index % 2 == 0 ? .forward : .right, seed: UInt64(index * 7), set)
            }
        }
    }

    /// Two candles with different lengths never flicker together.
    static func candle(_ frames: Int = 52) -> Habit {
        Habit(name: "Flicker", frames: frames) { flicker("Flame", frames: frames, wait: 6, reach: 0, seed: UInt64(frames), $0) }
    }

    // MARK: Air

    static let sway = Habit(name: "Sway", frames: 96) { set in
        for (frame, angle) in [(0, 0), (24, 5), (48, 0), (72, -5), (96, 0)] as [(Int, Float)] { set("Light", frame, Pose(rotation: turn(angle, .forward)), .smooth) }
    }

    /// Lifts curtains off a wall on the left, one after the other.
    static let breeze = Habit(name: "Breeze", frames: 132) { set in
        for (part, late) in [("Curtain 1", 0), ("Curtain 2", 10)] {
            for (frame, angle) in [(0, 0.5), (30, 3), (58, 1), (88, 4.5)] as [(Int, Float)] { set(part, frame + late, Pose(rotation: turn(angle, .forward)), .smooth) }
        }
    }

    // MARK: The cat

    /// Two slow breaths. In the second one an ear twitches, and the tail moves in a dream.
    static let sleep = Habit(name: "Sleep", frames: 144) { set in
        for start in [0, 72] {
            for (frame, rise) in [(0, 0), (26, 0.85), (34, 0.9)] as [(Int, Float)] {
                set("Back", start + frame, Pose(translation: .up * rise / 16), .smooth)
                set("Head", start + frame + 4, Pose(translation: .up * rise * 0.35 / 16, rotation: turn(-rise * 1.2, .right)), .smooth)
            }
        }
        for (frame, angle) in [(0, 0), (90, 0), (92, -24), (94, 0), (96, -18), (100, 0)] as [(Int, Float)] { set("Ear", frame, Pose(rotation: turn(angle, .forward)), .linear) }
        for (frame, angle) in [(0, 0), (48, 0), (62, -3.5), (74, 1), (92, 0)] as [(Int, Float)] { set("Tail", frame, Pose(rotation: turn(angle, .up)), .smooth) }
    }

    private static func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }
}

extension Project {
    /// Gives a thing a clip for its habit. The name of the scene keeps the ids apart.
    mutating func teach(_ thing: String, _ habit: Habit, in scene: String) {
        guard let index = objects.firstIndex(where: { $0.name == thing }) else { return }
        var clip = Clip(name: habit.name, frameCount: habit.frames, framesPerSecond: 24)
        clip.id = UUID(named: "\(scene) \(thing) \(habit.name)")
        habit.act { part, frame, pose, easing in
            guard let layer = objects[index].layers.first(where: { $0.name == part }) else { return }
            clip.updateTrack(.layer(layer.id)) { $0.setKey(Keyframe(frame: frame, pose: pose, easing: easing)) }
        }
        objects[index].clips = [clip]
    }
}
