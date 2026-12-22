import Foundation
import simd

/// How a model stands: where its front is, and which way is up for it.
nonisolated struct Facing: Hashable, Sendable {
    let forward: SIMD3<Float>
    let up: SIMD3<Float>

    /// Along positive z, which is where models face unless something else is known.
    static let front = Facing(forward: .forward)
    static let right = front.next
    static let back = right.next
    static let left = back.next

    init(forward: SIMD3<Float>, up: SIMD3<Float> = .up) {
        let ahead = forward.normalizedOrZero, above = up.across(ahead).normalizedOrZero
        // Something without any size points nowhere.
        let isKnown = ahead != .zero && above != .zero
        (self.forward, self.up) = isKnown ? (ahead.straightened, above.straightened) : (.forward, .up)
    }

    /// Toward the model's own left side.
    var side: SIMD3<Float> { cross(up, forward) }

    /// The axis of the scene that leads from one side of the model to the other. Nil when it stands at an angle.
    var mirrorAxis: Int? { (0..<3).first { abs(side[$0]) == 1 } }

    /// Turns something that faces positive z so that it stands this way.
    var turn: simd_quatf { simd_quatf(simd_float3x3(side, up, forward)) }

    /// A quarter turn further. The front goes to the left side.
    var next: Facing { Facing(forward: side, up: up) }

    func transformed(by matrix: simd_float4x4) -> Facing {
        Facing(forward: matrix.transform(direction: forward), up: matrix.transform(direction: up))
    }
}

nonisolated extension Facing: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Files from before models could be turned by any angle name one of four directions.
        if let name = try? container.decode(String.self) {
            self = ["right": .right, "back": .back, "left": .left][name] ?? .front
            return
        }
        let directions = try container.decode([SIMD3<Float>].self)
        guard directions.count == 2 else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected two directions.") }
        self.init(forward: directions[0], up: directions[1])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([forward, up])
    }
}

private nonisolated extension SIMD3 where Scalar == Float {
    /// Takes away the tiny errors of right angles, so that both sides of a model match exactly.
    var straightened: SIMD3<Float> {
        let near = rounded(.toNearestOrAwayFromZero)
        return simd_distance(near, self) < 1e-5 ? near : self
    }
}
