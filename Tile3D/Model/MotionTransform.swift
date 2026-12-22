import Foundation
import simd

/// Bones and motion of a model that is moved, turned or scaled as a whole.
nonisolated extension Skeleton {
    mutating func transform(by matrix: simd_float4x4) {
        guard !isEmpty else { return }
        let next = facing.transformed(by: matrix)
        if let center { self.center = dot(matrix.transform(point: facing.side * center), next.side) }
        facing = next
        for bone in bones {
            update(bone.id) {
                ($0.head, $0.tail) = (matrix.transform(point: $0.head), matrix.transform(point: $0.tail))
                // In a mirror, the left arm is the right one.
                if matrix.isMirroring, let name = BoneSide.swapped($0.name) { $0.name = name }
            }
        }
    }
}

nonisolated extension Clip {
    /// Poses are relative to the model at rest, along the axes of the scene, so they have to turn with the model, or with
    /// the parts of it that are moved.
    mutating func transform(by matrix: simd_float4x4, where isMoved: (TrackTarget) -> Bool = { _ in true }) {
        let directions = matrix.nearestTurn
        for index in tracks.indices where isMoved(tracks[index].target) {
            tracks[index].changePoses { pose in
                let offset = matrix.transform(direction: pose.translation)
                pose = pose.turned(by: directions)
                pose.translation = offset
            }
        }
    }
}

nonisolated extension Pose {
    /// The same pose for a model that stands differently. The matrix may turn and mirror, but not scale.
    ///
    /// Scaling runs along the axes of the scene. When it is uneven and the turn is not by right angles, there is no exact
    /// counterpart, so this takes the closest one.
    func turned(by directions: simd_float3x3) -> Pose {
        let sign: Float = simd_determinant(directions) < 0 ? -1 : 1
        var next = Pose(translation: directions * translation, rotation: simd_quatf(vector: SIMD4(directions * rotation.imag * sign, rotation.real)), scale: scale)
        guard scale.x != scale.y || scale.y != scale.z else { return next }
        next.scale = (0..<3).reduce(.zero) { $0 + directions[$1] * directions[$1] * scale[$1] }
        return next
    }

    /// The same pose seen in a mirror. The direction leads from one side of the mirror to the other.
    func mirrored(across side: SIMD3<Float>) -> Pose {
        turned(by: simd_float3x3(columns: (
            SIMD3(1, 0, 0) - side * (2 * side.x), SIMD3(0, 1, 0) - side * (2 * side.y), SIMD3(0, 0, 1) - side * (2 * side.z))))
    }
}

nonisolated extension simd_float4x4 {
    /// The turn that comes closest to this matrix. It mirrors when the matrix does.
    var nearestTurn: simd_float3x3 {
        var result = directions
        guard abs(simd_determinant(result)) > 1e-4 else { return simd_float3x3(1) }
        // Every step halves what is left of stretching and shearing.
        for _ in 0..<12 {
            let next = (result + result.inverse.transpose) * 0.5
            let change = simd_distance(next.columns.0, result.columns.0) + simd_distance(next.columns.1, result.columns.1) + simd_distance(next.columns.2, result.columns.2)
            result = next
            if change < 1e-6 { break }
        }
        return result
    }
}
