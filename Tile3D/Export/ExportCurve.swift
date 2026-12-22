import Foundation
import simd

/// One animated property as a list of keys, with nothing but straight lines or steps between them.
nonisolated struct ExportCurve: Sendable {
    nonisolated enum Path: Sendable { case translation, rotation, scale }

    nonisolated enum RotationStyle: Sendable {
        /// Quaternions that readers turn along the shortest arc. Steps are allowed.
        case quaternion
        /// Degrees around X, then Y, then Z, which readers only connect with straight lines.
        case euler
    }

    /// In ascending order, from 0 to the end of the clip.
    private(set) var frames: [Double]
    private(set) var values: [SIMD4<Float>]
    /// Each value stays until the next key.
    private(set) var isStepped: Bool

    /// How long before the next key a held value ends when a format has no steps, in frames.
    private static let stepWidth = 0.01
    /// Readers draw straight lines between keys, so curves get at least this many keys per second.
    private static let bakingRate = 30.0

    /// A stretch of time in which a pose changes in one way.
    private struct Span {
        var start: Double
        var end: Double
        var easing: Easing
        var from: Pose
        var to: Pose
    }

    private static func spans(of track: Track, frameCount: Int, loops: Bool) -> [Span] {
        let end = Double(frameCount)
        var result = zip(track.keys, track.keys.dropFirst()).map {
            Span(start: Double($0.frame), end: Double($1.frame), easing: $0.easing, from: $0.pose, to: $1.pose)
        }
        if loops, let first = track.keys.first, let last = track.keys.last, first.frame != last.frame, last.frame - first.frame < frameCount {
            // The way back to the first key may be divided between the end and the beginning of the clip.
            let back = Span(start: Double(last.frame), end: end, easing: last.easing, from: last.pose, to: first.pose)
            result.append(back)
            if first.frame > 0 { result.append(Span(start: 0, end: Double(first.frame), easing: back.easing, from: back.from, to: back.to)) }
        }
        return result.filter { $0.start < end && $0.end > 0 && $0.start < $0.end }
    }

    /// The properties that a track really changes.
    static func curves(of track: Track, in clip: Clip, rest: SIMD3<Float>, scale: Float, rotation style: RotationStyle) -> [(path: Path, curve: ExportCurve)] {
        let frameCount = max(1, clip.frameCount), end = Double(frameCount), rate = Double(max(1, clip.framesPerSecond))
        let spans = spans(of: track, frameCount: frameCount, loops: clip.loops)
        let isStepped = style == .quaternion && !spans.isEmpty && spans.allSatisfy { $0.easing == .hold }
        let parts = max(1, (bakingRate / rate).rounded(.up))

        // The ends are always there, so that the file keeps the length of the clip.
        var times: Set<Double> = [0, end]
        for span in spans {
            times.formUnion([span.start, span.end])
            switch span.easing {
            case .hold:
                if !isStepped { times.insert(span.end - stepWidth) }
            case .linear where !needsBaking(from: span.from.rotation, to: span.to.rotation, style: style):
                break
            default:
                let first = Int(max(0, span.start) * parts), last = Int(min(end, span.end) * parts)
                times.formUnion((first...last).map { Double($0) / parts })
            }
        }
        let frames = times.filter { $0 >= 0 && $0 <= end }.sorted()
        let poses = frames.map { track.pose(at: $0, loop: clip.loops ? frameCount : nil) }

        var result: [(path: Path, curve: ExportCurve)] = []
        func add(_ path: Path, _ values: [SIMD4<Float>], rest: SIMD4<Float>, tolerance: Float,
                 blend: (SIMD4<Float>, SIMD4<Float>, Float) -> SIMD4<Float>?) {
            guard !values.allSatisfy({ isClose($0, rest, tolerance) }) else { return }
            var curve = ExportCurve(frames: frames, values: values, isStepped: isStepped)
            curve.removeRedundantKeys(tolerance: tolerance, blend: blend)
            result.append((path, curve))
        }
        let mix = { (a: SIMD4<Float>, b: SIMD4<Float>, t: Float) -> SIMD4<Float>? in simd_mix(a, b, SIMD4(repeating: t)) }

        add(.translation, poses.map { SIMD4(rest + $0.translation * scale, 0) }, rest: SIMD4(rest, 0), tolerance: 5e-5 * scale, blend: mix)
        let rotations = continuous(poses.map(\.rotation))
        switch style {
        case .quaternion:
            add(.rotation, rotations.map(\.vector), rest: SIMD4(0, 0, 0, 1), tolerance: 4e-5) { a, b, t in
                dot(a, b) < widestArc ? nil : simd_slerp(simd_quatf(vector: a), simd_quatf(vector: b), t).vector
            }
        case .euler:
            add(.rotation, eulerDegrees(rotations), rest: .zero, tolerance: 4e-3, blend: mix)
        }
        add(.scale, poses.map { SIMD4($0.scale, 0) }, rest: SIMD4(.one, 0), tolerance: 5e-5, blend: mix)
        return result
    }

    // MARK: Keys

    /// Turns beyond 120 degrees get keys in between, because readers may disagree on the shortest way close to 180.
    private static let widestArc: Float = 0.5

    private static func needsBaking(from a: simd_quatf, to b: simd_quatf, style: RotationStyle) -> Bool {
        let similarity = abs(dot(a.normalized, b.normalized))
        switch style {
        case .quaternion: return similarity < widestArc
        // The shortest arc is not a straight line in angles.
        case .euler: return similarity < 1 - 1e-7
        }
    }

    private static func isClose(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ tolerance: Float) -> Bool {
        simd_reduce_max(abs(a - b)) <= tolerance
    }

    /// Drops every key that readers would work out by themselves. The first and last key stay.
    /// `blend` returns nil when two values are too far apart to leave the way between them open.
    private mutating func removeRedundantKeys(tolerance: Float, blend: (SIMD4<Float>, SIMD4<Float>, Float) -> SIMD4<Float>?) {
        var kept = [0]
        for index in frames.indices.dropFirst().dropLast() {
            let start = kept.last!, next = index + 1
            let isRedundant = isStepped
                ? Self.isClose(values[start], values[index], tolerance)
                : (start + 1...index).allSatisfy { between in
                    let t = Float((frames[between] - frames[start]) / (frames[next] - frames[start]))
                    guard let value = blend(values[start], values[next], t) else { return false }
                    return Self.isClose(value, values[between], tolerance)
                }
            if !isRedundant { kept.append(index) }
        }
        kept.append(frames.count - 1)
        frames = kept.map { frames[$0] }
        values = kept.map { values[$0] }
    }

    // MARK: Rotation

    /// Normalizes rotations and picks the sign that is closest to the key before.
    private static func continuous(_ rotations: [simd_quatf]) -> [simd_quatf] {
        var result: [simd_quatf] = []
        for rotation in rotations {
            let rotation = rotation.normalized
            let flips = result.last.map { dot($0, rotation) < 0 } ?? (rotation.real < 0)
            result.append(flips ? simd_quatf(vector: -rotation.vector) : rotation)
        }
        return result
    }

    /// Angles that never jump from one key to the next, even past half a turn or when two axes line up.
    static func eulerDegrees(_ rotations: [simd_quatf]) -> [SIMD4<Float>] {
        var previous = SIMD3<Double>.zero
        return rotations.map { rotation in
            let q = simd_quatd(vector: SIMD4<Double>(rotation.vector)).normalized
            let m = simd_double3x3(q)
            let flat = (m[0][0] * m[0][0] + m[0][1] * m[0][1]).squareRoot()
            let y = atan2(-m[0][2], flat)
            var angles: SIMD3<Double>
            if flat < 1e-5 {
                // X and Z turn around the same axis here, so Z can stay where it was.
                let z = previous.z
                let x = y > 0 ? z + atan2(m[1][0], m[1][1]) : atan2(-m[1][0], m[1][1]) - z
                angles = nearest(SIMD3(x, y, z), to: previous)
            } else {
                let direct = nearest(SIMD3(atan2(m[1][2], m[2][2]), y, atan2(m[0][1], m[0][0])), to: previous)
                let mirrored = nearest(SIMD3(direct.x + .pi, .pi - y, direct.z + .pi), to: previous)
                angles = distance_squared(direct, previous) <= distance_squared(mirrored, previous) ? direct : mirrored
            }
            previous = angles
            return SIMD4(SIMD3<Float>(angles * 180 / .pi), 0)
        }
    }

    /// Adds full turns until each angle is as close as possible to the reference.
    private static func nearest(_ angles: SIMD3<Double>, to reference: SIMD3<Double>) -> SIMD3<Double> {
        angles - ((angles - reference) / (2 * .pi)).rounded(.toNearestOrAwayFromZero) * 2 * .pi
    }
}
