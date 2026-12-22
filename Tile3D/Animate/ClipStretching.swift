import Foundation

/// Keys that spread out or move together in proportion. They always stay on whole frames.
///
/// Every function starts from the clip as it is, so somebody who drags back and forth loses nothing as long as the clip
/// from the beginning is asked again. No key ever disappears. When there is no more room for them, nothing gets shorter.
nonisolated extension Clip {
    /// Why something did not go as far as it should have.
    enum Limit: Sendable { case shortest, longest }

    struct Stretched: Sendable {
        var clip: Clip
        /// How long the part is that was stretched, in frames.
        var length: Int
        var limit: Limit?
        /// Where the keys that belong to it were, and where they are now.
        var frames: [Int: Int] = [:]

        /// The new names of keys.
        func keys(_ ids: Set<KeyID>) -> Set<KeyID> { Set(ids.map { KeyID(target: $0.target, frame: frames[$0.frame] ?? $0.frame) }) }
    }

    /// Moves one end of some keys to a frame while the other end stays. What lies between them follows in proportion.
    func stretched(_ ids: Set<KeyID>, from anchor: Int, end: Int, to wanted: Int) -> Stretched {
        stretched(min(anchor, end)...max(anchor, end), to: end > anchor ? wanted - anchor : anchor - wanted, only: ids, keepsEnd: end < anchor)
    }

    /// The clip with another length. Keys follow in proportion, or stay where they are and end what can be taken away.
    func resized(to wanted: Int, keysFollow: Bool) -> Stretched {
        guard !keysFollow else { return stretched(0...max(frameCount, 1), to: wanted) }
        let shortest = max(keyFrames.last ?? 0, Self.frameRange.lowerBound), length = min(max(wanted, shortest), Self.frameRange.upperBound)
        var result = Stretched(clip: self, length: length, limit: length > wanted ? .shortest : length < wanted ? .longest : nil)
        result.clip.frameCount = length
        return result
    }

    /// Gives a part of the clip more or less time. When these are all keys of that part, everything after it comes later or
    /// earlier, and the clip gets longer or shorter. Otherwise the others stay, and these get as much room as there is.
    func retimed(_ ids: Set<KeyID>, by factor: Double) -> Stretched {
        guard !ids.isEmpty, ids != allKeys else { return resized(to: Int((Double(frameCount) * factor).rounded()), keysFollow: true) }
        guard let first = ids.map(\.frame).min(), let last = ids.map(\.frame).max(), first < last else { return Stretched(clip: self, length: 0) }
        let isWhole = ids == allKeys.filter { (first...last).contains($0.frame) }
        return stretched(first...last, to: Int((Double(last - first) * factor).rounded()), only: isWhole ? nil : ids)
    }

    /// Gives a part of the clip another length. Without `ids`, all keys belong to it, and it pushes along what comes later.
    private func stretched(_ part: ClosedRange<Int>, to wanted: Int, only ids: Set<KeyID>? = nil, keepsEnd: Bool = false) -> Stretched {
        let (first, last) = (part.lowerBound, part.upperBound), old = last - first
        let arrangement = KeyArrangement(tracks, moving: ids ?? allKeys)
        func frameCount(_ length: Int) -> Int { ids == nil ? self.frameCount + length - old : self.frameCount }
        func frames(_ length: Int) -> [Int]? {
            let share = Double(length) / Double(old)
            return arrangement.frames(until: frameCount(length)) { frame in
                let isExact = frame <= first || frame >= last
                if keepsEnd { return (Double(last) - Double(last - frame) * share, isExact) }
                if isExact { return (Double(frame > first ? frame + length - old : frame), isExact) }
                return (Double(first) + Double(frame - first) * share, isExact)
            }
        }

        // Every key of a track needs a frame of its own.
        let shortest = max(arrangement.mostKeys(in: part) - 1, 1)
        let longest = ids == nil ? max(Self.frameRange.upperBound - self.frameCount + old, old) : keepsEnd ? last : self.frameCount - first
        let goal = min(max(wanted, shortest), longest)
        // As close as possible to what is wanted. The length from before always works.
        var length = goal, places = frames(goal)
        while places == nil, length != old {
            length += goal < old ? 1 : -1
            places = frames(length)
        }
        guard let places else { return Stretched(clip: self, length: old) }

        var result = Stretched(clip: self, length: length)
        // Rounding may leave a gap between lengths that work, so the finger might still get somewhere.
        if length > wanted { result.limit = (shortest..<max(goal, shortest)).contains { frames($0) != nil } ? nil : .shortest }
        if length < wanted { result.limit = .longest }
        result.clip.frameCount = frameCount(length)
        result.clip.tracks = arrangement.tracks(at: places)
        result.frames = arrangement.moves(to: places)
        return result
    }
}

/// Finds whole frames for keys that belong somewhere in between.
///
/// Keys on the same frame stay together, so that a pose stays a pose. Where keys crowd, they make room for each other, and none of
/// them ends up farther than one frame from its place.
private nonisolated struct KeyArrangement {
    private struct Spot: Hashable {
        var frame: Int
        var moves: Bool
    }

    private let tracks: [Track]
    /// In order of time.
    private let spots: [Spot]
    /// The spot of every key.
    private let rows: [[Int]]
    /// For every spot, others that have to come earlier, and by how many frames at least.
    private let earlier: [[Int: Int]]

    init(_ tracks: [Track], moving ids: Set<KeyID>) {
        let rows = tracks.map { track in track.keys.map { Spot(frame: $0.frame, moves: ids.contains(KeyID(target: track.target, frame: $0.frame))) } }
        let spots = Set(rows.joined()).sorted { $0.frame == $1.frame ? $1.moves && !$0.moves : $0.frame < $1.frame }
        let index = Dictionary(uniqueKeysWithValues: zip(spots, spots.indices))
        var earlier = spots.map { _ in [Int: Int]() }
        let moving = spots.indices.filter { spots[$0].moves }
        for (first, second) in zip(moving, moving.dropFirst()) { earlier[second][first] = 0 }
        (self.tracks, self.spots, self.rows) = (tracks, spots, rows.map { $0.map { index[$0]! } })
        for row in self.rows { for (first, second) in zip(row, row.dropFirst()) { earlier[second][first] = 1 } }
        self.earlier = earlier
    }

    func mostKeys(in part: ClosedRange<Int>) -> Int {
        rows.map { row in row.count { spots[$0].moves && part.contains(spots[$0].frame) } }.max() ?? 0
    }

    /// A frame for every spot, or nothing when there is not enough room. Some of them have to be met exactly.
    func frames(until end: Int, _ place: (Int) -> (frame: Double, isExact: Bool)) -> [Int]? {
        let places = spots.map { $0.moves ? place($0.frame) : (frame: Double($0.frame), isExact: true) }
        for slack in [0.5, 0.75, 1] {
            var low = places.map { $0.isExact ? Int($0.frame.rounded()) : max(Int(($0.frame - slack).rounded(.up)), 0) }
            var high = places.map { $0.isExact ? Int($0.frame.rounded()) : min(Int(($0.frame + slack).rounded(.down)), end) }
            for spot in spots.indices { for (other, gap) in earlier[spot] { low[spot] = max(low[spot], low[other] + gap) } }
            for spot in spots.indices.reversed() { for (other, gap) in earlier[spot] { high[other] = min(high[other], high[spot] - gap) } }
            guard zip(low, high).allSatisfy({ $0 <= $1 }) else { continue }
            var result = low
            for spot in spots.indices {
                let earliest = earlier[spot].map { result[$0.key] + $0.value }.max() ?? 0
                result[spot] = min(max(Int(places[spot].frame.rounded()), low[spot], earliest), high[spot])
            }
            return result
        }
        return nil
    }

    func tracks(at frames: [Int]) -> [Track] {
        zip(tracks, rows).map { track, row in
            var result = Track(target: track.target)
            for (var key, spot) in zip(track.keys, row) {
                key.frame = frames[spot]
                result.setKey(key)
            }
            return result
        }
    }

    func moves(to frames: [Int]) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: zip(spots, frames).filter(\.0.moves).map { ($0.frame, $1) })
    }
}
