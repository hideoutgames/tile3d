import Foundation
import simd

/// How something stands compared to when it was made: how far it is turned around each axis, and how large it is along its own sides.
///
/// Tiles are stored right where they are in the scene, and this changes nothing about them. It is only there for people, who want to read how
/// far something is turned, and to type another number.
nonisolated struct Stance: Codable, Hashable, Sendable {
    /// In degrees. The turn around Y comes last, as in most engines, so it always turns things on the spot.
    var turn = SIMD3<Float>.zero
    var scale = SIMD3<Float>.one

    /// Where the sides of the thing point to. Right angles are exact, so that everything stays on the grid.
    var directions: simd_float3x3 {
        let s = SIMD3(__sinpif(turn.x / 180), __sinpif(turn.y / 180), __sinpif(turn.z / 180))
        let c = SIMD3(__cospif(turn.x / 180), __cospif(turn.y / 180), __cospif(turn.z / 180))
        return simd_float3x3(
            SIMD3(c.y * c.z + s.y * s.x * s.z, c.x * s.z, c.y * s.x * s.z - s.y * c.z),
            SIMD3(s.y * s.x * c.z - c.y * s.z, c.x * c.z, s.y * s.z + c.y * s.x * c.z),
            SIMD3(s.y * c.x, -s.x, c.y * c.x))
    }

    /// The change that leads from this stance to another one, around a point that stays where it is.
    func way(to next: Stance, around center: SIMD3<Float>) -> simd_float4x4 {
        let change = next.directions * simd_float3x3(diagonal: next.scale / scale) * directions.transpose
        return .around(center, simd_float4x4(change))
    }

    /// The stance after something was moved, turned, stretched or flipped along the axes of the scene.
    func after(_ matrix: simd_float4x4) -> Stance {
        let change = simd_float3x3(matrix.columns.0.xyz, matrix.columns.1.xyz, matrix.columns.2.xyz)
        guard change != matrix_identity_float3x3 else { return self }
        let old = directions, sides = change * old * simd_float3x3(diagonal: scale)
        // Flipped things are not turned inside out. They are other things, and stand the way that is closest to how they stood before.
        let ways = simd_determinant(sides) < 0 ? (0..<3).map { axis in
            var ways = SIMD3<Float>.one
            ways[axis] = -1
            return sides * simd_float3x3(diagonal: ways)
        } : [sides]
        let next = ways.map { simd_float4x4($0).nearestTurn }.max { ($0 * old.transpose).trace < ($1 * old.transpose).trace }!
        let lengths = SIMD3(simd_length(sides.columns.0), simd_length(sides.columns.1), simd_length(sides.columns.2))
        let isTurned = simd_distance(next.columns.0, old.columns.0) + simd_distance(next.columns.1, old.columns.1) > 1e-5
        return Stance(turn: isTurned ? Self.turn(next, near: turn) : turn, scale: (lengths * 1e5).rounded(.toNearestOrAwayFromZero) / 1e5)
    }

    /// Reads the turn out of a matrix. There is always more than one way to say the same, and people expect the one that is closest to
    /// what they saw before.
    private static func turn(_ directions: simd_float3x3, near old: SIMD3<Float>) -> SIMD3<Float> {
        let (a, b, c) = directions.columns, flat = hypot(c.x, c.z)
        var turn = SIMD3(atan2(-c.y, flat), atan2(c.x, c.z), atan2(a.y, b.y))
        if flat < 1e-4 {
            // Looking straight up or down, the other two do the same thing. The last one stays what it was.
            turn.z = old.z * .pi / 180
            turn.y = c.y < 0 ? turn.z + atan2(b.x, a.x) : atan2(-b.x, a.x) - turn.z
        }
        let other = SIMD3(.pi - turn.x, turn.y + .pi, turn.z + .pi)
        return [turn, other].map { settled($0 * 180 / .pi) }.min { gap($0, old) < gap($1, old) }!
    }

    private static func gap(_ turn: SIMD3<Float>, _ old: SIMD3<Float>) -> Float {
        (0..<3).reduce(0) { $0 + abs(remainder(turn[$1] - old[$1], 360)) }
    }

    /// Half a turn at most, without the tiny errors of the way there.
    private static func settled(_ turn: SIMD3<Float>) -> SIMD3<Float> {
        var result = SIMD3<Float>.zero
        for axis in 0..<3 {
            let value = (remainder(turn[axis], 360) * 1000).rounded() / 1000
            result[axis] = value == -180 ? 180 : value + 0
        }
        return result
    }
}

nonisolated extension Stance? {
    /// The stance after a change. Nil stands for things that are still the way they were made, like most of them.
    func after(_ matrix: simd_float4x4) -> Stance? {
        let next = (self ?? Stance()).after(matrix)
        return next == Stance() ? nil : next
    }
}

private nonisolated extension simd_float3x3 {
    var trace: Float { columns.0.x + columns.1.y + columns.2.z }
}

private nonisolated extension simd_float4x4 {
    init(_ part: simd_float3x3) {
        self.init(columns: (SIMD4(part.columns.0, 0), SIMD4(part.columns.1, 0), SIMD4(part.columns.2, 0), SIMD4(0, 0, 0, 1)))
    }
}
