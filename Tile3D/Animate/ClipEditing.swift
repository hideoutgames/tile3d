import Foundation
import simd

/// Names one key of a clip.
nonisolated struct KeyID: Hashable, Sendable {
    var target: TrackTarget
    var frame: Int
}

nonisolated extension Pose {
    /// The same pose seen in a mirror that stands on x = 0.
    var mirrored: Pose {
        Pose(
            translation: translation * SIMD3(-1, 1, 1),
            rotation: simd_quatf(ix: rotation.imag.x, iy: -rotation.imag.y, iz: -rotation.imag.z, r: rotation.real),
            scale: scale)
    }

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
    mutating func setPose(_ pose: Pose, of target: TrackTarget, at frame: Int) {
        updateTrack(target) { track in
            if track.keys.isEmpty, frame > 0 { track.setPose(.rest, at: 0) }
            track.setPose(pose, at: frame)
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
            updateTrack(target) { $0.setPose($0.pose(at: 0), at: end) }
        }
    }
}

nonisolated enum MirroredName {
    private static let pairs = [(".L", ".R"), ("_L", "_R"), (".l", ".r"), ("_l", "_r")]

    /// The name of the same part on the other side, or nil for parts in the middle.
    static func counterpart(of name: String) -> String? {
        for (left, right) in pairs {
            if name.hasSuffix(left) { return name.dropLast(2) + right }
            if name.hasSuffix(right) { return name.dropLast(2) + left }
        }
        return nil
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
            guard let name = skeleton.bone(id)?.name, let other = MirroredName.counterpart(of: name) else { return nil }
            return skeleton.bones.first { $0.name == other }.map { .bone($0.id) }
        case .layer(let id):
            guard let index = layerIndex(id), let other = MirroredName.counterpart(of: layers[index].name) else { return nil }
            return layers.first { $0.name == other }.map { .layer($0.id) }
        }
    }

    /// Swaps the left and right side of a pose. Parts in the middle are mirrored in place.
    func mirrored(_ poses: [TrackTarget: Pose]) -> [TrackTarget: Pose] {
        var result: [TrackTarget: Pose] = [:]
        for (target, pose) in poses { result[counterpart(of: target) ?? target] = pose.mirrored }
        return result
    }
}
