import Foundation
import simd
@testable import Tile3D

/// Everything that moves in the room. Each clip has a length of its own, so the whole hardly ever repeats.
enum RoomMotion {
    static func add(to project: inout Project) {
        project.animate("Cat", "Sleep", frames: 144, sleep)
        project.animate("Fire", "Burn", frames: 60) { set in
            for (index, wait) in [(1, 5), (2, 4), (3, 3)] { flicker("Flame \(index)", frames: 60, wait: wait, reach: 1, seed: UInt64(index * 7), set) }
        }
        project.animate("Candle", "Flicker", frames: 52) { flicker("Flame", frames: 52, wait: 6, reach: 0, seed: 5, $0) }
        project.animate("Candle 2", "Flicker", frames: 68) { flicker("Flame", frames: 68, wait: 7, reach: 0, seed: 9, $0) }
        project.animate("Lantern", "Sway", frames: 96) { set in
            for (frame, angle) in [(0, 0), (24, 5), (48, 0), (72, -5), (96, 0)] as [(Int, Float)] { set("Light", frame, Pose(rotation: turn(angle, .forward)), .smooth) }
        }
        // A breeze from the window lifts the curtains off the wall, one after the other.
        project.animate("Curtains", "Breeze", frames: 132) { set in
            for (part, late) in [("Curtain 1", 0), ("Curtain 2", 9)] {
                for (frame, angle) in [(0, 0.5), (30, 3), (58, 1), (88, 4.5)] as [(Int, Float)] { set(part, frame + late, Pose(rotation: turn(angle, .forward)), .smooth) }
            }
        }
    }

    typealias Setter = (_ part: String, _ frame: Int, _ pose: Pose, _ easing: Easing) -> Void

    private static func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }
    private static func up(_ pixels: Float) -> SIMD3<Float> { .up * pixels / 16 }

    /// A flame of pixels does not bend. It turns over, hops to the side and sinks into the embers, like the pictures of an old game.
    private static func flicker(_ part: String, frames: Int, wait: Int, reach: Int, seed: UInt64, _ set: Setter) {
        var dice = Dice(seed), frame = 0, isTurned = false
        while frame < frames - wait / 2 {
            let hop = frame == 0 ? 0 : dice.roll(-reach...reach), sink = frame == 0 ? 0 : dice.roll(0...(1 + reach))
            set(part, frame, Pose(translation: SIMD3(Float(hop), Float(-sink), 0) / 16, rotation: turn(isTurned ? 180 : 0, .up)), .hold)
            isTurned.toggle()
            frame += wait + dice.roll(0...2)
        }
    }

    /// Two slow breaths. In the second one an ear twitches, and the tail moves in a dream.
    private static func sleep(_ set: Setter) {
        for start in [0, 72] {
            for (frame, rise) in [(0, 0), (26, 0.85), (34, 0.9)] as [(Int, Float)] {
                set("Back", start + frame, Pose(translation: up(rise)), .smooth)
                set("Head", start + frame + 5, Pose(translation: up(rise * 0.35), rotation: turn(-rise * 1.2, .right)), .smooth)
            }
        }
        for (frame, angle) in [(0, 0), (90, 0), (92, -24), (94, 0), (96, -18), (99, 0)] as [(Int, Float)] { set("Ear", frame, Pose(rotation: turn(angle, .forward)), .linear) }
        for (frame, angle) in [(0, 0), (48, 0), (62, 3.5), (74, -1), (92, 0)] as [(Int, Float)] { set("Tail", frame, Pose(rotation: turn(angle, .up)), .smooth) }
    }
}

private extension Project {
    /// Gives an object a clip. Its tracks move parts by their names.
    mutating func animate(_ object: String, _ name: String, frames: Int, _ build: (RoomMotion.Setter) -> Void) {
        guard let index = objects.firstIndex(where: { $0.name == object }) else { return }
        var clip = Clip(name: name, frameCount: frames, framesPerSecond: 24)
        clip.id = UUID(named: "room \(object) \(name)")
        build { part, frame, pose, easing in
            guard let layer = objects[index].layers.first(where: { $0.name == part }) else { return }
            clip.updateTrack(.layer(layer.id)) { $0.setKey(Keyframe(frame: frame, pose: pose, easing: easing)) }
        }
        objects[index].clips = [clip]
    }
}
