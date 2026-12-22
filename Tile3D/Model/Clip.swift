import Foundation
import simd

/// What a track moves.
nonisolated enum TrackTarget: Hashable, Codable, Sendable {
    case bone(Int)
    case layer(UUID)
}

nonisolated enum Easing: String, Codable, CaseIterable, Sendable {
    case linear, smooth, hold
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

nonisolated struct Track: Codable, Sendable {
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

    func pose(at time: Double) -> Pose {
        guard let first = keys.first, let last = keys.last else { return .rest }
        if time <= Double(first.frame) { return first.pose }
        if time >= Double(last.frame) { return last.pose }
        let next = keys.firstIndex { Double($0.frame) > time }!
        let a = keys[next - 1], b = keys[next]
        let t = Float((time - Double(a.frame)) / Double(b.frame - a.frame))
        switch a.easing {
        case .hold: return a.pose
        case .linear: return .blend(a.pose, b.pose, t)
        case .smooth: return .blend(a.pose, b.pose, t * t * (3 - 2 * t))
        }
    }
}

nonisolated struct Clip: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var frameCount = 24
    var framesPerSecond = 12
    var loops = true
    var tracks: [Track] = []

    var duration: Double { Double(frameCount) / Double(framesPerSecond) }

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

    func pose(of target: TrackTarget, at time: Double) -> Pose { track(target)?.pose(at: time) ?? .rest }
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
