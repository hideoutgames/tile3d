import CoreGraphics
import simd

nonisolated extension SIMD3 where Scalar == Float {
    /// Turns around the vertical axis, the same way as the horizontal angle of a camera.
    func turned(by angle: Float) -> SIMD3<Float> { SIMD3(x * cos(angle) + z * sin(angle), y, z * cos(angle) - x * sin(angle)) }
}

/// Keeps what sticks out farthest in many directions.
private nonisolated struct Outermost<Value> {
    private static var directions: [SIMD3<Float>] {
        (0..<40).map { index in
            let height = 1 - (Float(index) + 0.5) / 20, angle = Float(index) * 2.39996
            return SIMD3(cos(angle) * (1 - height * height).squareRoot(), height, sin(angle) * (1 - height * height).squareRoot())
        }
    }

    private let directions = Outermost.directions
    private var found: [(reach: Float, value: Value)?] = Array(repeating: nil, count: 40)
    var values: [Value] { found.compactMap { $0?.value } }

    mutating func add(_ point: SIMD3<Float>, _ value: Value) {
        for index in directions.indices {
            let reach = dot(point, directions[index])
            if reach > found[index]?.reach ?? -.infinity { found[index] = (reach, value) }
        }
    }
}

nonisolated extension Project {
    /// The model without layers that can only be seen through, such as smoke. In a picture they would make everything else small.
    var withoutHaze: Project {
        let pictures = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, $0.composite) })
        var result = self
        result.layers.removeAll { layer in
            !layer.mesh.isEmpty && layer.mesh.faces.allSatisfy { face in
                guard let picture = pictures[face.sheet] else { return false }
                let middle = (face.uvBounds.min + face.uvBounds.max) / 2, x = Int(middle.x), y = Int(middle.y)
                guard x >= 0, y >= 0, x < picture.width, y < picture.height else { return false }
                return (1..<250).contains(picture[x, y].a)
            }
        }
        return result.isEmpty ? self : result
    }

    /// A few points that tell how much room the visible model needs in some poses, seen from any side.
    func outerPoints(_ poses: [(TrackTarget) -> Pose]) -> [SIMD3<Float>] {
        // Everything that follows the same bone keeps its shape, so only its own outermost points matter.
        let parts = layers.filter(\.isVisible).map { layer in
            var groups: [Int32: Outermost<Vertex>] = [:]
            for vertex in layer.mesh.vertices {
                let slot = (0..<4).max { vertex.weights[$0] < vertex.weights[$1] }!
                groups[vertex.isWeighted ? vertex.bones[slot] : -1, default: Outermost()].add(vertex.position, vertex)
            }
            return (layer: layer, vertices: groups.values.flatMap(\.values))
        }
        var result = Outermost<SIMD3<Float>>()
        for pose in poses {
            let bones = skeleton.skinMatrices { pose(.bone($0)) }
            for part in parts {
                let matrix = part.layer.matrix(for: pose(.layer(part.layer.id)))
                for vertex in part.vertices {
                    var position = SIMD3<Float>.zero, total: Float = 0
                    for slot in 0..<4 where vertex.weights[slot] > 0 {
                        guard let bone = skeleton.index(of: Int(vertex.bones[slot])) else { continue }
                        position += bones[bone].transform(point: vertex.position) * vertex.weights[slot]
                        total += vertex.weights[slot]
                    }
                    let place = matrix.transform(point: total > 0 ? position / total : vertex.position)
                    result.add(place, place)
                }
            }
        }
        return result.values
    }
}

nonisolated extension OrbitCamera {
    /// Walks around a place without changing where it is in the picture.
    mutating func turn(by angle: Float, around center: SIMD3<Float>) {
        target = center + (target - center).turned(by: angle)
        yaw += angle
    }

    /// Moves back until all points fill an area of the view, and keeps circling the same place.
    mutating func fit(_ points: [SIMD3<Float>], around center: SIMD3<Float>, into area: CGRect, of size: CGSize) {
        guard !points.isEmpty, area.width > 1, area.height > 1 else { return }
        target = center
        coveredHeight = 0
        distance = max(points.map { simd_distance($0, center) }.max()! * 4, 1)
        // The closer the camera gets, the more the shape on screen changes, so this takes a few rounds.
        for _ in 0..<8 {
            let places = points.compactMap { project($0, in: size) }
            guard places.count == points.count else { return }
            let left = places.map(\.x).min()!, right = places.map(\.x).max()!, top = places.map(\.y).min()!, bottom = places.map(\.y).max()!
            offset.x += Float((area.midX - (left + right) / 2) / size.width * 2)
            offset.y += Float(((top + bottom) / 2 - area.midY) / size.height * 2)
            let factor = min(area.width / max(right - left, 1), area.height / max(bottom - top, 1))
            distance = min(max(distance / Float(factor), Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
        }
    }
}
