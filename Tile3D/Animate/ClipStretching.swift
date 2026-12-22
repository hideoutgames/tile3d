import Foundation

/// Keys that spread out or move together in proportion. They always stay on whole frames.
///
/// Every function starts from the clip as it is, so somebody who drags back and forth loses nothing as long as the clip
/// from the beginning is asked again. No key ever gives way to another one. Everything stops before two of them meet.
nonisolated extension Clip {
    /// Why something did not go as far as it should have.
    enum Limit: Sendable { case shortest, longest }

    struct Stretched: Sendable {
        var clip: Clip
        /// The new names of the keys that were asked for.
        var keys: Set<KeyID> = []
        /// From the first of these keys to the last one, or of the whole clip.
        var length: Int
        var limit: Limit?
    }

    /// Moves one end of some keys to a frame while the other end stays. What lies between them follows in proportion.
    func stretched(_ ids: Set<KeyID>, from anchor: Int, end: Int, to wanted: Int) -> Stretched {
        let side = end > anchor ? 1 : -1, old = abs(end - anchor)
        let (length, limit) = closest(to: max((wanted - anchor) * side, 1), from: old) { length in
            keepsOrder { $0.frames(ids, from: anchor, by: Double(length) / Double(max(old, 1))) }
        }
        let share = Double(length) / Double(max(old, 1))
        var result = Stretched(clip: self, length: length, limit: limit)
        result.clip.tracks = tracks.map { $0.moved($0.frames(ids, from: anchor, by: share)) }
        result.keys = Set(ids.map { KeyID(target: $0.target, frame: Track.place($0.frame, from: anchor, by: share)) })
        return result
    }

    /// The clip with another length. Keys follow in proportion, or stay where they are and end what can be taken away.
    func resized(to wanted: Int, keysFollow: Bool) -> Stretched {
        guard keysFollow else {
            let shortest = max(keyFrames.last ?? 0, Self.frameRange.lowerBound), length = min(max(wanted, shortest), Self.frameRange.upperBound)
            var result = Stretched(clip: self, keys: allKeys, length: length, limit: length > wanted ? .shortest : length < wanted ? .longest : nil)
            result.clip.frameCount = length
            return result
        }
        let (length, limit) = closest(to: wanted, from: frameCount) { length in
            Self.frameRange.contains(length) && keepsOrder(until: length) { $0.frames(nil, from: 0, by: Double(length) / Double(frameCount)) }
        }
        let share = Double(length) / Double(max(frameCount, 1))
        var result = Stretched(clip: self, length: length, limit: limit)
        result.clip.frameCount = length
        result.clip.tracks = tracks.map { $0.moved($0.frames(nil, from: 0, by: share)) }
        result.keys = result.clip.allKeys
        return result
    }

    /// Gives a part of the clip more or less time. When these are all keys of that part, everything after it comes later or
    /// earlier, and the clip gets longer or shorter. Otherwise the others stay, and these get as much room as there is.
    func retimed(_ ids: Set<KeyID>, by factor: Double) -> Stretched {
        guard !ids.isEmpty, ids != allKeys else { return resized(to: Int((Double(frameCount) * factor).rounded()), keysFollow: true) }
        guard let first = ids.map(\.frame).min(), let last = ids.map(\.frame).max(), first < last else { return Stretched(clip: self, keys: ids, length: 0) }
        let old = last - first, wanted = max(Int((Double(old) * factor).rounded()), 1)
        guard ids == allKeys.filter({ (first...last).contains($0.frame) }) else { return stretched(ids, from: first, end: last, to: first + wanted) }

        func frames(_ track: Track, _ length: Int) -> [Int] {
            track.keys.map { key in
                if key.frame <= first { return key.frame }
                return key.frame > last ? key.frame + length - old : Track.place(key.frame, from: first, by: Double(length) / Double(old))
            }
        }
        let (length, limit) = closest(to: wanted, from: old) { length in
            Self.frameRange.contains(frameCount + length - old) && keepsOrder(until: frameCount + length - old) { frames($0, length) }
        }
        var result = Stretched(clip: self, length: length, limit: limit)
        result.clip.frameCount += length - old
        result.clip.tracks = tracks.map { $0.moved(frames($0, length)) }
        result.keys = Set(ids.map { KeyID(target: $0.target, frame: Track.place($0.frame, from: first, by: Double(length) / Double(old))) })
        return result
    }

    /// Goes from one length toward another for as long as that is possible.
    private func closest(to wanted: Int, from old: Int, _ isPossible: (Int) -> Bool) -> (length: Int, limit: Limit?) {
        var length = old
        while length != wanted {
            let next = length + (wanted > length ? 1 : -1)
            guard isPossible(next) else { return (length, wanted > length ? .longest : .shortest) }
            length = next
        }
        return (length, nil)
    }

    /// Whether all keys of every track would still come one after the other, inside of the clip.
    private func keepsOrder(until end: Int? = nil, _ frames: (Track) -> [Int]) -> Bool {
        tracks.allSatisfy { track in
            let frames = frames(track)
            guard let first = frames.first, let last = frames.last, first >= 0, last <= end ?? frameCount else { return track.keys.isEmpty }
            return zip(frames, frames.dropFirst()).allSatisfy { $0 < $1 }
        }
    }
}

private nonisolated extension Track {
    static func place(_ frame: Int, from anchor: Int, by share: Double) -> Int { anchor + Int((Double(frame - anchor) * share).rounded()) }

    /// Where every key would be. Only some of them move when ids are given.
    func frames(_ ids: Set<KeyID>?, from anchor: Int, by share: Double) -> [Int] {
        keys.map { key in ids?.contains(KeyID(target: target, frame: key.frame)) ?? true ? Self.place(key.frame, from: anchor, by: share) : key.frame }
    }

    func moved(_ frames: [Int]) -> Track {
        var result = Track(target: target)
        for (var key, frame) in zip(keys, frames) {
            key.frame = frame
            result.setKey(key)
        }
        return result
    }
}
