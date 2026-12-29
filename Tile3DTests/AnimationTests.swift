import Foundation
import SwiftUI
import simd
import Testing
import UIKit
@testable import Tile3D

private let left = TrackTarget.bone(0), right = TrackTarget.bone(1)

private func clip(_ frames: [TrackTarget: [Int]]) -> Clip {
    var clip = Clip(name: "Test")
    for (target, list) in frames {
        clip.updateTrack(target) { track in
            for frame in list { track.setKey(Keyframe(frame: frame, pose: Pose(translation: SIMD3(Float(frame), 0, 0)))) }
        }
    }
    return clip
}

private func frames(_ clip: Clip, _ target: TrackTarget) -> [Int] { clip.track(target)?.keys.map(\.frame) ?? [] }

struct ClipEditingTests {
    /// Three linked houses play "Wave" together, and Export says so once.
    @Test func namesOfClipsCountOnce() {
        let clips = ["Wave", "Wave", "Turn", "Wave"].map { Clip(name: $0) }
        #expect([Clip](clips.prefix(2)).names == "Wave" && clips.names.components(separatedBy: "Wave").count == 2 && clips.names.contains("Turn"))
    }

    @Test func firstLateKeyKeepsTheStartAtRest() {
        var clip = Clip(name: "Test")
        clip.setPose(Pose(translation: .up), of: left, at: 12)
        #expect(frames(clip, left) == [0, 12])
        #expect(clip.pose(of: left, at: 0).isRest)
        clip.setPose(Pose(translation: .right), of: right, at: 0)
        #expect(frames(clip, right) == [0])
    }

    @Test func newKeyContinuesTheEasingBeforeIt() {
        var clip = clip([left: [0, 10]])
        clip.setEasing(.hold, of: [KeyID(target: left, frame: 0)])
        clip.setPose(.rest, of: left, at: 5)
        #expect(clip.key(KeyID(target: left, frame: 5))?.easing == .hold)
        #expect(clip.easing(of: clip.allKeys) == nil)
    }

    @Test func movingKeysStaysInsideTheClip() {
        var clip = clip([left: [0, 6, 20], right: [6]])
        let column = clip.keys(at: 6)
        #expect(column.count == 2)
        let moved = clip.moveKeys(column, by: 4)
        #expect(moved == clip.keys(at: 10))
        #expect(frames(clip, left) == [0, 10, 20])
        #expect(frames(clip, right) == [10])
        clip.moveKeys([KeyID(target: left, frame: 10), KeyID(target: left, frame: 20)], by: 99)
        #expect(frames(clip, left) == [0, 14, 24])
        clip.moveKeys(clip.allKeys, by: -5)
        #expect(frames(clip, left) == [0, 14, 24])
    }

    @Test func aMovedKeyReplacesTheOneItLandsOn() {
        var clip = clip([left: [0, 4, 8]])
        clip.moveKeys([KeyID(target: left, frame: 4)], by: 4)
        #expect(frames(clip, left) == [0, 8])
        #expect(clip.pose(of: left, at: 8).translation.x == 4)
    }

    @Test func neighborsCanMoveTogether() {
        var clip = clip([left: [3, 4, 5]])
        clip.moveKeys(clip.allKeys, by: 1)
        #expect(clip.track(left)?.keys.map(\.pose.translation.x) == [3, 4, 5])
        #expect(frames(clip, left) == [4, 5, 6])
    }

    @Test func duplicatesLandOnFreeFrames() throws {
        var clip = clip([left: [0, 1, 2]])
        let found = clip.duplicateKeys([KeyID(target: left, frame: 0), KeyID(target: left, frame: 1)])
        let copies = try #require(found)
        #expect(copies.map(\.frame).sorted() == [3, 4])
        var full = Clip(name: "Full", frameCount: 2)
        for frame in 0...2 { full.setPose(.rest, of: left, at: frame) }
        let none = full.duplicateKeys([KeyID(target: left, frame: 1)])
        #expect(none == nil)
    }

    @Test func closingTheLoopRepeatsTheStart() {
        var clip = clip([left: [0, 12]])
        clip.closeLoop()
        #expect(frames(clip, left) == [0, 12, 24])
        #expect(clip.pose(of: left, at: 24) == clip.pose(of: left, at: 0))
    }

    @Test func aWalkCycleLoopsWithoutAJump() {
        let project = Humanoid.project(), walk = Humanoid.walk(in: project)
        #expect(walk.keyFrames == [0, 6, 12, 18, 24])
        for track in walk.tracks { #expect(track.pose(at: 0).matches(track.pose(at: 24))) }
        let leg = Humanoid.bone("Thigh.L", in: project), other = Humanoid.bone("Thigh.R", in: project)
        #expect(walk.pose(of: leg, at: 0).matches(walk.pose(of: other, at: 12).mirrored(across: .right)))
    }

    @Test func removingTheLastKeyRemovesTheTrack() {
        var clip = clip([left: [3], right: [3, 5]])
        clip.removeKeys(clip.keys(at: 3))
        #expect(clip.track(left) == nil)
        #expect(clip.keyFrames == [5])
        #expect(clip.keyFrame(before: 9) == 5)
        #expect(clip.keyFrame(after: 5) == nil)
    }
}

struct FlowTests {
    private func track(_ values: [(Int, Float, Easing)]) -> Track {
        var track = Track(target: left)
        for (frame, value, easing) in values { track.setKey(Keyframe(frame: frame, pose: Pose(translation: SIMD3(value, 0, 0)), easing: easing)) }
        return track
    }

    private func values(_ track: Track, loop: Int? = nil, from start: Double = 0, to end: Double, step: Double = 0.125) -> [Float] {
        stride(from: start, through: end, by: step).map { track.pose(at: $0, loop: loop).translation.x }
    }

    @Test func motionFlowsThroughKeysOnItsWay() {
        // Three keys on a straight line used to stop at the one in the middle.
        let flowing = values(track([(0, 0, .smooth), (8, 1, .smooth), (16, 2, .smooth)]), to: 16)
        let speeds = zip(flowing, flowing.dropFirst()).map { $1 - $0 }
        #expect(speeds[63] > 0.01 && speeds[64] > 0.01 && speeds[0] < 0.003)
        #expect(speeds.allSatisfy { $0 >= 0 })
        // Two keys alone keep the shape they always had.
        let two = track([(0, 0, .smooth), (10, 1, .smooth)])
        for time in 0...10 { let t = Float(time) / 10; #expect(abs(two.pose(at: Double(time)).translation.x - t * t * (3 - 2 * t)) < 1e-5) }
    }

    @Test func motionNeverSwingsPastAKey() {
        let track = track([(0, 0, .smooth), (3, 1, .smooth), (4, 1.02, .smooth), (12, -2, .smooth), (13, -2, .smooth)])
        let all = values(track, to: 13)
        #expect(all.max()! <= 1.0201 && all.min()! >= -2.0001)
        #expect(values(track, from: 12, to: 13).allSatisfy { abs($0 + 2) < 1e-4 })
    }

    @Test func aLoopClosesByItself() {
        let track = track([(3, 0, .smooth), (9, 1, .smooth)])
        #expect(track.pose(at: 0, loop: 12).translation.x == track.pose(at: 12, loop: 12).translation.x)
        let round = values(track, loop: 12, to: 12)
        #expect(zip(round, round.dropFirst()).allSatisfy { abs($1 - $0) < 0.05 })
        // Without a loop the ends stand still.
        #expect(track.pose(at: 0).translation.x == 0 && track.pose(at: 12).translation.x == 1)
        // The way on from the last key is as smooth as the way into the first one.
        let sine = self.track((0..<8).map { ($0 * 3, sin(Float($0) / 8 * 2 * .pi), .smooth) })
        for time in stride(from: 0.0, to: 24, by: 0.5) { #expect(abs(sine.pose(at: time, loop: 24).translation.x - sin(Float(time) / 24 * 2 * .pi)) < 0.06) }
    }

    @Test func easingsBeginAndEndAtTheirKeys() {
        for easing in Easing.allCases {
            #expect(abs(easing.progress(0)) < 1e-5 && abs(easing.progress(1) - 1) < 1e-5)
            for t in stride(from: Float(0), to: 1, by: 0.1) where easing == .easeIn || easing == .easeOut {
                #expect(abs(easing.progress(t) - (1 - easing.reversed.progress(1 - t))) < 1e-5)
            }
        }
        #expect(Easing.overshoot.progress(0.7) > 1 && Easing.easeIn.progress(0.5) < 0.5 && Easing.hold.progress(0.99) == 0)
    }

    @Test func turnsAreEvenAndTakeTheShortWay() {
        var track = Track(target: left)
        for (frame, angle) in [(0, Float(-1.2)), (10, 1.2)] {
            let turn = simd_quatf(angle: angle, axis: .up)
            // The same turn written the other way around must not matter.
            track.setKey(Keyframe(frame: frame, pose: Pose(rotation: frame == 0 ? turn : simd_quatf(vector: -turn.vector)), easing: .smooth))
        }
        #expect(abs(track.pose(at: 5).rotation.angle) < 1e-3)
        for angle in stride(from: Float(-3), through: 3, by: 0.5) {
            let turn = simd_quatf(angle: angle, axis: simd_normalize(SIMD3(1, 2, 3)))
            #expect(abs(dot(simd_quatf(turnVector: turn.turnVector).vector, turn.vector)) > 0.99999)
        }
    }
}

struct RetimingTests {
    @Test func stretchingKeepsTheOtherEnd() {
        let clip = clip([left: [4, 6, 10], right: [6, 20]])
        let keys = clip.keys(at: 4).union(clip.keys(at: 6)).union(clip.keys(at: 10))
        let wide = clip.stretched(keys, from: 4, end: 10, to: 16)
        #expect(Set(wide.keys(keys).map(\.frame)) == [4, 8, 16] && wide.length == 12 && wide.limit == nil)
        #expect(frames(wide.clip, left) == [4, 8, 16] && frames(wide.clip, right) == [8, 20])
        #expect(wide.clip.pose(of: left, at: 8).translation.x == 6)
        // The other way around, the last key stays.
        let early = clip.stretched(keys, from: 10, end: 4, to: 0)
        #expect(frames(early.clip, left) == [0, 3, 10] && frames(early.clip, right) == [3, 20])
    }

    @Test func oddNumbersStayOnWholeFramesInTheirOrder() {
        let clip = clip([left: [0, 3, 7, 10], right: [1, 9]])
        #expect(frames(clip.stretched(clip.allKeys, from: 0, end: 10, to: 15).clip, left) == [0, 5, 11, 15])
        for wanted in 1...24 {
            let result = clip.stretched(clip.allKeys, from: 0, end: 10, to: wanted)
            #expect(result.clip.allKeys.count == 6 && result.keys(clip.allKeys) == result.clip.allKeys && frames(result.clip, left).last == result.length)
            // The poses stay in their order as well.
            #expect(result.clip.track(left)?.keys.map(\.pose.translation.x) == [0, 3, 7, 10])
        }
    }

    @Test func nothingIsEverSqueezedOut() {
        let clip = clip([left: [0, 2, 4, 6], right: [6, 8]])
        let keys = clip.allKeys.filter { $0.target == left }
        let short = clip.stretched(keys, from: 0, end: 6, to: 1)
        #expect(frames(short.clip, left) == [0, 1, 2, 3] && short.limit == .shortest && short.length == 3)
        // Beyond the end of the clip there is nothing.
        let long = clip.stretched(keys, from: 0, end: 6, to: 99)
        #expect(long.length == 24 && long.limit == .longest && frames(long.clip, right) == [6, 8])
        // Keys that are not selected are neither covered nor passed.
        let some = keys.filter { $0.frame < 5 }, next = clip.stretched(some, from: 0, end: 4, to: 20)
        #expect(frames(next.clip, left) == [0, 3, 5, 6] && next.limit == .longest)
        // Whoever goes back gets the same clip again.
        #expect(clip.stretched(some, from: 0, end: 4, to: 4).clip.allKeys == clip.allKeys)
    }

    @Test func crowdedKeysMakeRoomTogether() {
        // Half of these are half a frame apart, and both tracks have a pose at 10 and at 12.
        let clip = clip([left: [0, 10, 11, 12, 13, 24], right: [10, 12]]), half = clip.resized(to: 12, keysFollow: true)
        #expect(half.length == 12 && half.limit == nil)
        #expect(frames(half.clip, left) == [0, 4, 5, 6, 7, 12] && frames(half.clip, right) == [4, 6])
        #expect(half.keys(clip.keys(at: 12)) == half.clip.keys(at: 6))
        // The more of them there are, the sooner it ends.
        let dense = Tile3DTests.clip([left: Array(0...12) + [24]]), least = dense.resized(to: 1, keysFollow: true)
        #expect(least.limit == .shortest && least.length > 18 && least.clip.allKeys.count == 14)
    }

    @Test func noKeyIsFarFromItsPlace() {
        var random = SeededRandom(seed: 60)
        for _ in 0..<60 {
            let length = Int.random(in: 6...40, using: &random)
            func some() -> [Int] { Array(0...length).shuffled(using: &random).prefix(.random(in: 1...length, using: &random)).sorted() }
            var clip = clip([left: some(), right: some(), .bone(2): some()])
            clip.frameCount = length
            var last = Int.max
            for wanted in (1...length * 2).reversed() {
                let result = clip.resized(to: wanted, keysFollow: true), share = Double(result.length) / Double(length)
                #expect(result.clip.allKeys.count == clip.allKeys.count && result.clip.frameCount == result.length)
                // Keys on the same frame are still on the same frame, and in the same order.
                let frames = clip.keyFrames.map { result.frames[$0]! }
                #expect(frames == frames.sorted() && frames.first! >= 0 && frames.last! <= result.length)
                #expect(result.keys(clip.allKeys) == result.clip.allKeys)
                #expect(clip.keyFrames.allSatisfy { abs(Double(result.frames[$0]!) - Double($0) * share) <= 1.0001 })
                // Wherever rounding alone is enough, nothing else happens.
                let rounded = clip.tracks.map { $0.keys.map { Int((Double($0.frame) * share).rounded()) } }
                if rounded.allSatisfy({ Set($0).count == $0.count }) { #expect(result.clip.tracks.map { $0.keys.map(\.frame) } == rounded) }
                // "Shortest" is only said when that is true.
                #expect(result.length <= last && (result.length == wanted || result.length > wanted))
                if result.limit == .shortest { #expect(clip.resized(to: 1, keysFollow: true).length == result.length) }
                last = result.length
            }
        }
    }

    @Test func keysFollowTheLengthOrEndIt() {
        let clip = clip([left: [0, 12, 24], right: [5]])
        #expect(frames(clip.resized(to: 12, keysFollow: true).clip, left) == [0, 6, 12])
        let long = clip.resized(to: 31, keysFollow: true)
        #expect(frames(long.clip, left) == [0, 16, 31] && frames(long.clip, right) == [6] && long.clip.frameCount == 31)
        #expect(clip.resized(to: 0, keysFollow: true).limit == .shortest && clip.resized(to: 0, keysFollow: true).length == 2)
        #expect(clip.resized(to: 9999, keysFollow: true).length == 600 && clip.resized(to: 9999, keysFollow: true).limit == .longest)
        // Without following, there is more room at the end, but never less than the keys need.
        let room = clip.resized(to: 40, keysFollow: false), least = clip.resized(to: 3, keysFollow: false)
        #expect(room.clip.allKeys == clip.allKeys && room.clip.frameCount == 40)
        #expect(least.clip.allKeys == clip.allKeys && least.clip.frameCount == 24 && least.limit == .shortest)
    }

    @Test func aPartCanTakeHalfOrTwiceTheTime() {
        let clip = clip([left: [0, 6, 12, 20], right: [6, 12]])
        #expect(frames(clip.retimed([], by: 2).clip, left) == [0, 12, 24, 40] && clip.retimed([], by: 2).clip.frameCount == 48)
        #expect(frames(clip.retimed(clip.allKeys, by: 0.5).clip, left) == [0, 3, 6, 10])
        // Everything between two frames takes its time, and what follows comes later or earlier.
        let part = clip.allKeys.filter { (6...12).contains($0.frame) }, slow = clip.retimed(part, by: 2), fast = clip.retimed(part, by: 0.5)
        #expect(frames(slow.clip, left) == [0, 6, 18, 26] && frames(slow.clip, right) == [6, 18] && slow.clip.frameCount == 30)
        #expect(frames(fast.clip, left) == [0, 6, 9, 17] && fast.clip.frameCount == 21 && fast.keys(part).map(\.frame).max() == 9)
        // A single track does not push the others around. It takes the room that there is.
        let own = part.filter { $0.target == left }, wide = clip.retimed(own, by: 4)
        #expect(frames(wide.clip, left) == [0, 6, 19, 20] && frames(wide.clip, right) == [6, 12] && wide.limit == .longest && wide.clip.frameCount == 24)
    }

    @Test func aStretchedClipMovesTheSameWay() {
        var clip = clip([left: [0, 6, 14, 24], right: [3, 11, 20]])
        clip.setEasing(.overshoot, of: [KeyID(target: left, frame: 6)])
        clip.setEasing(.easeIn, of: [KeyID(target: right, frame: 11)])
        clip.closeLoop()
        let slow = clip.resized(to: 48, keysFollow: true).clip
        for step in 0...48 {
            for target in [left, right] {
                let old = clip.pose(of: target, at: Double(step) / 2), new = slow.pose(of: target, at: Double(step))
                #expect(simd_distance(old.translation, new.translation) < 1e-4)
            }
        }
        #expect(slow.pose(of: left, at: 0).matches(slow.pose(of: left, at: 48)))
    }

    // MARK: Speed

    @Test func speedOnlyChangesTime() throws {
        var clip = clip([left: [0, 6, 12]])
        let keys = clip.allKeys, normal = clip.duration
        clip.speed = 2
        #expect(clip.duration == normal / 2 && clip.allKeys == keys && clip.frameCount == 24)
        #expect(clip.frame(after: 0.25) == 0.25 * Double(clip.framesPerSecond) * 2)
        #expect(clip.reversed.speed == 2 && clip.retimed([], by: 2).clip.speed == 2)
        let loaded = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(clip))
        #expect(loaded.speed == 2 && loaded.allKeys == keys)
        // Clips from before have none, and nobody knows what other programs write.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(clip)) as? [String: Any])
        json["speed"] = nil
        #expect(try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: json)).speed == 1)
        json["speed"] = 0
        #expect(try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: json)).speed == 0.25)
    }

    @Test func theSliderIsFineAroundNormalSpeed() {
        #expect(SpeedScale.speed(at: -1) == 0.25 && SpeedScale.speed(at: 1) == 4 && SpeedScale.speed(at: 0) == 1)
        for stop in SpeedScale.stops {
            #expect(SpeedScale.speed(at: SpeedScale.place(of: stop) + 0.03) == stop && SpeedScale.speed(at: SpeedScale.place(of: stop) - 0.03) == stop)
        }
        for speed in stride(from: 0.25, through: 4, by: 0.11) where SpeedScale.stops.allSatisfy({ abs(SpeedScale.place(of: $0) - SpeedScale.place(of: speed)) > 0.05 }) {
            #expect(abs(SpeedScale.speed(at: SpeedScale.place(of: speed)) - speed) < 0.006)
        }
        // The same way on the slider means less in the middle than at the end.
        #expect(SpeedScale.speed(at: 0.1) - 1 < (4 - SpeedScale.speed(at: 0.9)) / 4)
        #expect(SpeedScale.title(1.25).hasSuffix("25×") && SpeedScale.title(1) == "1×")
    }

    @Test func reversingPlaysTheSameMotionBackward() {
        var clip = clip([left: [0, 6, 20]])
        clip.loops = false
        clip.setEasing(.easeIn, of: [KeyID(target: left, frame: 0)])
        clip.setEasing(.linear, of: [KeyID(target: left, frame: 6)])
        let back = clip.reversed
        for time in 0...24 { #expect(abs(back.pose(of: left, at: Double(time)).translation.x - clip.pose(of: left, at: Double(24 - time)).translation.x) < 1e-4) }
        #expect(frames(back.reversed, left) == [0, 6, 20])
        #expect(back.reversed.key(KeyID(target: left, frame: 0))?.easing == .easeIn)
    }

    @Test func holdingAPoseKeepsItUntilThePlayhead() {
        var clip = clip([left: [0, 6, 20], right: [6]])
        clip.holdPose(until: 14)
        for time in 6...14 { #expect(abs(clip.pose(of: left, at: Double(time)).translation.x - 6) < 1e-4) }
        #expect(clip.pose(of: left, at: 20).translation.x == 20)
        #expect(frames(clip, left) == [0, 6, 14, 20] && frames(clip, right) == [6, 14])
    }

    @Test func bothEndsOfALoopStayTheSame() {
        var clip = clip([left: [0, 12]])
        clip.closeLoop()
        clip.setPose(Pose(translation: .up), of: left, at: 0)
        #expect(clip.pose(of: left, at: 24).translation == .up)
        clip.setPose(Pose(translation: .right), of: left, at: 24)
        #expect(clip.pose(of: left, at: 0).translation == .right)
        clip.loops = false
        clip.setPose(.rest, of: left, at: 0)
        #expect(clip.pose(of: left, at: 24).translation == .right)
    }

    @Test func swappingSidesTwiceChangesNothing() {
        let project = Humanoid.project(), walk = Humanoid.walk(in: project), other = project.mirrored(walk)
        let leg = Humanoid.bone("Thigh.L", in: project), twin = Humanoid.bone("Thigh.R", in: project)
        #expect(other.pose(of: twin, at: 3).matches(walk.pose(of: leg, at: 3).mirrored(across: .right)))
        #expect(project.mirrored(other).pose(of: leg, at: 3).matches(walk.pose(of: leg, at: 3)))
    }
}

struct MirrorTests {
    @Test func namesHaveTwoSides() {
        #expect(BoneSide.swapped("Arm.L") == "Arm.R")
        #expect(BoneSide.swapped("leg_r") == "leg_l")
        #expect(BoneSide.swapped("Spine") == nil)
    }

    @Test func mirroredPoseMovesTheMirroredPoint() {
        let pose = Pose(translation: SIMD3(1, 2, 3), rotation: simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3(1, 2, 0.5))), scale: SIMD3(1, 2, 1))
        let flip = SIMD3<Float>(-1, 1, 1), point = SIMD3<Float>(0.3, -0.8, 0.6)
        let a = pose.rotation.act(point * pose.scale) + pose.translation
        let b = pose.mirrored(across: .right).rotation.act(point * flip * pose.mirrored(across: .right).scale) + pose.mirrored(across: .right).translation
        #expect(simd_distance(a * flip, b) < 1e-5)
        #expect(pose.mirrored(across: .right).mirrored(across: .right).matches(pose))
    }

    @Test func sidesSwap() {
        let project = Humanoid.project()
        let arm = Humanoid.bone("Upper Arm.L", in: project), other = Humanoid.bone("Upper Arm.R", in: project)
        let spine = Humanoid.bone("Spine", in: project)
        let result = project.mirrored([arm: Pose(translation: .right), other: .rest, spine: Pose(translation: .right)])
        #expect(result[other]?.translation == -.right)
        #expect(result[arm]?.isRest == true)
        #expect(result[spine]?.translation == -.right)
    }
}

struct LimbTests {
    private let arm = [SIMD3<Float>(0, 2, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 0)]

    private func lengths(_ points: [SIMD3<Float>]) -> [Float] { zip(points, points.dropFirst()).map { simd_distance($0, $1) } }

    @Test func twoBonesReachExactly() {
        let target = SIMD3<Float>(0.4, 0.9, 0.7)
        let result = LimbSolver.solve(arm, target: target, bend: .forward)
        #expect(simd_distance(result[2], target) < 1e-4)
        #expect(lengths(result).allSatisfy { abs($0 - 1) < 1e-4 })
        #expect(result[0] == arm[0])
    }

    @Test func aStraightLimbFoldsTowardTheHint() {
        for z in [Float(-0.5), 0, 0.5] {
            let knee = LimbSolver.solve(arm, target: SIMD3(0, 0.6, z), bend: .forward)[1]
            let line = simd_normalize(SIMD3<Float>(0, 0.6, z) - arm[0])
            #expect((knee - arm[0]).across(line).z > 0)
        }
    }

    @Test func outOfReachStretchesStraight() {
        let result = LimbSolver.solve(arm, target: SIMD3(10, 2, 0), bend: .forward)
        #expect(simd_distance(result[2], SIMD3(2, 2, 0)) < 1e-4)
    }

    @Test func threeBonesReach() {
        let tail = [SIMD3<Float>(0, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, -2), SIMD3(0, 0, -3)]
        let target = SIMD3<Float>(1, 1, -1.5)
        let result = LimbSolver.solve(tail, target: target, bend: .up)
        #expect(simd_distance(result[3], target) < 1e-3)
        #expect(lengths(result).allSatisfy { abs($0 - 1) < 1e-3 })
    }

    @Test func limbsStopAtTheBody() {
        let project = Humanoid.project(), skeleton = project.skeleton
        func names(_ name: String) -> [String] {
            guard case .bone(let id) = Humanoid.bone(name, in: project) else { return [] }
            return skeleton.limb(endingAt: id).map(\.name)
        }
        #expect(names("Foot.L") == ["Thigh.L", "Shin.L", "Foot.L"])
        #expect(names("Forearm.R") == ["Upper Arm.R", "Forearm.R"])
        #expect(names("Head") == ["Head"])
    }

    @Test func pullingAFootBendsTheKneeForwardAndKeepsTheFootLevel() throws {
        let project = Humanoid.project(), skeleton = project.skeleton
        guard case .bone(let id) = Humanoid.bone("Foot.L", in: project) else { return }
        let foot = try #require(skeleton.bone(id)), shin = try #require(skeleton.bone(foot.parent))
        // The hips are turned and moved, so the parent space matters too.
        let body = Pose(translation: SIMD3(0.2, -0.1, 0), rotation: simd_quatf(angle: 0.4, axis: .up))
        let hips = try #require(skeleton.bones.first).id
        let start: (Int) -> Pose = { $0 == hips ? body : .rest }
        let before = skeleton.skinMatrices(start)[skeleton.index(of: id)!]
        let target = before.transform(point: foot.tail) + SIMD3(0, 0.4, 0.2)
        let result = skeleton.reach(id, to: target, from: start)
        let after = skeleton.skinMatrices { result[$0] ?? start($0) }
        let footNow = after[skeleton.index(of: id)!], shinNow = after[skeleton.index(of: shin.id)!]
        #expect(simd_distance(footNow.transform(point: foot.tail), target) < 1e-3)
        #expect(simd_distance(footNow.transform(direction: .forward), before.transform(direction: .forward)) < 1e-3)
        let knee = shinNow.transform(point: shin.head) - before.transform(point: shin.head)
        #expect(dot(knee, before.transform(direction: .forward)) > 0.1)
    }
}

struct PoseSpaceTests {
    @Test func turningAndMovingHappenInModelSpace() {
        let parent = simd_float4x4(translation: SIMD3(1, 2, 3), rotation: simd_quatf(angle: 1.1, axis: .up))
        let space = PoseSpace(parent: parent, pivot: SIMD3(0, 1, 0))
        let start = Pose(rotation: simd_quatf(angle: 0.3, axis: .right))
        let moved = space.moved(start, by: SIMD3(0.5, 0, 0))
        #expect(simd_distance(space.center(moved), space.center(start) + SIMD3(0.5, 0, 0)) < 1e-5)
        let turn = simd_quatf(angle: 0.5, axis: .forward)
        let turned = space.turned(start, by: turn)
        let expected = turn.act(space.matrix(start).transform(direction: .right))
        #expect(simd_distance(space.matrix(turned).transform(direction: .right), expected) < 1e-5)
    }

    @Test func movingAPivotKeepsThePoseInPlace() {
        var layer = Humanoid.project(isRigged: false).layers[0]
        let pose = Pose(translation: .right, rotation: simd_quatf(angle: 0.8, axis: .up), scale: SIMD3(1, 2, 1))
        let point = SIMD3<Float>(0.3, 0.7, 0.1), before = layer.matrix(for: pose).transform(point: point)
        let pivot = SIMD3<Float>(0.5, 2, -1), next = layer.pose(pose, afterMovingPivotTo: pivot)
        layer.pivot = pivot
        #expect(simd_distance(layer.matrix(for: next).transform(point: point), before) < 1e-4)
    }

    @Test func aSpotBelongsToItsStrongestBone() {
        var mesh = Mesh()
        mesh.setFace([.zero, .right, .right + .up, .up], uv: Array(repeating: .zero, count: 4), sheet: UUID())
        mesh.updateVertices([0, 3]) { $1.setWeight(1, of: 7) }
        mesh.updateVertices([1, 2]) { $1.setWeight(1, of: 9) }
        #expect(mesh.strongestBone(at: SIMD3(0.2, 0.5, 0), on: 0) == 7)
        #expect(mesh.strongestBone(at: SIMD3(0.8, 0.9, 0), on: 0) == 9)
    }
}

struct TimelineLayoutTests {
    private let layout = TimelineLayout(size: CGSize(width: 1070, height: 200), frameCount: 25)

    @Test func framesRoundTrip() {
        #expect(layout.pointsPerFrame == 40)
        for frame in 0...25 { #expect(layout.frame(at: layout.x(of: frame) + 15) == frame) }
        #expect(layout.frame(at: -50) == 0)
        #expect(layout.frame(at: 5000) == 25)
    }

    @Test func theNearestKeyWins() {
        #expect(layout.key(at: layout.x(of: 5) + 21, in: [5, 6]) == 6)
        #expect(layout.key(at: layout.x(of: 5) + 19, in: [5, 6]) == 5)
        #expect(layout.key(at: layout.x(of: 8), in: [5, 6]) == nil)
    }

    @Test func rowsFollowTheScrollPosition() {
        var layout = layout
        layout.offset.y = 45
        #expect(layout.row(at: 10, rows: 9) == .ruler)
        #expect(layout.row(at: 30, rows: 9) == .summary)
        #expect(layout.row(at: 61, rows: 9) == .track(1))
        #expect(layout.row(at: 180, rows: 3) == nil)
    }

    @Test func zoomKeepsTheTimeUnderTheFingers() {
        var layout = layout
        layout.setZoom(1.6, keeping: 12, at: 500)
        #expect(abs(layout.x(of: 12) - 500) < 0.01)
        layout.setZoom(0.2, keeping: 12, at: 500)
        #expect(layout.zoom == 1)
        #expect(layout.offset.x == 0)
    }

    @Test func aRangeTakesWholeRows() {
        let rows = [[0, 2, 6], [3], [2, 20], [4]]
        func keys(_ from: CGPoint, _ to: CGPoint) -> [Int: [Int]] {
            let start = layout.place(at: from, rows: rows.count)
            return layout.keys(from: start, to: layout.place(at: to, rows: rows.count, staysInTracks: start.row != nil), rows: rows)
        }
        func point(_ frame: Int, _ y: CGFloat) -> CGPoint { CGPoint(x: layout.x(of: frame), y: y) }
        // Along one row, close to its lower edge and not quite straight.
        #expect(keys(point(2, 88), point(6, 84)) == [0: [2, 6]])
        // Down over three rows, and to the left just as well as to the right.
        #expect(keys(point(2, 65), point(6, 125)) == [0: [2, 6], 1: [3], 2: [2]])
        #expect(keys(point(6, 125), point(2, 65)) == [0: [2, 6], 1: [3], 2: [2]])
        // Beyond the last row there is nothing more, and above the first one neither.
        #expect(keys(point(0, 95), point(25, 900)) == [1: [3], 2: [2, 20], 3: [4]])
        #expect(keys(point(2, 95), point(4, 10)) == [0: [2], 1: [3]])
        // The row for all keys stands for every track.
        #expect(keys(point(2, 40), point(4, 180)) == [0: [2], 1: [3], 2: [2], 3: [4]])
        // Everything stays where it is while the timeline scrolls.
        var scrolled = layout
        scrolled.offset = CGPoint(x: 0, y: 30)
        #expect(scrolled.place(at: CGPoint(x: 100, y: 65), rows: 4).row == 1)
    }
}

struct CoveredCameraTests {
    @Test(arguments: [false, true])
    func pickingMatchesTheShrunkScene(isOrthographic: Bool) throws {
        var camera = OrbitCamera(isOrthographic: isOrthographic)
        camera.coveredHeight = 0.3
        let size = CGSize(width: 1200, height: 800), point = SIMD3<Float>(1, 2, 0.5)
        let place = try #require(camera.project(point, in: size))
        let ray = camera.ray(through: place, in: size)
        #expect(simd_length((point - ray.origin).across(ray.direction)) < 1e-2)
        let clip = camera.projectionMatrix(aspect: 1.5) * camera.viewMatrix * SIMD4(point, 1)
        #expect(abs(CGFloat(clip.x / clip.w + 1) * 600 - place.x) < 0.5)
        #expect(abs(CGFloat(1 - clip.y / clip.w) * 400 - place.y) < 0.5)
        // The middle of the scene is in the middle of the free part.
        let middle = try #require(camera.project(camera.target, in: size))
        #expect(abs(middle.y - 280) < 0.5)
    }
}

@MainActor
struct AnimationControllerTests {
    private func editor(isRigged: Bool = true) -> Editor {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: isRigged)))
        editor.mode = .animate
        editor.animation.isAutoKeyOn = true
        // Controllers do not keep their editor alive.
        Self.editors.append(editor)
        return editor
    }

    private static var editors: [Editor] = []

    /// Runs one undoable step the way the main run loop would.
    private func step(_ editor: Editor, _ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private func touch(_ point: SIMD3<Float>, _ editor: Editor, moved: CGPoint = .zero) -> CanvasTouch {
        let size = CGSize(width: 1210, height: 834)
        let place = editor.camera.project(point, in: size)!
        return CanvasTouch(location: CGPoint(x: place.x + moved.x, y: place.y + moved.y), size: size, camera: editor.camera)
    }

    // MARK: Timeline

    /// The timeline with ready made walking, opened so that all tracks fit.
    private func timeline() -> (KeyTimelineView, AnimationController) {
        let project = RigidPartTests.rigged(Body.grown, .person), editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .animate
        Self.editors.append(editor)
        step(editor) { editor.animation.add(.walk) }
        editor.animation.pause()
        let view = KeyTimelineView(animation: editor.animation)
        view.frame = CGRect(x: 0, y: 0, width: 1178, height: 60 + 30 * 14)
        view.layoutIfNeeded()
        return (view, editor.animation)
    }

    /// Where the key of a track is, or a place without one.
    private func place(_ name: String, _ frame: Int, _ view: KeyTimelineView) throws -> CGPoint {
        let row = try #require(view.animation.rows.firstIndex { $0.name == name })
        return CGPoint(x: view.layout.x(of: frame), y: view.layout.middle(of: .track(row)))
    }

    @Test func aHeldFingerSelectsWhatItPasses() throws {
        let (view, animation) = timeline(), spine = try place("Spine", 4, view), clip = animation.shownClip
        func frames(_ name: String) -> [Int] {
            let target = Humanoid.bone(name, in: animation.editor.project)
            return animation.selectedKeys.filter { $0.target == target }.map(\.frame).sorted()
        }
        view.touchDown = CGPoint(x: spine.x + 9, y: spine.y + 6)
        view.beginDrag(afterHold: true)
        // A finger that stays in its row takes the key it held and every one that it passes.
        view.continueDrag(to: CGPoint(x: view.layout.x(of: 15), y: spine.y - 5))
        let row = try #require(clip.track(Humanoid.bone("Spine", in: animation.editor.project))).keys.map(\.frame)
        #expect(frames("Spine") == row.filter { (4...15).contains($0) } && frames("Spine").count > 1 && frames("Head").isEmpty)
        // Down to the next row, and back again.
        let one = animation.selectedKeys
        view.continueDrag(to: CGPoint(x: view.layout.x(of: 15), y: spine.y + 30))
        #expect(!frames("Head").isEmpty && animation.selectedKeys.isSuperset(of: one))
        view.continueDrag(to: CGPoint(x: view.layout.x(of: 15), y: spine.y))
        #expect(animation.selectedKeys == one)
        view.continueDrag(to: spine)
        #expect(animation.selectedKeys == [KeyID(target: Humanoid.bone("Spine", in: animation.editor.project), frame: 4)])
        view.continueDrag(to: CGPoint(x: view.layout.x(of: 15), y: spine.y))
        view.endDrag()
        // Nothing has moved, and nothing went into the history.
        #expect(animation.selectedKeys == one && animation.shownClip.allKeys == clip.allKeys)

        // The curve goes to all of them at once, and is one step.
        let some = try #require(one.min { $0.frame < $1.frame })
        step(animation.editor) { animation.changeClip { $0.setEasing(.linear, of: [some]) } }
        #expect(animation.selectedEasing == nil)
        step(animation.editor) { animation.setSelectedEasing(.overshoot) }
        #expect(animation.selectedEasing == .overshoot && one.allSatisfy { animation.shownClip.key($0)?.easing == .overshoot })
        #expect(animation.shownClip.tracks.flatMap(\.keys).count { $0.easing == .overshoot } == one.count)
        animation.editor.undo()
        #expect(animation.selectedEasing == nil)

        // A tap on an empty place lets go of everything.
        view.tap(at: CGPoint(x: view.layout.x(of: 1), y: spine.y))
        #expect(animation.selectedKeys.isEmpty)
    }

    @Test func holdingKnowsWhatIsBelowTheFinger() throws {
        let (view, animation) = timeline(), keys = animation.shownClip.allKeys, spine = Humanoid.bone("Spine", in: animation.editor.project)
        func drag(from start: CGPoint, to end: CGPoint, afterHold: Bool) {
            view.touchDown = start
            view.beginDrag(afterHold: afterHold)
            view.continueDrag(to: end)
            view.endDrag()
        }
        let first = try place("Spine", 4, view), frame = view.layout.pointsPerFrame
        // Without waiting, the key itself moves.
        step(animation.editor) { drag(from: first, to: CGPoint(x: first.x + frame, y: first.y), afterHold: false) }
        #expect(animation.shownClip.track(spine)?.key(at: 5) != nil && animation.shownClip.track(spine)?.key(at: 4) == nil)
        animation.editor.undo()
        #expect(animation.shownClip.allKeys == keys)
        // One selected key can start a range, but several that are selected move together, also after waiting.
        animation.selectKeys([KeyID(target: spine, frame: 4)])
        drag(from: first, to: CGPoint(x: first.x + 7 * frame, y: first.y), afterHold: true)
        let range = animation.selectedKeys
        #expect(range.count > 1 && animation.shownClip.allKeys == keys)
        step(animation.editor) { drag(from: first, to: CGPoint(x: first.x + frame, y: first.y), afterHold: true) }
        #expect(animation.selectedKeys == Set(range.map { KeyID(target: $0.target, frame: $0.frame + 1) }) && animation.shownClip.allKeys != keys)
        animation.editor.undo()
        // In the row for all keys, a range means all tracks.
        animation.selectKeys([])
        let summary = view.layout.middle(of: .summary)
        drag(from: CGPoint(x: view.layout.x(of: 5), y: summary), to: CGPoint(x: view.layout.x(of: 13), y: summary), afterHold: true)
        #expect(animation.selectedKeys == keys.filter { (5...13).contains($0.frame) })
        // The band between the grips moves everything as well.
        step(animation.editor) { drag(from: CGPoint(x: view.layout.x(of: 9), y: summary), to: CGPoint(x: view.layout.x(of: 10), y: summary), afterHold: false) }
        #expect(animation.selectedKeys.map(\.frame).min() == 7 && animation.shownClip.allKeys != keys)
    }

    @Test func pullingTheEndStretchesTheClip() throws {
        let (view, animation) = timeline(), before = animation.shownClip, frame = view.layout.pointsPerFrame
        let handle = CGPoint(x: view.layout.x(of: 24) + TimelineLayout.endOffset, y: view.layout.middle(of: .summary))
        animation.keysFollowLength = true
        animation.setTime(8)
        step(animation.editor) {
            view.touchDown = CGPoint(x: handle.x + 5, y: handle.y)
            view.beginDrag()
            // Far too short, back to where it was, and then to three quarters.
            view.continueDrag(to: CGPoint(x: handle.x - 23 * frame, y: handle.y))
            #expect(animation.stretch?.limit == .shortest && animation.shownClip.allKeys.count == before.allKeys.count)
            view.layoutIfNeeded()
            view.continueDrag(to: CGPoint(x: handle.x + 5, y: handle.y))
            #expect(animation.shownClip.allKeys == before.allKeys && animation.shownClip.frameCount == 24)
            view.continueDrag(to: CGPoint(x: handle.x + 5 - 6 * frame, y: handle.y))
            #expect(animation.stretch?.text.hasPrefix("18 Frames") == true && animation.stretch?.share == 0.75)
            view.endDrag()
        }
        #expect(animation.shownClip.frameCount == 18 && animation.time == 6 && animation.stretch == nil && animation.editor.canUndo)
        #expect(animation.shownClip.allKeys == before.resized(to: 18, keysFollow: true).clip.allKeys)
        animation.editor.undo()
        #expect(animation.shownClip.allKeys == before.allKeys && animation.shownClip.frameCount == 24)

        // Without following, the same drag only makes room.
        animation.keysFollowLength = false
        defer { animation.keysFollowLength = true }
        step(animation.editor) { animation.setLength(40, from: animation.state) }
        #expect(animation.shownClip.frameCount == 40 && animation.shownClip.allKeys == before.allKeys)
    }

    @Test func halfTheTimeIsOneStep() {
        let (view, animation) = timeline(), before = animation.shownClip
        animation.setTime(12)
        step(animation.editor) { animation.retime(by: 0.5) }
        #expect(animation.shownClip.frameCount == 12 && animation.time == 6 && animation.editor.notice != nil)
        // Where there is no room left, nothing happens, and there is nothing to undo.
        step(animation.editor) { animation.setLength(1, from: animation.state) }
        let shortest = animation.shownClip.allKeys
        animation.retime(by: 0.5)
        #expect(animation.shownClip.allKeys == shortest && shortest.count == before.allKeys.count)
        animation.editor.undo()
        animation.editor.undo()
        #expect(animation.shownClip.allKeys == before.allKeys && animation.shownClip.frameCount == 24)
        // A single moment cannot take more or less time.
        animation.selectKeys(animation.shownClip.keys(at: 0))
        #expect(!animation.canRetime && view.animation === animation)
    }

    @Test func thePlayheadStaysWithItsPose() {
        let (_, animation) = timeline()
        animation.setTime(8)
        animation.selectKeys(animation.shownClip.keys(at: 8))
        animation.beginLengthDrag()
        // One frame after the other, as a slow finger does.
        for length in (12...24).reversed() { animation.dragLength(to: length) }
        #expect(animation.time == 4 && animation.selectedKeys == animation.shownClip.keys(at: 4))
        for length in 12...60 { animation.dragLength(to: length) }
        #expect(animation.time == 20 && animation.selectedKeys == animation.shownClip.keys(at: 20))
        animation.dragLength(to: 24)
        #expect(animation.time == 8)
        animation.dragLength(to: 30)
        animation.cancelKeyDrag()
        #expect(animation.time == 8 && animation.shownClip.frameCount == 24 && animation.selectedKeys == animation.shownClip.keys(at: 8))
    }

    @Test func loopingIsOneStep() {
        let (_, animation) = timeline(), editor = animation.editor
        animation.setTime(7)
        step(editor) { animation.setLoops(false) }
        #expect(!animation.shownClip.loops && animation.time == 7)
        editor.undo()
        #expect(animation.shownClip.loops)
        // Where nothing moves yet, there is nothing to switch, and no clip appears because of it.
        let still = self.editor()
        still.animation.setLoops(false)
        #expect(still.project.clips.isEmpty)
    }

    @Test(arguments: [(900.0, 160.0, 356.0), (600, 230, 182), (440, 142, 160)]) func theMiddleGivesWay(width: Double, right: Double, middle: Double) async throws {
        final class Places { var frames: [Int: CGRect] = [:] }
        let places = Places(), widths = [160, 188, right]
        let row = MiddleLayout {
            ForEach(0..<3, id: \.self) { index in
                Color.red.frame(width: widths[index], height: 40).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places.frames[index] = $0 }
            }
        }
        let host = UIHostingController(rootView: row.frame(width: width, height: 46))
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: width, height: 46)
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        for _ in 0..<50 where places.frames.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(places.frames[0]?.minX == 0 && places.frames[2]?.maxX == CGFloat(width))
        // In the middle, or as close to it as the right side allows, but never on top of the left side.
        #expect(places.frames[1]?.minX == CGFloat(middle))
        window.isHidden = true
    }

    @Test func aDragOnTheSpeedIsOneStep() {
        let (_, animation) = timeline(), editor = animation.editor, keys = animation.shownClip.allKeys
        animation.setTime(6)
        step(editor) {
            animation.beginSpeedDrag()
            for speed in [1.1, 1.7, 3, 2] { animation.setSpeed(speed) }
            animation.endSpeedDrag()
        }
        #expect(animation.shownClip.speed == 2 && animation.shownClip.allKeys == keys && animation.time == 6 && animation.sceneTime == 0.125)
        editor.undo()
        #expect(animation.shownClip.speed == 1)
        editor.redo()
        #expect(animation.shownClip.speed == 2)
    }

    @Test func aClosedProjectLeavesNothingRunning() async throws {
        var controllers: [any CanvasController] = []
        weak var closed: Editor?
        do {
            let editor = Editor(document: ProjectDocument(project: RigidPartTests.rigged(Body.grown, .person)))
            editor.mode = .animate
            editor.animation.add(.walk)
            var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
            editor.animation.decorate(&frame, size: CGSize(width: 1100, height: 800))
            editor.rigging.updateWeights()
            #expect(editor.animation.isPlaying && editor.rigging.isWeighting)
            // A view that is on its way out may still hold on to these.
            controllers = [editor.animation, editor.rigging]
            closed = editor
        }
        try await Task.sleep(for: .milliseconds(400))
        #expect(closed == nil && controllers.count == 2)
    }

    @Test func pullingAHandMakesAClipAndUndoRemovesIt() throws {
        let editor = editor(), animation = editor.animation!
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        #expect(animation.canGrab(touch(hand, editor)))
        step(editor) {
            animation.beginStroke(touch(hand, editor))
            animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 20, y: -60)))
            animation.endStroke()
        }
        #expect(editor.project.clips.count == 1)
        #expect(editor.project.clips[0].tracks.count == 2)
        #expect(animation.selection == .bone(id))
        editor.undo()
        #expect(editor.project.clips.isEmpty)
        #expect(animation.clip == nil)
        editor.redo()
        #expect(editor.project.clips.count == 1)
    }

    @Test func withoutAutoKeysAPoseWaitsForTheButton() throws {
        let editor = editor(), animation = editor.animation!
        animation.isAutoKeyOn = false
        defer { animation.isAutoKeyOn = true }
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        animation.beginStroke(touch(hand, editor))
        animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 20, y: -60)))
        animation.endStroke()
        #expect(editor.project.clips.isEmpty)
        #expect(animation.hasLoosePose)
        step(editor) { animation.addKey() }
        #expect(!animation.hasLoosePose)
        #expect(editor.project.clips.first?.tracks.count == 2)
    }

    @Test func tappingTheModelPicksTheBoneThere() {
        let editor = editor(), animation = editor.animation!
        // The outer edge of the left upper arm, away from the bone in its middle.
        animation.tap(touch(SIMD3(1.0, 2.4, 0.25), editor))
        #expect(animation.selection == Humanoid.bone("Upper Arm.L", in: editor.project))
        animation.tap(CanvasTouch(location: CGPoint(x: 5, y: 5), size: CGSize(width: 1210, height: 834), camera: editor.camera))
        #expect(animation.selection == nil)
    }

    @Test func aHeadWithEyesIsPulledAtItsTop() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(StarterScene.hero.open()))), animation = editor.animation!
        editor.mode = .animate
        let skeleton = editor.project.skeleton
        func bone(_ name: String) throws -> Bone { try #require(skeleton.bones.first { $0.name == name }) }
        let head = try bone("Head"), lids = try bone("Eyelids"), hand = try bone("Hand.R")
        #expect(skeleton.limb(endingAt: lids.id).map(\.name) == ["Eyelids"] && skeleton.limb(endingAt: head.id).map(\.name) == ["Head"])
        #expect(skeleton.limb(endingAt: hand.id).map(\.name) == ["Upper Arm.R", "Forearm.R", "Hand.R"])
        let handles = animation.handles([:])
        #expect(handles.first { $0.bone == head.id }?.kind == .end(bone: head.id) && handles.first { $0.bone == head.id }?.place == head.tail)
        // Every arm and leg has its two joints and its end, every scarf the same, and then there are the head, the lids and the body.
        #expect(handles.count == 6 * 3 + 3)
    }

    /// A sword goes where the hand goes, and so do the tools that move it.
    @Test func layersAreHeldWhereTheirBonesTookThem() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(StarterScene.hero.open()))), animation = editor.animation!
        editor.mode = .animate
        editor.camera.frame(try #require(editor.project.sceneBounds))
        let sword = try #require(editor.project.layers.first { $0.name == "Sword" }), size = CGSize(width: 1210, height: 834)
        #expect(animation.carrier(of: sword)?.isAlone == true)
        /// The middle of all corners, wherever they are now.
        func middle() -> SIMD3<Float> {
            let pose = animation.currentPose, bones = Dictionary(uniqueKeysWithValues: animation.matrices(pose).map { (Int32($0.key), $0.value) })
            let place = editor.project.layerMatrices { pose(.layer($0)) }[sword.id] ?? .identity
            let corners = RigidParts.mesh(of: sword).posed(bones, layer: place).vertices.map(\.position)
            return corners.reduce(.zero, +) / Float(corners.count)
        }
        let rest = sword.mesh.vertices.map(\.position).reduce(.zero, +) / Float(sword.mesh.vertices.count)
        #expect(simd_distance(middle(), rest) > 0.2)

        // It turns around its own middle, which stays where it is.
        animation.select(.layer(sword.id))
        animation.tool = .rotate
        let before = middle(), center = try #require(animation.gizmo).center, start = try #require(editor.camera.project(before, in: size))
        #expect(simd_distance(center, before) < 0.25)
        animation.beginStroke(CanvasTouch(location: start, size: size, camera: editor.camera))
        animation.moveStroke(CanvasTouch(location: CGPoint(x: start.x + 70, y: start.y + 40), size: size, camera: editor.camera))
        animation.endStroke()
        #expect(!animation.currentPose(.layer(sword.id)).isRest)
        #expect(simd_distance(try #require(animation.gizmo).center, center) < 1e-3)
        #expect(abs(simd_distance(middle(), center) - simd_distance(before, center)) < 1e-3)

        // Moving its middle moves all of it just as far.
        animation.tool = .move
        let from = middle(), handle = try #require(editor.camera.project(center, in: size))
        animation.beginStroke(CanvasTouch(location: handle, size: size, camera: editor.camera))
        animation.moveStroke(CanvasTouch(location: CGPoint(x: handle.x - 60, y: handle.y), size: size, camera: editor.camera))
        animation.endStroke()
        let way = try #require(animation.gizmo).center - center
        #expect(simd_length(way) > 0.05 && simd_distance(middle() - from, way) < 1e-3)

        // Another pivot changes nothing that can be seen.
        animation.tool = .pivot
        let still = middle(), pivot = try #require(animation.gizmo).center, spot = try #require(editor.camera.project(pivot, in: size))
        animation.beginStroke(CanvasTouch(location: spot, size: size, camera: editor.camera))
        animation.moveStroke(CanvasTouch(location: CGPoint(x: spot.x + 50, y: spot.y + 20), size: size, camera: editor.camera))
        animation.endStroke()
        #expect(simd_distance(try #require(animation.gizmo).center, pivot) > 0.05 && simd_distance(middle(), still) < 2e-3)
    }

    @Test func whatIsInFrontIsTakenFirst() throws {
        let project = RigidPartTests.rigged(Body.grown, .person), editor = Editor(document: ProjectDocument(project: project)), animation = editor.animation!
        editor.mode = .animate
        // From its left side, the left hand hides the right one.
        (editor.camera.yaw, editor.camera.pitch, editor.camera.distance) = (.pi / 2 - 0.02, 0, 9)
        func hand(_ name: String) throws -> Bone { try #require(project.skeleton.bones.first { $0.name == name }) }
        let near = try hand("Forearm.L"), far = try hand("Forearm.R"), touch = touch(far.tail, editor)
        let gap = editor.camera.project(near.tail, in: touch.size).map { hypot($0.x - touch.location.x, $0.y - touch.location.y) }!
        #expect(gap > 1 && gap < 12)
        #expect(animation.nearestHandle(touch)?.handle.bone == near.id)
        // From the other side it is the other way around, and with room between them the finger decides.
        editor.camera.yaw = -.pi / 2 + 0.02
        #expect(animation.nearestHandle(self.touch(near.tail, editor))?.handle.bone == far.id)
        editor.camera.yaw = 0.3
        #expect(animation.nearestHandle(self.touch(near.tail, editor))?.handle.bone == near.id)
        #expect(animation.nearestHandle(self.touch(far.tail, editor))?.handle.bone == far.id)
    }

    @Test func layersAnimateWithoutARig() {
        let editor = editor(isRigged: false), animation = editor.animation!
        let head = editor.project.layers.last!
        animation.tap(touch(head.pivotPoint, editor))
        #expect(animation.selection == .layer(head.id))
        #expect(animation.tools.contains(.pivot))
        animation.setTime(6)
        step(editor) { animation.addKey() }
        #expect(editor.project.clips.first?.keyFrames == [0, 6])
    }

    @Test func mirroringAPulledHandCopiesTheWholeArm() throws {
        let editor = editor(), animation = editor.animation!
        let arm = Humanoid.bone("Upper Arm.L", in: editor.project), other = Humanoid.bone("Upper Arm.R", in: editor.project)
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        step(editor) {
            animation.beginStroke(touch(hand, editor))
            animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 30, y: -90)))
            animation.endStroke()
        }
        #expect(animation.canMirrorSelection)
        step(editor) { animation.mirrorSelection() }
        let clip = animation.shownClip
        #expect(clip.pose(of: other, at: 0).matches(clip.pose(of: arm, at: 0).mirrored(across: .right)))
        #expect(!clip.pose(of: other, at: 0).isRest)
    }

    @Test func aCopiedPoseAlsoBringsPartsBackToRest() {
        let editor = editor(), animation = editor.animation!
        animation.copyPose()
        #expect(animation.canPastePose)
        animation.select(Humanoid.bone("Head", in: editor.project))
        animation.setTime(4)
        step(editor) { animation.addKey() }
        animation.setTime(8)
        step(editor) { animation.pastePose() }
        // Only the head has ever moved, so only the head gets a key.
        #expect(animation.shownClip.tracks.count == 1)
        #expect(animation.shownClip.keyFrames == [0, 4, 8])
    }

    @Test func draggingKeysIsOneUndoStep() {
        let editor = editor(), animation = editor.animation!
        animation.setTime(6)
        step(editor) { animation.keyWholePose() }
        step(editor) {
            animation.beginKeyDrag(animation.shownClip.keys(at: 6))
            for offset in 1...5 { animation.dragKeys(by: offset) }
            #expect(animation.keyDragOffset == 5)
            animation.endKeyDrag()
        }
        #expect(animation.shownClip.keyFrames == [0, 11])
        editor.undo()
        #expect(animation.shownClip.keyFrames == [0, 6])
        #expect(animation.selectedKeys.isEmpty)
    }

    private func bone(_ name: String, _ editor: Editor) -> Bone { editor.project.skeleton.bones.first { $0.name == name }! }

    /// Where a point of a bone is in the pose that is shown.
    private func place(_ point: KeyPath<Bone, SIMD3<Float>>, of name: String, _ editor: Editor) -> SIMD3<Float> {
        let bone = bone(name, editor)
        return editor.animation.matrices(editor.animation.currentPose)[bone.id]!.transform(point: bone[keyPath: point])
    }

    private func drag(_ from: SIMD3<Float>, by offset: CGPoint, _ editor: Editor) {
        step(editor) {
            editor.animation.beginStroke(touch(from, editor))
            for share in [0.3, 0.7, 1] { editor.animation.moveStroke(touch(from, editor, moved: CGPoint(x: offset.x * share, y: offset.y * share))) }
            editor.animation.endStroke()
        }
    }

    @Test func theBodyMovesOverFeetThatStay() {
        let editor = editor(), animation = editor.animation!
        #expect(animation.pins == [bone("Foot.L", editor).id, bone("Foot.R", editor).id])
        let hips = place(\.head, of: "Hips", editor), foot = place(\.tail, of: "Foot.L", editor), knee = place(\.head, of: "Shin.L", editor)
        #expect(animation.canGrab(touch(hips, editor)))
        drag(hips, by: CGPoint(x: 0, y: 30), editor)
        #expect(place(\.head, of: "Hips", editor).y < hips.y - 0.1)
        #expect(simd_distance(place(\.tail, of: "Foot.L", editor), foot) < 0.01)
        // The knees go forward to make room.
        #expect(place(\.head, of: "Shin.L", editor).z > knee.z + 0.1)
        editor.undo()
        #expect(simd_distance(place(\.head, of: "Hips", editor), hips) < 1e-4 && editor.project.clips.isEmpty)

        animation.select(.bone(bone("Shin.L", editor).id))
        #expect(animation.canPin && animation.isPinned)
        animation.togglePin()
        #expect(!animation.isPinned)
        drag(hips, by: CGPoint(x: 0, y: 30), editor)
        #expect(place(\.tail, of: "Foot.L", editor).y < foot.y - 0.1)
        #expect(simd_distance(place(\.tail, of: "Foot.R", editor), foot * SIMD3(-1, 1, 1)) < 0.01)
    }

    @Test func pullingAnElbowLeavesTheHandNearby() {
        let editor = editor()
        let elbow = place(\.head, of: "Forearm.L", editor), hand = place(\.tail, of: "Forearm.L", editor)
        #expect(editor.animation.canGrab(touch(elbow, editor)))
        drag(elbow, by: CGPoint(x: 60, y: -20), editor)
        #expect(simd_distance(place(\.head, of: "Forearm.L", editor), elbow) > 0.2)
        #expect(simd_distance(place(\.tail, of: "Forearm.L", editor), hand) < 0.45)
        #expect(simd_distance(place(\.tail, of: "Upper Arm.L", editor), place(\.head, of: "Forearm.L", editor)) < 1e-3)
        // The shoulder is not moved by any of this.
        #expect(place(\.head, of: "Upper Arm.L", editor) == bone("Upper Arm.L", editor).head)
    }

    @Test func aLayerTurnsInTheSpaceOfItsParent() throws {
        let editor = editor(isRigged: false), animation = editor.animation!
        func id(_ name: String) -> UUID { editor.project.layers.first { $0.name == name }!.id }
        let turn = simd_quatf(angle: -.pi / 2, axis: .right)
        step(editor) {
            editor.moveLayers([id("Forearm.L")], under: id("Upper Arm.L"), above: nil)
            animation.changeClip { $0.setPose(Pose(rotation: turn), of: .layer(id("Upper Arm.L")), at: 0) }
        }
        animation.select(.layer(id("Forearm.L")))
        let pivot = editor.project.layers[editor.project.layerIndex(id("Forearm.L"))!].pivotPoint
        let arm = editor.project.layerMatrices { animation.currentPose(.layer($0)) }[id("Upper Arm.L")]!
        // The handles sit where the arm has taken the elbow.
        #expect(simd_distance(try #require(animation.gizmo).center, arm.transform(point: pivot)) < 1e-4)
        animation.tool = .pivot
        let before = editor.project.layerMatrices { animation.currentPose(.layer($0)) }[id("Forearm.L")]!
        let center = animation.gizmo!.center
        drag(center, by: CGPoint(x: 25, y: 10), editor)
        #expect(simd_distance(animation.gizmo!.center, center) > 0.05)
        let after = editor.project.layerMatrices { animation.currentPose(.layer($0)) }[id("Forearm.L")]!
        for point in [SIMD3<Float>.zero, .up, .right] { #expect(simd_distance(before.transform(point: point), after.transform(point: point)) < 1e-3) }
    }

    @Test func readyMadeMotionBecomesANormalClip() {
        let editor = editor(), animation = editor.animation!
        step(editor) { animation.add(.walk) }
        #expect(animation.isPlaying && animation.clips.map(\.name) == ["Walk"])
        step(editor) { animation.add(.walk) }
        #expect(animation.clips.map(\.name) == ["Walk", "Walk 2"])
        animation.setTime(6)
        #expect(!animation.isPlaying)
        let count = animation.shownClip.track(Humanoid.bone("Thigh.L", in: editor.project))!.keys.count
        step(editor) { animation.reverseClip() }
        #expect(animation.shownClip.track(Humanoid.bone("Thigh.L", in: editor.project))!.keys.count == count)
        step(editor) { animation.mirrorClip() }
        step(editor) { animation.deleteClip() }
        #expect(animation.clip?.name == "Walk")
    }

    @Test func aPoseCanBePastedForTheOtherSide() {
        let editor = editor(), animation = editor.animation!
        let hand = place(\.tail, of: "Forearm.L", editor)
        drag(hand, by: CGPoint(x: 40, y: -80), editor)
        let left = place(\.tail, of: "Forearm.L", editor)
        animation.copyPose()
        animation.setTime(12)
        step(editor) { animation.pastePose(isMirrored: true) }
        #expect(simd_distance(place(\.tail, of: "Forearm.R", editor), left * SIMD3(-1, 1, 1)) < 1e-3)
        #expect(simd_distance(place(\.tail, of: "Forearm.L", editor), hand) < 1e-3)
        #expect(animation.newestKeys.frame == 12)
        animation.setTime(18)
        step(editor) { animation.holdPose() }
        animation.setTime(15)
        #expect(simd_distance(place(\.tail, of: "Forearm.R", editor), left * SIMD3(-1, 1, 1)) < 1e-3)
    }

    @Test func ghostsAreLayersOfTheirOwn() throws {
        let editor = editor(), animation = editor.animation!
        step(editor) { animation.add(.walk) }
        animation.setTime(5)
        animation.showsGhosts = true
        defer { animation.showsGhosts = false }
        var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection()))
        animation.decorate(&frame, size: CGSize(width: 1000, height: 800))
        let bones = editor.project.skeleton.bones.count
        #expect(frame.project.layers.count == 5)
        #expect(frame.project.skeleton.bones.count == bones * 3 && frame.bones?.count == bones * 3)
        #expect(Set(frame.project.skeleton.bones.map(\.id)).count == bones * 3)
        let known = Set(frame.project.skeleton.bones.suffix(bones * 2).map { Int32($0.id) })
        for layer in frame.project.layers.dropFirst() { #expect(layer.mesh.vertices.allSatisfy { known.contains($0.bones[0]) }) }
        // Drawing again takes the same meshes.
        var again = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection()))
        animation.decorate(&again, size: CGSize(width: 1000, height: 800))
        #expect(again.project.layers.map(\.mesh.revision) == frame.project.layers.map(\.mesh.revision))
    }

    @Test func everySymbolExists() {
        let symbols = PoseTool.allCases.map(\.symbol) + RigTool.allCases.map(\.symbol) + SkeletonKind.allCases.map(\.symbol) + [
            "backward.end.fill", "play.fill", "pause.fill", "forward.end.fill", "plus.diamond", "plus.diamond.fill", "timer", "record.circle",
            "document.on.document", "document.on.clipboard", "arrow.left.arrow.right", "arrow.counterclockwise", "pin", "pin.fill", "figure.walk.motion",
            "square.on.square.dashed", "arrow.right.to.line", "point.topleft.down.to.point.bottomright.curvepath", "arrow.uturn.backward",
            "arrow.trianglehead.clockwise.rotate.90", "circle.dashed", "arrow.up.left", "checkmark.square", "arrow.left.and.right.righttriangle.left.righttriangle.right"
        ]
        for symbol in symbols { #expect(UIImage(systemName: symbol) != nil, "\(symbol)") }
    }
}

/// A small figure made of blocks for trying out animation.
enum Humanoid {
    struct Part {
        var name: String
        var corner: SIMD3<Float>
        var size: SIMD3<Float>
        var tile: Int
    }

    /// Parts are named after the bone that moves them. The left side is at positive x.
    static let parts: [Part] = {
        let sides: [Part] = [(1, "L"), (-1, "R")].flatMap { side, letter -> [Part] in
            func part(_ name: String, _ x: Float, _ y: Float, _ z: Float, _ size: SIMD3<Float>, _ tile: Int) -> Part {
                Part(name: "\(name).\(letter)", corner: SIMD3(side > 0 ? x : -x - size.x, y, z), size: size, tile: tile)
            }
            return [
                part("Thigh", 0, 0.75, -0.25, SIMD3(0.5, 0.75, 0.5), 24),
                part("Shin", 0, 0.25, -0.25, SIMD3(0.5, 0.5, 0.5), 24),
                part("Foot", 0, 0, -0.25, SIMD3(0.5, 0.25, 0.75), 41),
                part("Upper Arm", 0.5, 2, -0.25, SIMD3(0.5, 0.75, 0.5), 16),
                part("Forearm", 0.5, 1.25, -0.25, SIMD3(0.5, 0.75, 0.5), 3)
            ]
        }
        return [
            Part(name: "Hips", corner: SIMD3(-0.5, 1.5, -0.25), size: SIMD3(1, 0.25, 0.5), tile: 24),
            Part(name: "Spine", corner: SIMD3(-0.5, 1.75, -0.25), size: SIMD3(1, 1, 0.5), tile: 16)
        ] + sides + [Part(name: "Head", corner: SIMD3(-0.5, 2.75, -0.5), size: SIMD3(1, 1, 1), tile: 3)]
    }()

    static func project(isRigged: Bool = true) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0]
        func mesh(_ part: Part, bone: Int?) -> Mesh {
            let x = Float(part.tile % 8) * 16, y = Float(part.tile / 8) * 16
            var mesh = Mesh()
            mesh.addBlock(
                at: .zero, size: 1, uv: { _ in [SIMD2(x, y + 16), SIMD2(x + 16, y + 16), SIMD2(x + 16, y), SIMD2(x, y)] }, sheet: sheet.id)
            mesh.updateVertices(mesh.vertices.indices) { _, vertex in
                vertex.position = part.corner + vertex.position * part.size
                if let bone { vertex.setWeight(1, of: bone) }
            }
            return mesh
        }
        guard isRigged else {
            project.layers = parts.map { part in
                var layer = ModelLayer(name: part.name)
                layer.mesh = mesh(part, bone: nil)
                return layer
            }
            return project
        }
        var skeleton = Skeleton()
        let hips = skeleton.add(name: "Hips", parent: nil, head: SIMD3(0, 1.5, 0), tail: SIMD3(0, 1.75, 0))
        let spine = skeleton.add(name: "Spine", parent: hips, head: SIMD3(0, 1.75, 0), tail: SIMD3(0, 2.75, 0))
        skeleton.add(name: "Head", parent: spine, head: SIMD3(0, 2.75, 0), tail: SIMD3(0, 3.75, 0))
        for (side, letter) in [(Float(1), "L"), (-1, "R")] {
            let arm = skeleton.add(name: "Upper Arm.\(letter)", parent: spine, head: SIMD3(0.75 * side, 2.6, 0), tail: SIMD3(0.75 * side, 2, 0))
            skeleton.add(name: "Forearm.\(letter)", parent: arm, head: SIMD3(0.75 * side, 2, 0), tail: SIMD3(0.75 * side, 1.25, 0))
        }
        for (side, letter) in [(Float(1), "L"), (-1, "R")] {
            let thigh = skeleton.add(name: "Thigh.\(letter)", parent: hips, head: SIMD3(0.25 * side, 1.5, 0), tail: SIMD3(0.25 * side, 0.75, 0))
            let shin = skeleton.add(name: "Shin.\(letter)", parent: thigh, head: SIMD3(0.25 * side, 0.75, 0), tail: SIMD3(0.25 * side, 0.2, 0))
            skeleton.add(name: "Foot.\(letter)", parent: shin, head: SIMD3(0.25 * side, 0.2, 0), tail: SIMD3(0.25 * side, 0.1, 0.45))
        }
        project.skeleton = skeleton
        var body = Mesh()
        for part in parts { body.append(mesh(part, bone: skeleton.bones.first { $0.name == part.name }?.id)) }
        project.layers[0].mesh = body
        return project
    }

    /// Two steps that loop. The second one is the first one mirrored.
    static func walk(in project: Project) -> Clip {
        func turn(_ angle: Float) -> Pose { Pose(rotation: simd_quatf(angle: angle, axis: .right)) }
        func poses(_ angles: [String: Float], lift: Float) -> [TrackTarget: Pose] {
            var result = Dictionary(uniqueKeysWithValues: angles.map { (bone($0.key, in: project), turn($0.value)) })
            result[bone("Hips", in: project)] = Pose(translation: SIMD3(0, lift, 0))
            return result
        }
        let stride = poses(
            ["Thigh.L": -0.6, "Shin.L": 0.15, "Thigh.R": 0.5, "Shin.R": 0.35, "Upper Arm.L": 0.6, "Upper Arm.R": -0.6, "Forearm.L": -0.2, "Forearm.R": -0.5],
            lift: -0.12)
        let pass = poses(
            ["Thigh.L": 0, "Shin.L": 0, "Thigh.R": -0.5, "Shin.R": 0.9, "Upper Arm.L": 0, "Upper Arm.R": 0, "Forearm.L": -0.3, "Forearm.R": -0.3],
            lift: 0)
        var clip = Clip(name: "Walk")
        for (frame, pose) in [(0, stride), (6, pass), (12, project.mirrored(stride)), (18, project.mirrored(pass))] {
            for (target, value) in pose { clip.setPose(value, of: target, at: frame) }
        }
        clip.closeLoop()
        return clip
    }

    static func bone(_ name: String, in project: Project) -> TrackTarget {
        .bone(project.skeleton.bones.first { $0.name == name }!.id)
    }

    /// Puts sample projects into the app's folder on the simulator. Run with TEST_RUNNER_SAVE_SAMPLES=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAVE_SAMPLES"] != nil))
    static func saveSamples() throws {
        var walking = project()
        walking.clips = [walk(in: walking)]
        for (name, project) in [("Figure", project()), ("Figure Layers", project(isRigged: false)), ("Figure Walk", walking)] {
            let url = URL.documentsDirectory.appending(path: "\(name).tile3d")
            try ProjectPackage.write(project).write(to: url, options: .atomic, originalContentsURL: nil)
        }
    }
}

extension Clip {
    /// Repeats the first pose on the last frame, so that a loop has no jump.
    mutating func closeLoop() {
        let end = frameCount
        for target in tracks.map(\.target) {
            let start = pose(of: target, at: 0)
            updateTrack(target) {
                $0.setPose(start, at: 0)
                $0.setPose(start, at: end)
            }
        }
    }
}
