import Foundation
import simd

/// Names one key of a clip.
nonisolated struct KeyID: Hashable, Sendable {
    var target: TrackTarget
    var frame: Int
}

nonisolated extension Pose {
    /// Whether two poses look the same. A rotation and its negative are equal.
    func matches(_ other: Pose) -> Bool {
        simd_distance(translation, other.translation) < 1e-5 && simd_distance(scale, other.scale) < 1e-5
            && abs(dot(rotation.vector, other.rotation.vector)) > 1 - 1e-6
    }
}

nonisolated extension Track {
    /// Adds or replaces a key. A new key continues the easing of the one before it.
    mutating func setPose(_ pose: Pose, at frame: Int) {
        let easing = key(at: frame)?.easing ?? keys.last { $0.frame < frame }?.easing ?? .smooth
        setKey(Keyframe(frame: frame, pose: pose, easing: easing))
    }

    /// Whether anything moves between a key and the next one.
    func changes(after index: Int) -> Bool {
        guard index + 1 < keys.count else { return false }
        return keys[index].easing != .hold && !keys[index].pose.matches(keys[index + 1].pose)
    }
}

/// Keys can sit on every frame from 0 to `frameCount`. In a looping clip the last frame is the first one again.
nonisolated extension Clip {
    static let frameRange = 1...600
    static let speeds = [4, 6, 8, 10, 12, 15, 24, 30, 60]

    var hasKeys: Bool { !tracks.isEmpty }

    /// The frame that shows after some time. Everything starts over at its end, also what would only play once.
    func frame(after seconds: Double) -> Double {
        let frame = max(seconds, 0) * Double(framesPerSecond), end = Double(max(frameCount, 1))
        return frame <= end ? frame : frame.truncatingRemainder(dividingBy: end)
    }

    var allKeys: Set<KeyID> { Set(tracks.flatMap { track in track.keys.map { KeyID(target: track.target, frame: $0.frame) } }) }

    /// Every frame that has a key in some track.
    var keyFrames: [Int] { Set(tracks.flatMap { $0.keys.map(\.frame) }).sorted() }

    func key(_ id: KeyID) -> Keyframe? { track(id.target)?.key(at: id.frame) }

    func keys(at frame: Int) -> Set<KeyID> {
        Set(tracks.filter { $0.key(at: frame) != nil }.map { KeyID(target: $0.target, frame: frame) })
    }

    /// The closest key frame before or after a place in time.
    func keyFrame(before time: Double) -> Int? { keyFrames.last { Double($0) < time - 0.01 } }
    func keyFrame(after time: Double) -> Int? { keyFrames.first { Double($0) > time + 0.01 } }

    /// Writes a pose. The first key of a track that starts later also keeps the rest pose at the start,
    /// so that posing one moment never changes the ones before it.
    ///
    /// The first and last frame of a loop are the same moment, so a loop that was closed stays closed.
    mutating func setPose(_ pose: Pose, of target: TrackTarget, at frame: Int) {
        let end = frameCount, isLoop = loops
        updateTrack(target) { track in
            let isClosed = isLoop && (frame == 0 || frame == end) && track.key(at: 0) != nil
                && track.key(at: end).map { $0.pose.matches(track.key(at: 0)!.pose) } ?? false
            if track.keys.isEmpty, frame > 0 { track.setPose(.rest, at: 0) }
            track.setPose(pose, at: frame)
            if isClosed { track.setPose(pose, at: frame == 0 ? end : 0) }
        }
    }

    mutating func removeKeys(_ ids: Set<KeyID>) {
        for (target, keys) in Dictionary(grouping: ids, by: \.target) {
            updateTrack(target) { track in keys.forEach { track.removeKey(at: $0.frame) } }
        }
    }

    mutating func setEasing(_ easing: Easing, of ids: Set<KeyID>) {
        for (target, keys) in Dictionary(grouping: ids, by: \.target) {
            updateTrack(target) { track in
                for id in keys {
                    guard var key = track.key(at: id.frame) else { continue }
                    key.easing = easing
                    track.setKey(key)
                }
            }
        }
    }

    /// The easing that all these keys share, if they do.
    func easing(of ids: Set<KeyID>) -> Easing? {
        let all = Set(ids.compactMap { key($0)?.easing })
        return all.count == 1 ? all.first : nil
    }

    /// Limits a move so that every key stays inside the clip.
    func limitedOffset(_ offset: Int, for ids: Set<KeyID>) -> Int {
        guard let first = ids.map(\.frame).min(), let last = ids.map(\.frame).max() else { return 0 }
        return max(min(offset, frameCount - last), -first)
    }

    /// Moves keys in time and returns their new names. Keys that were already there give way.
    @discardableResult
    mutating func moveKeys(_ ids: Set<KeyID>, by offset: Int) -> Set<KeyID> {
        copyKeys(ids, by: limitedOffset(offset, for: ids), removingOriginals: true)
    }

    /// Copies keys to the nearest free place after them, or before them at the end of the clip.
    mutating func duplicateKeys(_ ids: Set<KeyID>) -> Set<KeyID>? {
        let taken = allKeys
        let offsets = (1...max(frameCount, 1)).map { $0 } + (1...max(frameCount, 1)).map { -$0 }
        let free = offsets.first { offset in
            limitedOffset(offset, for: ids) == offset
                && ids.allSatisfy { !taken.contains(KeyID(target: $0.target, frame: $0.frame + offset)) }
        }
        return free.map { copyKeys(ids, by: $0, removingOriginals: false) }
    }

    private mutating func copyKeys(_ ids: Set<KeyID>, by offset: Int, removingOriginals: Bool) -> Set<KeyID> {
        guard offset != 0 else { return ids }
        for (target, keys) in Dictionary(grouping: ids, by: \.target) {
            updateTrack(target) { track in
                let moving = keys.compactMap { track.key(at: $0.frame) }
                if removingOriginals { moving.forEach { track.removeKey(at: $0.frame) } }
                for var key in moving {
                    key.frame += offset
                    track.setKey(key)
                }
            }
        }
        return Set(ids.map { KeyID(target: $0.target, frame: $0.frame + offset) })
    }

    /// Spreads keys out from one frame, or pulls them together. Returns their new names, or nil when two would meet
    /// or one would leave the clip.
    mutating func stretchKeys(_ ids: Set<KeyID>, from anchor: Int, by factor: Double) -> Set<KeyID>? {
        func moved(_ frame: Int) -> Int { anchor + Int((Double(frame - anchor) * factor).rounded()) }
        let next = Set(ids.map { KeyID(target: $0.target, frame: moved($0.frame)) })
        guard next.count == ids.count, next.allSatisfy({ (0...frameCount).contains($0.frame) }) else { return nil }
        for (target, keys) in Dictionary(grouping: ids, by: \.target) {
            updateTrack(target) { track in
                let moving = keys.compactMap { track.key(at: $0.frame) }
                moving.forEach { track.removeKey(at: $0.frame) }
                for var key in moving {
                    key.frame = moved(key.frame)
                    track.setKey(key)
                }
            }
        }
        return next
    }

    /// The clip played backward.
    var reversed: Clip {
        var result = self
        result.tracks = tracks.map { track in
            var out = Track(target: track.target)
            for (index, key) in track.keys.enumerated() {
                // The way between two keys belongs to the earlier one, which is now the other.
                let way = index > 0 ? track.keys[index - 1] : track.keys.last!
                out.setKey(Keyframe(frame: frameCount - key.frame, pose: key.pose, easing: way.easing.reversed))
            }
            return out
        }
        return result
    }

    /// Keeps the pose from the last keys before a frame until that frame.
    mutating func holdPose(until frame: Int) {
        guard let start = keyFrame(before: Double(frame)) else { return }
        for track in tracks where track.key(at: start) != nil || track.keys.contains(where: { $0.frame > start }) {
            let pose = pose(of: track.target, at: Double(start))
            updateTrack(track.target) {
                $0.setPose(pose, at: start)
                $0.setPose(pose, at: frame)
            }
        }
    }

    /// The clip with another length. Keys either spread out with it or stay, and those past the end are dropped.
    func resized(to length: Int, stretching: Bool) -> Clip {
        var result = self
        let end = min(max(length, Self.frameRange.lowerBound), Self.frameRange.upperBound)
        result.frameCount = end
        result.tracks = []
        for track in tracks {
            result.updateTrack(track.target) { out in
                for var key in track.keys {
                    if stretching { key.frame = Int((Double(key.frame) * Double(end) / Double(frameCount)).rounded()) }
                    if key.frame <= end { out.setKey(key) }
                }
            }
        }
        return result
    }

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

nonisolated extension Project {
    /// Everything that can be animated, with its name: bones first, then layers.
    var animatedParts: [(target: TrackTarget, name: String)] {
        skeleton.bones.map { (.bone($0.id), $0.name) } + layers.map { (.layer($0.id), $0.name) }
    }

    /// The same part on the other side of the model.
    func counterpart(of target: TrackTarget) -> TrackTarget? {
        switch target {
        case .bone(let id):
            guard let name = skeleton.bone(id)?.name, let other = BoneSide.swapped(name) else { return nil }
            return skeleton.bones.first { $0.name == other }.map { .bone($0.id) }
        case .layer(let id):
            guard let index = layerIndex(id), let other = BoneSide.swapped(layers[index].name) else { return nil }
            return layers.first { $0.name == other }.map { .layer($0.id) }
        }
    }

    /// Swaps the left and right side of a pose. Parts in the middle are mirrored in place.
    func mirrored(_ poses: [TrackTarget: Pose]) -> [TrackTarget: Pose] {
        var result: [TrackTarget: Pose] = [:]
        for (target, pose) in poses { result[counterpart(of: target) ?? target] = pose.mirrored(across: skeleton.facing.side) }
        return result
    }

    /// The same motion with the left and right side swapped.
    func mirrored(_ clip: Clip) -> Clip {
        var result = clip
        result.tracks = clip.tracks.map { track in
            var out = Track(target: counterpart(of: track.target) ?? track.target)
            for var key in track.keys {
                key.pose = key.pose.mirrored(across: skeleton.facing.side)
                out.setKey(key)
            }
            return out
        }
        return result
    }
}
