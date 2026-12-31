import Foundation
import simd

/// From where somebody looked at the model when they made a step. A timelapse can follow that.
nonisolated struct StepView: Equatable, Sendable {
    var target: SIMD3<Float>
    var yaw: Float
    var pitch: Float
    var distance: Float

    init(target: SIMD3<Float>, yaw: Float, pitch: Float, distance: Float) { (self.target, self.yaw, self.pitch, self.distance) = (target, yaw, pitch, distance) }

    init(_ camera: OrbitCamera) { self.init(target: camera.target, yaw: camera.yaw, pitch: camera.pitch, distance: camera.distance) }
}

/// The views of some steps in a form that is short enough to be written with every save. Most steps are made from the same place as the one
/// before, so a view is only there once for all of them.
nonisolated struct StoredViews: Codable, Equatable, Sendable {
    /// How many steps in a row have the same one.
    private var counts: [Int] = []
    /// Six numbers for each view. All of them are zero where nobody knows.
    private var numbers = Data()

    /// Nil when nothing is known about any of them.
    init?(_ views: [StepView?]) {
        guard views.contains(where: { $0 != nil }) else { return nil }
        for (index, view) in views.enumerated() {
            if index > 0, views[index - 1] == view { counts[counts.count - 1] += 1; continue }
            counts.append(1)
            let values = view.map { [$0.target.x, $0.target.y, $0.target.z, $0.yaw.remainder(dividingBy: 2 * .pi), $0.pitch, $0.distance] } ?? Array(repeating: 0, count: 6)
            for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { numbers.append(contentsOf: $0) } }
        }
    }

    /// One for every step, or nil when that does not add up.
    func views(of count: Int) -> [StepView?]? {
        guard counts.allSatisfy({ $0 > 0 }), counts.reduce(0, +) == count, numbers.count == counts.count * 24 else { return nil }
        let values = numbers.withUnsafeBytes { bytes in
            (0..<counts.count * 6).map { Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
        return counts.enumerated().flatMap { index, steps in
            let part = values[index * 6..<index * 6 + 6].map { $0 }, isKnown = part.allSatisfy(\.isFinite) && part[5] > 0
            return Array(repeating: isKnown ? StepView(target: SIMD3(part[0], part[1], part[2]), yaw: part[3], pitch: part[4], distance: part[5]) : nil, count: steps)
        }
    }
}
