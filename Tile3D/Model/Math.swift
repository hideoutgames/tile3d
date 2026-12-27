import Foundation
import simd
import Synchronization

/// A value that changes whenever the content it belongs to changes. Used as a cache key.
nonisolated struct Revision: Hashable, Sendable {
    private static let counter = Atomic<UInt64>(0)
    private let value: UInt64

    init() {
        value = Self.counter.wrappingAdd(1, ordering: .relaxed).newValue
    }
}

nonisolated struct Ray: Sendable {
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>

    func point(at distance: Float) -> SIMD3<Float> { origin + direction * distance }

    func distance(toPlaneAt point: SIMD3<Float>, normal: SIMD3<Float>) -> Float? {
        let slope = dot(direction, normal)
        guard abs(slope) > 1e-5 else { return nil }
        let t = dot(point - origin, normal) / slope
        return t > 0 ? t : nil
    }

    func distance(toTriangle a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
        let ab = b - a, ac = c - a
        let p = cross(direction, ac)
        let det = dot(ab, p)
        guard abs(det) > 1e-8 else { return nil }
        let inv = 1 / det
        let s = origin - a
        let u = dot(s, p) * inv
        guard u >= -1e-5, u <= 1 + 1e-5 else { return nil }
        let q = cross(s, ab)
        let v = dot(direction, q) * inv
        guard v >= -1e-5, u + v <= 1 + 1e-5 else { return nil }
        let t = dot(ac, q) * inv
        return t > 1e-4 ? t : nil
    }

    /// The parameter along `axis` (through `point`) that is closest to this ray.
    func parameter(alongAxis axis: SIMD3<Float>, through point: SIMD3<Float>) -> Float? {
        let w = point - origin
        let b = dot(axis, direction)
        let denominator = 1 - b * b
        guard denominator > 1e-4 else { return nil }
        return (b * dot(direction, w) - dot(axis, w)) / denominator
    }
}

nonisolated extension SIMD3 where Scalar == Float {
    static let right = SIMD3<Float>(1, 0, 0)
    static let up = SIMD3<Float>(0, 1, 0)
    static let forward = SIMD3<Float>(0, 0, 1)

    func snapped(to step: Float) -> SIMD3<Float> {
        guard step > 0 else { return self }
        return (self / step).rounded(.toNearestOrAwayFromZero) * step
    }

    var normalizedOrZero: SIMD3<Float> {
        let length = simd_length(self)
        return length > 1e-8 ? self / length : .zero
    }
}

nonisolated extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

nonisolated extension simd_float4x4 {
    static let identity = matrix_identity_float4x4

    init(translation t: SIMD3<Float>) {
        self.init(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t, 1)))
    }

    init(scale s: SIMD3<Float>) {
        self.init(diagonal: SIMD4(s, 1))
    }

    init(translation t: SIMD3<Float>, rotation r: simd_quatf, scale s: SIMD3<Float> = .one) {
        self = simd_float4x4(translation: t) * simd_float4x4(r) * simd_float4x4(scale: s)
    }

    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY / 2)
        let z = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4(y / aspect, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }

    static func orthographic(height: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let width = height * aspect
        return simd_float4x4(columns: (
            SIMD4(2 / width, 0, 0, 0), SIMD4(0, 2 / height, 0, 0),
            SIMD4(0, 0, 1 / (near - far), 0), SIMD4(0, 0, near / (near - far), 1)))
    }

    static func look(from eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, back: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(right.x, up.x, back.x, 0), SIMD4(right.y, up.y, back.y, 0), SIMD4(right.z, up.z, back.z, 0),
            SIMD4(-dot(right, eye), -dot(up, eye), -dot(back, eye), 1)))
    }

    func transform(point p: SIMD3<Float>) -> SIMD3<Float> { (self * SIMD4(p, 1)).xyz }
    func transform(direction d: SIMD3<Float>) -> SIMD3<Float> { (self * SIMD4(d, 0)).xyz }

    var translation: SIMD3<Float> { columns.3.xyz }
}

nonisolated extension Array {
    /// The raw bytes of a trivial element array, used for compact storage.
    var bytes: Data { withUnsafeBytes { Data($0) } }

    init(bytes: Data) {
        let count = bytes.count / MemoryLayout<Element>.stride
        self = Array(unsafeUninitializedCapacity: count) { buffer, initialized in
            _ = bytes.copyBytes(to: buffer, count: count * MemoryLayout<Element>.stride)
            initialized = count
        }
    }
}

nonisolated extension Int {
    /// Rounds down, also below zero.
    func divided(by length: Int) -> Int { self >= 0 ? self / length : -((length - 1 - self) / length) }
}

nonisolated extension SIMD2 where Scalar == Int {
    /// Rounds down, also below zero.
    func divided(by length: Int) -> SIMD2<Int> { SIMD2(x.divided(by: length), y.divided(by: length)) }
}
