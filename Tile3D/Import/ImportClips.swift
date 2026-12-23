import Foundation
import simd

/// Turns the motions of a file into clips with as few keys as possible.
nonisolated struct ImportClips {
    private let scene: ImportScene
    private let movers: [ImportRig.Mover]
    /// Turn everything that hangs from a mover back to where it is at rest, by mover.
    private let back: [simd_float4x4]
    /// What comes before the first node.
    private let space: simd_float4x4
    /// Every node that has something to do with a mover, parents first.
    private let nodes: [Int]
    private let positions: [Int: Int]
    /// Positions in `nodes`.
    private let parents: [Int?]
    private let size: Float

    static func clips(of scene: ImportScene, named name: String, movers: [ImportRig.Mover], places: [simd_float4x4], space: simd_float4x4, size: Float) -> [Clip] {
        guard !movers.isEmpty else { return [] }
        let maker = ImportClips(scene, movers: movers, places: places, space: space, size: size)
        var clips = [Clip?](repeating: nil, count: scene.motions.count), names = UniqueNames()
        clips.withUnsafeMutableBufferPointer { clips in
            nonisolated(unsafe) let clips = clips
            DispatchQueue.concurrentPerform(iterations: scene.motions.count) { clips[$0] = maker.clip(scene.motions[$0]) }
        }
        let found = clips.compactMap(\.self)
        return found.map { clip in
            var clip = clip
            // Some apps write the name of the skeleton in front.
            let own = clip.name.split(separator: "|").last.map(String.init) ?? "", isPlain = Self.plainNames.contains(own.lowercased().filter(\.isLetter))
            // What moves stands in the name of the file then.
            clip.name = names.next(isPlain && found.count == 1 ? name : own, fallback: String(localized: "Animation"))
            return clip
        }
    }

    /// Names that services and apps give to every motion.
    private static let plainNames: Set = ["", "mixamocom", "take", "defaulttake", "unrealtake", "animation", "anim", "scene"]

    private init(_ scene: ImportScene, movers: [ImportRig.Mover], places: [simd_float4x4], space: simd_float4x4, size: Float) {
        (self.scene, self.movers, self.space, self.size) = (scene, movers, space, size)
        back = movers.map { places[$0.node].inverse }
        var needed: Set<Int> = []
        for mover in movers {
            var next: Int? = mover.node
            while let node = next, needed.insert(node).inserted { next = scene.nodes[node].parent }
        }
        nodes = needed.sorted()
        let positions = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1, $0) })
        parents = nodes.map { scene.nodes[$0].parent.map { positions[$0]! } }
        self.positions = positions
    }

    // MARK: Clips

    private func clip(_ motion: ImportScene.Motion) -> Clip? {
        let tracks = motion.tracks.filter { positions[$0.key] != nil }
        guard let start = motion.range?.lowerBound ?? tracks.values.compactMap(\.start).min(), let end = motion.range?.upperBound ?? tracks.values.compactMap(\.end).max() else { return nil }
        let keyed = Set(tracks.values.flatMap(\.times)).filter { $0 >= start - 1e-6 && $0 <= end + 1e-6 }.sorted()
        let rate = Self.rate(of: keyed.map { $0 - start }, known: motion.rate, length: end - start)
        var clip = Clip(name: motion.name, frameCount: min(max(Int(((end - start) * Double(rate)).rounded()), 1), Clip.frameRange.upperBound), framesPerSecond: rate)

        // Keys of the file belong to the closest frame, and show what the file has at their own time. Formats that cannot
        // hold a pose write it down once more, right before the next key.
        var times = (0...clip.frameCount).map { start + Double($0) / Double(rate) }, offsets = [Double](repeating: 0.2, count: times.count), early: [Int: Double] = [:]
        for time in keyed {
            let place = (time - start) * Double(rate), frame = Int(place.rounded()), offset = abs(place - place.rounded())
            guard times.indices.contains(frame), offset <= offsets[frame] else { continue }
            if offsets[frame] < 0.2 { early[frame] = times[frame] }
            (times[frame], offsets[frame]) = (time, offset)
        }
        let jumps = early.keys.sorted(), poses = poses(of: motion, at: times + jumps.map { early[$0]! })
        clip.loops = motion.loops ?? Self.loops(motion.name) ?? poses.allSatisfy { isClose($0[0], $0[clip.frameCount], 3) }
        for (index, mover) in movers.enumerated() {
            let own = Array(poses[index][...clip.frameCount]), before = Dictionary(uniqueKeysWithValues: zip(jumps, poses[index][(clip.frameCount + 1)...]))
            guard !own.allSatisfy({ isClose($0, .rest, 0.1) }) else { continue }
            let keys = keys(of: index, poses: own, before: before, motion: motion, start: start, rate: rate, loops: clip.loops)
            clip.updateTrack(mover.target) { track in keys.forEach { track.setKey($0) } }
        }
        return clip.tracks.isEmpty ? nil : clip
    }

    /// What a name says about it. Somebody who jumps stands the same way before and after, but does not jump all the time.
    private static func loops(_ name: String) -> Bool? {
        let spaced = name.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }, words = Set(spaced.lowercased().split { !$0.isLetter }.map(String.init))
        if !words.isDisjoint(with: ["loop", "looping", "cycle"]) { return true }
        let once: Set = [
            "jump", "attack", "strike", "slash", "punch", "kick", "shoot", "throw", "hit", "death", "die", "land", "roll", "dodge", "open", "close", "pick", "pickup", "interact"
        ]
        return words.contains("idle") || words.isDisjoint(with: once) ? nil : false
    }

    /// The lowest common frame rate that has a frame for every key.
    private static func rate(of times: [Double], known: Double?, length: Double) -> Int {
        let most = length > 0 ? max(Double(Clip.frameRange.upperBound) / length, 1) : 60
        func fits(_ rate: Double) -> Bool { times.allSatisfy { abs($0 * rate - ($0 * rate).rounded()) < 0.05 } }
        if let known, known >= 1, known <= most, fits(known) || times.count > 4 { return Int(known.rounded()) }
        for share in 1...3 {
            for rate in [12, 24, 30, 15, 10, 8, 20, 25, 6, 4, 60] where Double(rate) <= most && fits(Double(rate * share)) { return rate }
        }
        return max(min(30, Int(most)), 1)
    }

    /// The pose of every mover at some moments.
    private func poses(of motion: ImportScene.Motion, at times: [Double]) -> [[Pose]] {
        let tracks = nodes.map { motion.tracks[$0] }, rest = nodes.map { scene.nodes[$0].place }, own = movers.map { positions[$0.node]! }
        var result = [[Pose]](repeating: [], count: movers.count), places = [simd_float4x4](repeating: .identity, count: nodes.count)
        for time in times {
            for index in nodes.indices {
                let place = tracks[index].map { simd_float4x4($0.pose(at: time)) } ?? rest[index]
                places[index] = (parents[index].map { places[$0] } ?? space) * place
            }
            let moved = movers.indices.map { places[own[$0]] * back[$0] }
            for (index, mover) in movers.enumerated() {
                result[index].append(Self.pose(mover.parent.map { moved[$0].inverse * moved[index] } ?? moved[index], around: mover.pivot))
            }
        }
        return result
    }

    /// Takes a matrix apart the way the app puts one together.
    private static func pose(_ matrix: simd_float4x4, around pivot: SIMD3<Float>) -> Pose {
        guard matrix.isUsable else { return .rest }
        let turn = matrix.nearestTurn, shape = simd_float3x3(matrix.columns.0.xyz, matrix.columns.1.xyz, matrix.columns.2.xyz), sized = turn.transpose * shape
        var pose = Pose(translation: matrix.transform(point: pivot) - pivot, rotation: simd_quatf(turn).usable ?? Pose.rest.rotation, scale: SIMD3(sized[0][0], sized[1][1], sized[2][2]))
        if simd_reduce_max(simd_abs(pose.scale - 1)) < 2e-3 { pose.scale = .one }
        if simd_length(pose.translation) < 1e-5 { pose.translation = .zero }
        return pose
    }

    // MARK: Keys

    /// How far two poses are apart. At 1 it can just be seen.
    private func distance(_ a: Pose, _ b: Pose) -> Float {
        let angle = 2 * acos(min(abs(dot(a.rotation.vector, b.rotation.vector)), 1)) * 180 / .pi
        // Motion that was made with keys needs few of them, however exact they are. Motion that was recorded needs more.
        let slack: Float = scene.isFromHere ? 1 : 1.5
        return max(angle, simd_distance(a.translation, b.translation) / (size * 0.003), simd_distance(a.scale, b.scale) / 0.01) / slack
    }

    private func isClose(_ a: Pose, _ b: Pose, _ limit: Float) -> Bool { distance(a, b) <= limit }

    private func keys(of mover: Int, poses: [Pose], before: [Int: Pose], motion: ImportScene.Motion, start: Double, rate: Int, loops: Bool) -> [Keyframe] {
        if poses.allSatisfy({ isClose($0, poses[0], 0.1) }) { return [Keyframe(frame: 0, pose: poses[0])] }
        // Everything between this mover and the one before takes part.
        var tracks: [ImportScene.Track] = [], next: Int? = movers[mover].node
        let stop = movers[mover].parent.map { movers[$0].node }
        while let node = next, node != stop {
            if let track = motion.tracks[node] { tracks.append(track) }
            next = scene.nodes[node].parent
        }
        var frames = Set(tracks.flatMap(\.times).map { Int((($0 - start) * Double(rate)).rounded()) }).filter(poses.indices.contains)
        // Otherwise a loop would fill the time before the first key and after the last one with a motion of its own.
        if loops { frames.formUnion([0, poses.count - 1]) }
        let isStepped = tracks.allSatisfy(\.isStepped), thinned = isStepped ? [] : KeyThinner(poses: poses, loops: loops, distance: distance).keys()
        // The keys of the file are exact, so they stay unless far fewer will do.
        guard isStepped || tracks.allSatisfy(\.isStraight) && frames.count <= max(thinned.count * 3 / 2, 3) else { return thinned }
        var keys: [Keyframe] = []
        for frame in frames.sorted() {
            if isStepped, let last = keys.last, isClose(last.pose, poses[frame], 0.1) { continue }
            keys.append(Keyframe(frame: frame, pose: poses[frame], easing: isStepped ? .hold : .linear))
        }
        for index in keys.indices.dropLast() where !isStepped {
            let next = keys[index + 1]
            if let last = before[next.frame], isClose(last, keys[index].pose, 0.1), !isClose(last, next.pose, 0.1) { keys[index].easing = .hold }
        }
        if loops, keys.count > 2, keys[keys.count - 1].frame == poses.count - 1, isClose(keys[0].pose, keys[keys.count - 1].pose, 0.1) { keys.removeLast() }
        return keys
    }
}

/// Finds a few keys for a motion that has one on every frame. It only looks at the surroundings of a key at a time, so it
/// is fast even for long clips.
private nonisolated struct KeyThinner {
    let poses: [Pose]
    let loops: Bool
    /// How far two poses are apart. An error of 1 can just be accepted.
    let distance: (Pose, Pose) -> Float

    private var end: Int { poses.count - 1 }

    func keys() -> [Keyframe] {
        // A loop that ends where it began needs no key at its end.
        let isClosed = loops && distance(poses[0], poses[end]) < 1
        var frames = isClosed ? [0] : [0, end]
        var errors = [Float](repeating: 0, count: poses.count)
        update(&errors, frames, 0...end, isClosed)
        while let worst = errors.indices.max(by: { errors[$0] < errors[$1] }), errors[worst] > 1, !frames.contains(worst) {
            let place = frames.firstIndex { $0 > worst } ?? frames.count
            frames.insert(worst, at: place)
            update(&errors, frames, surroundings(of: place, in: frames, isClosed), isClosed)
        }
        // A key that was needed early on may have become useless.
        var place = 1
        while place < frames.count - (isClosed ? 0 : 1) {
            var fewer = frames, trial = errors
            fewer.remove(at: place)
            let area = surroundings(of: place, in: frames, isClosed)
            update(&trial, fewer, area, isClosed)
            if area.allSatisfy({ trial[$0 < 0 ? $0 + end : $0 > end ? $0 - end : $0] <= 1 }) { (frames, errors) = (fewer, trial) } else { place += 1 }
        }
        return frames.map { Keyframe(frame: $0, pose: poses[$0]) }
    }

    /// The frames that a key has any influence on, which is up to the second key on both sides.
    private func surroundings(of place: Int, in frames: [Int], _ isClosed: Bool) -> ClosedRange<Int> {
        if isClosed {
            guard frames.count > 5 else { return 0...end }
            func frame(_ index: Int) -> Int { index < 0 ? frames[index + frames.count] - end : index >= frames.count ? frames[index - frames.count] + end : frames[index] }
            return frame(place - 2)...frame(place + 2)
        }
        return frames[max(place - 2, 0)]...frames[min(place + 2, frames.count - 1)]
    }

    /// Works out how far the keys are from the motion. Frames beyond the ends belong to the other rounds of a loop.
    private func update(_ errors: inout [Float], _ frames: [Int], _ area: ClosedRange<Int>, _ isClosed: Bool) {
        var window = Track(target: .bone(0))
        for round in isClosed ? [-1, 0, 1] : [0] {
            for (index, frame) in frames.enumerated() {
                let time = frame + round * end
                // Two more keys on each side decide how the curve runs into the area.
                let reaches = time >= area.lowerBound && time <= area.upperBound
                let isNext = !reaches && (time < area.lowerBound ? next(index, 2, round, frames, isClosed) >= area.lowerBound : next(index, -2, round, frames, isClosed) <= area.upperBound)
                if reaches || isNext { window.setKey(Keyframe(frame: time, pose: poses[frame])) }
            }
        }
        for frame in area {
            let place = isClosed ? (frame % end + end) % end : frame
            errors[place] = distance(window.pose(at: Double(frame)), poses[place])
        }
        if isClosed { errors[end] = errors[0] }
    }

    /// The time of a key some places further on.
    private func next(_ index: Int, _ offset: Int, _ round: Int, _ frames: [Int], _ isClosed: Bool) -> Int {
        let place = index + offset
        if frames.indices.contains(place) { return frames[place] + round * end }
        guard isClosed else { return offset > 0 ? .max : .min }
        let turns = Int((Double(place) / Double(frames.count)).rounded(.down))
        return frames[place - turns * frames.count] + (round + turns) * end
    }
}
