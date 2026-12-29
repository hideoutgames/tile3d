import Foundation
import simd

/// What a track moves.
nonisolated enum TrackTarget: Hashable, Codable, Sendable {
    case bone(Int)
    case layer(UUID)
}

/// How the motion gets from one key to the next.
nonisolated enum Easing: String, Codable, CaseIterable, Sendable {
    /// Slows down where the motion turns around and flows through every other key.
    case smooth
    case linear, easeIn, easeOut
    /// Swings past the next key a little and comes back.
    case overshoot
    case hold

    /// How far the motion has come, for a share of the time between two keys.
    func progress(_ t: Float) -> Float {
        switch self {
        case .smooth: t * t * (3 - 2 * t)
        case .linear: t
        case .easeIn: t * t
        case .easeOut: t * (2 - t)
        case .overshoot: 1 + 2.7 * pow(t - 1, 3) + 1.7 * pow(t - 1, 2)
        case .hold: t < 1 ? 0 : 1
        }
    }

    /// The same motion played backward.
    var reversed: Easing {
        switch self {
        case .easeIn: .easeOut
        case .easeOut: .easeIn
        default: self
        }
    }
}

/// A change relative to the rest pose, applied around the target's pivot.
nonisolated struct Pose: Codable, Sendable, Equatable {
    var translation = SIMD3<Float>.zero
    var rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var scale = SIMD3<Float>.one

    static let rest = Pose()

    var isRest: Bool { self == .rest }

    static func blend(_ a: Pose, _ b: Pose, _ t: Float) -> Pose {
        Pose(
            translation: simd_mix(a.translation, b.translation, SIMD3(repeating: t)),
            rotation: simd_slerp(a.rotation, b.rotation, t),
            scale: simd_mix(a.scale, b.scale, SIMD3(repeating: t)))
    }

    init(translation: SIMD3<Float> = .zero, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), scale: SIMD3<Float> = .one) {
        (self.translation, self.rotation, self.scale) = (translation, rotation, scale)
    }

    private enum CodingKeys: String, CodingKey { case translation, rotation, scale }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        translation = try container.decode(SIMD3<Float>.self, forKey: .translation)
        rotation = simd_quatf(vector: try container.decode(SIMD4<Float>.self, forKey: .rotation))
        scale = try container.decode(SIMD3<Float>.self, forKey: .scale)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(translation, forKey: .translation)
        try container.encode(rotation.vector, forKey: .rotation)
        try container.encode(scale, forKey: .scale)
    }
}

nonisolated struct Keyframe: Codable, Sendable, Equatable {
    var frame: Int
    var pose: Pose
    /// How the motion continues from this key to the next one.
    var easing: Easing = .smooth
}

nonisolated struct Track: Codable, Sendable, Equatable {
    var target: TrackTarget
    /// Sorted by frame, at most one key per frame.
    private(set) var keys: [Keyframe] = []

    init(target: TrackTarget) { self.target = target }

    func key(at frame: Int) -> Keyframe? { keys.first { $0.frame == frame } }

    mutating func setKey(_ key: Keyframe) {
        if let index = keys.firstIndex(where: { $0.frame >= key.frame }) {
            if keys[index].frame == key.frame { keys[index] = key } else { keys.insert(key, at: index) }
        } else {
            keys.append(key)
        }
    }

    mutating func removeKey(at frame: Int) { keys.removeAll { $0.frame == frame } }

    mutating func changePoses(_ change: (inout Pose) -> Void) {
        for index in keys.indices { change(&keys[index].pose) }
    }

    /// The pose at a moment. In a loop of the given length, the last key leads back to the first one.
    func pose(at time: Double, loop: Int? = nil) -> Pose {
        guard let first = keys.first, let last = keys.last else { return .rest }
        guard keys.count > 1 else { return first.pose }
        let isOutside = time < Double(first.frame) || time >= Double(last.frame)
        // A loop with keys at both ends has nothing left to fill in.
        guard let loop, last.frame - first.frame < loop else {
            if time < Double(first.frame) { return first.pose }
            if isOutside { return last.pose }
            return blend(after: keys.lastIndex { Double($0.frame) <= time }!, at: time, loop: loop)
        }
        if isOutside { return blend(after: keys.count - 1, at: time < Double(first.frame) ? time + Double(loop) : time, loop: loop) }
        return blend(after: keys.lastIndex { Double($0.frame) <= time }!, at: time, loop: loop)
    }

    /// A key with its place in time. Numbers beyond the ends name keys of the previous or next round of a loop.
    private func key(_ index: Int, loop: Int?) -> (time: Double, key: Keyframe)? {
        if keys.indices.contains(index) { return (Double(keys[index].frame), keys[index]) }
        guard let loop else { return nil }
        // The last key of a closed loop is the first one again.
        let isClosed = keys.last!.frame - keys[0].frame >= loop
        if isClosed, !keys[0].pose.matches(keys.last!.pose) { return nil }
        let count = isClosed ? keys.count - 1 : keys.count
        guard count > 1 else { return nil }
        let round = Int((Double(index) / Double(count)).rounded(.down)), key = keys[index - round * count]
        return (Double(key.frame + round * loop), key)
    }

    private func blend(after index: Int, at time: Double, loop: Int?) -> Pose {
        guard let a = key(index, loop: loop), let b = key(index + 1, loop: loop), b.time > a.time else { return keys[index].pose }
        let t = Float((time - a.time) / (b.time - a.time))
        guard a.key.easing == .smooth else { return .blend(a.key.pose, b.key.pose, a.key.easing.progress(t)) }
        // The motion only flows on through a key when both sides of it are smooth.
        let before = key(index - 1, loop: loop).flatMap { $0.key.easing == .smooth ? $0 : nil }
        let after = b.key.easing == .smooth ? key(index + 2, loop: loop) : nil
        let flow = Flow(
            t: t, length: Float(b.time - a.time),
            before: before.map { Float(a.time - $0.time) }, after: after.map { Float($0.time - b.time) })
        return Pose(
            translation: flow.value(before?.key.pose.translation, a.key.pose.translation, b.key.pose.translation, after?.key.pose.translation),
            rotation: flow.value(before?.key.pose.rotation, a.key.pose.rotation, b.key.pose.rotation, after?.key.pose.rotation),
            scale: flow.value(before?.key.pose.scale, a.key.pose.scale, b.key.pose.scale, after?.key.pose.scale))
    }
}

/// A curve through keys that never swings past them. It is level wherever the motion turns around.
private nonisolated struct Flow {
    /// The share of the time between the two inner keys.
    var t: Float
    var length: Float
    /// Time to the outer keys, where there are any.
    var before: Float?
    var after: Float?

    func value(_ p: SIMD3<Float>?, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ n: SIMD3<Float>?) -> SIMD3<Float> {
        if p == nil, n == nil { return a + (b - a) * (t * t * (3 - 2 * t)) }
        let inner = (b - a) / length
        let start = p.flatMap { p in before.map { slope((a - p) / $0, inner, $0, length) } } ?? .zero
        let end = n.flatMap { n in after.map { slope(inner, (n - b) / $0, length, $0) } } ?? .zero
        let t2 = t * t, t3 = t2 * t
        let rise = 3 * t2 - 2 * t3
        return a + (b - a) * rise + start * (length * (t3 - 2 * t2 + t)) + end * (length * (t3 - t2))
    }

    /// Works on the turn from the first inner key, so that two keys alone give an even turn.
    func value(_ p: simd_quatf?, _ a: simd_quatf, _ b: simd_quatf, _ n: simd_quatf?) -> simd_quatf {
        let back = a.inverse
        func turn(_ q: simd_quatf) -> SIMD3<Float> { (back * q).turnVector }
        return simd_normalize(a * simd_quatf(turnVector: value(p.map(turn), .zero, turn(b), n.map(turn))))
    }

    /// Between both sides, but closer to the flatter one, and level where the motion turns around.
    private func slope(_ left: SIMD3<Float>, _ right: SIMD3<Float>, _ leftLength: Float, _ rightLength: Float) -> SIMD3<Float> {
        let a = leftLength + 2 * rightLength, b = 2 * leftLength + rightLength, total = 3 * (leftLength + rightLength)
        let divisor = right * a + left * b
        return (left * right * total / divisor).replacing(with: 0, where: left * right .<= 0)
    }
}

nonisolated extension simd_quatf {
    /// The axis of a turn, as long as its angle. Always the shorter way around.
    var turnVector: SIMD3<Float> {
        let v = real < 0 ? -imag : imag, sine = simd_length(v)
        return sine > 1e-6 ? v * (2 * atan2(sine, abs(real)) / sine) : v * 2
    }

    init(turnVector v: SIMD3<Float>) {
        let angle = simd_length(v)
        self = angle > 1e-6 ? simd_quatf(angle: angle, axis: v / angle) : simd_quatf(ix: v.x / 2, iy: v.y / 2, iz: v.z / 2, r: 1).normalized
    }
}

nonisolated struct Clip: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    var name: String
    var frameCount = 24
    var framesPerSecond = 12
    /// How fast the clip plays, without moving any key. At 1 it takes as long as its frames say.
    var speed = 1.0
    /// Goes on from the last key to the first one.
    var loops = true
    var tracks: [Track] = []

    /// How many frames really pass in a second.
    var rate: Double { Double(max(framesPerSecond, 1)) * speed }
    var duration: Double { Double(frameCount) / rate }

    func track(_ target: TrackTarget) -> Track? { tracks.first { $0.target == target } }

    mutating func updateTrack(_ target: TrackTarget, _ change: (inout Track) -> Void) {
        if let index = tracks.firstIndex(where: { $0.target == target }) {
            change(&tracks[index])
            if tracks[index].keys.isEmpty { tracks.remove(at: index) }
        } else {
            var track = Track(target: target)
            change(&track)
            if !track.keys.isEmpty { tracks.append(track) }
        }
    }

    func pose(of target: TrackTarget, at time: Double) -> Pose { track(target)?.pose(at: time, loop: loops ? frameCount : nil) ?? .rest }
}

nonisolated extension Clip {
    static let speedRange = 0.25...4.0

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        frameCount = try container.decode(Int.self, forKey: .frameCount)
        framesPerSecond = try container.decode(Int.self, forKey: .framesPerSecond)
        // Files from before clips had a speed of their own do not say it.
        let speed = try container.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        self.speed = speed.isFinite ? min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound) : 1
        loops = try container.decode(Bool.self, forKey: .loops)
        tracks = try container.decode([Track].self, forKey: .tracks)
    }
}

nonisolated extension Skeleton {
    /// Model space matrices that move each bone's rest geometry to its posed place, in bone order.
    func skinMatrices(_ pose: (Int) -> Pose) -> [simd_float4x4] {
        var result: [simd_float4x4] = []
        var indices: [Int: Int] = [:]
        for bone in bones {
            let local = pose(bone.id)
            let own = simd_float4x4(translation: bone.head + local.translation, rotation: local.rotation, scale: local.scale)
                * simd_float4x4(translation: -bone.head)
            let parent = bone.parent.flatMap { indices[$0] }.map { result[$0] } ?? .identity
            indices[bone.id] = result.count
            result.append(parent * own)
        }
        return result
    }
}

nonisolated extension [Clip] {
    /// All names in a row. Linked copies have the same animations, so each name counts once.
    var names: String { map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.formatted(.list(type: .and, width: .narrow)) }
}
