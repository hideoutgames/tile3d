import Foundation
import simd

/// One animated property as files store it: values at some moments, and a rule for the time in between.
nonisolated struct ImportCurve: Sendable {
    enum Kind: Sendable { case lines, steps, splines }

    /// In seconds, in ascending order.
    let times: [Double]
    let kind: Kind
    /// Splines have three for every moment: how the curve arrives, the value itself, and how the curve leaves.
    private let values: [SIMD4<Float>]

    /// Nil when nothing usable is left.
    init?(times: [Double], values: [SIMD4<Float>], kind: Kind = .lines) {
        let width = kind == .splines ? 3 : 1, count = min(times.count, values.count / width)
        var last = -Double.infinity, kept: [Int] = []
        // No motion takes longer than a day.
        for index in 0..<count where abs(times[index]) < 86_400 && times[index] > last {
            guard (0..<width).allSatisfy({ values[index * width + $0].isFinite }) else { continue }
            kept.append(index)
            last = times[index]
        }
        guard !kept.isEmpty else { return nil }
        self.times = kept.count == times.count ? times : kept.map { times[$0] }
        self.values = kept.count == values.count ? values : kept.flatMap { index in (0..<width).map { values[index * width + $0] } }
        self.kind = kind
    }

    private func value(_ index: Int) -> SIMD4<Float> { kind == .splines ? values[index * 3 + 1] : values[index] }

    func value(at time: Double, turns: Bool = false) -> SIMD4<Float> {
        guard time > times[0] else { return value(0) }
        guard time < times[times.count - 1] else { return value(times.count - 1) }
        var low = 0, high = times.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if times[middle] <= time { low = middle } else { high = middle }
        }
        let length = times[high] - times[low], t = Float((time - times[low]) / length), a = value(low), b = value(high)
        switch kind {
        case .steps: return a
        case .lines:
            guard turns else { return simd_mix(a, b, SIMD4(repeating: t)) }
            return simd_slerp(simd_quatf(vector: a).usable ?? Pose.rest.rotation, simd_quatf(vector: b).usable ?? Pose.rest.rotation, t).vector
        case .splines:
            let t2 = t * t, t3 = t2 * t, leave = values[low * 3 + 2] * Float(length), arrive = values[high * 3] * Float(length)
            let start = a * (2 * t3 - 3 * t2 + 1) + leave * (t3 - 2 * t2 + t)
            return start + b * (3 * t2 - 2 * t3) + arrive * (t3 - t2)
        }
    }
}

nonisolated extension ImportScene {
    /// How a node moves inside of its parent.
    nonisolated struct Track: Sendable {
        /// Where it is as long as a curve is missing.
        var rest: Pose
        var translation: ImportCurve?
        var rotation: ImportCurve?
        var scale: ImportCurve?

        private var curves: [ImportCurve] { [translation, rotation, scale].compactMap(\.self) }

        func pose(at time: Double) -> Pose {
            var pose = rest
            if let translation { pose.translation = translation.value(at: time).xyz }
            if let rotation { pose.rotation = simd_quatf(vector: rotation.value(at: time, turns: true)).usable ?? rest.rotation }
            if let scale { pose.scale = scale.value(at: time).xyz }
            return pose
        }

        var start: Double? { curves.map { $0.times[0] }.min() }
        var end: Double? { curves.map { $0.times[$0.times.count - 1] }.max() }

        /// Every moment that has a key.
        var times: [Double] {
            guard let first = curves.first else { return [] }
            if curves.allSatisfy({ $0.times == first.times }) { return first.times }
            return Set(curves.flatMap(\.times)).sorted()
        }

        /// Whether it jumps from key to key.
        var isStepped: Bool { !curves.isEmpty && curves.allSatisfy { $0.kind == .steps } }
        /// Whether the way from one key to the next is a straight line.
        var isStraight: Bool { curves.allSatisfy { $0.kind == .lines } }
    }
}

nonisolated extension simd_quatf {
    /// With a length of 1. Nil for something that is no rotation.
    var usable: simd_quatf? {
        let length = simd_length(vector)
        return length.isFinite && length > 1e-6 ? simd_quatf(vector: vector / length) : nil
    }
}

nonisolated extension SIMD4 where Scalar == Float {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite && w.isFinite }
}

nonisolated extension SIMD3 where Scalar == Float {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

nonisolated extension simd_float4x4 {
    init(_ pose: Pose) { self.init(translation: pose.translation, rotation: pose.rotation, scale: pose.scale) }

    /// Sixteen numbers, column by column.
    init(_ numbers: [Float]) {
        self.init(SIMD4(numbers[0...3]), SIMD4(numbers[4...7]), SIMD4(numbers[8...11]), SIMD4(numbers[12...15]))
    }

    var isFinite: Bool { columns.0.isFinite && columns.1.isFinite && columns.2.isFinite && columns.3.isFinite }
    /// Whether it can be turned around.
    var isUsable: Bool { isFinite && abs(simd_determinant(directions)) > 1e-6 }
}
