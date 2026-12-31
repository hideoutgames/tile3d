import CoreGraphics
import Foundation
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

nonisolated extension Mesh {
    /// A few points that tell how much room it needs at rest, seen from any side.
    var outerPoints: [SIMD3<Float>] { SIMD3.outermost(of: vertices.lazy.map(\.position)) }
}

nonisolated extension SIMD3 where Scalar == Float {
    static func outermost(of points: some Sequence<SIMD3<Float>>) -> [SIMD3<Float>] {
        var result = Outermost<SIMD3<Float>>()
        for point in points { result.add(point, point) }
        return result.values
    }
}

nonisolated extension Project {
    /// The scene without anything that can only be seen through, such as smoke. In a picture it would make everything else small.
    var withoutHaze: Project {
        let pictures = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, $0.composite) })
        func isHaze(_ mesh: Mesh) -> Bool {
            !mesh.isEmpty && mesh.faces.allSatisfy { face in
                guard let picture = pictures[face.sheet] else { return false }
                let middle = (face.uvBounds.min + face.uvBounds.max) / 2, x = Int(middle.x), y = Int(middle.y)
                guard x >= 0, y >= 0, x < picture.width, y < picture.height else { return false }
                return (1..<250).contains(picture[x, y].a)
            }
        }
        var result = self
        for object in objects.indices {
            for layer in objects[object].layers.indices where isHaze(objects[object].layers[layer].mesh) { result.objects[object].layers[layer].mesh = Mesh() }
        }
        return result.isSceneEmpty ? self : result
    }

    /// How the parts of an object stand at one moment.
    typealias ObjectPose = (SceneObject) -> (TrackTarget) -> Pose

    /// The same for all objects.
    func outerPoints(_ poses: [(TrackTarget) -> Pose]) -> [SIMD3<Float>] { outerPoints(at: poses.map { pose in { _ in pose } }) }

    /// A few points that tell how much room everything visible needs at some moments, seen from any side.
    func outerPoints(at moments: [ObjectPose]) -> [SIMD3<Float>] { outerPoints(at: moments) { $0.mesh.outerVertices } }

    fileprivate func outerPoints(at moments: [ObjectPose], of outerVertices: (ModelLayer) -> [Vertex]) -> [SIMD3<Float>] {
        var result = Outermost<SIMD3<Float>>()
        for object in objects where object.isVisible {
            let parts = object.layers.filter(\.isShown).map { (layer: $0.id, vertices: outerVertices($0)) }
            let alone = alone(object), skeleton = object.skeleton
            for moment in moments {
                let pose = moment(object), bones = skeleton.skinMatrices { pose(.bone($0)) }, moves = alone.layerMatrices { pose(.layer($0)) }
                for part in parts {
                    for vertex in part.vertices {
                        var position = SIMD3<Float>.zero, total: Float = 0
                        for slot in 0..<4 where vertex.weights[slot] > 0 {
                            guard let bone = skeleton.index(of: Int(vertex.bones[slot])) else { continue }
                            position += bones[bone].transform(point: vertex.position) * vertex.weights[slot]
                            total += vertex.weights[slot]
                        }
                        let own = total > 0 ? position / total : vertex.position, place = moves[part.layer]?.transform(point: own) ?? own
                        result.add(place, place)
                    }
                }
            }
        }
        return result.values
    }
}

private nonisolated extension Mesh {
    /// Everything that follows the same bone keeps its shape, so only its own outermost points matter.
    var outerVertices: [Vertex] {
        var groups: [Int32: Outermost<Vertex>] = [:]
        for vertex in vertices {
            let slot = (0..<4).max { vertex.weights[$0] < vertex.weights[$1] }!
            groups[vertex.isWeighted ? vertex.bones[slot] : -1, default: Outermost()].add(vertex.position, vertex)
        }
        return groups.values.flatMap(\.values)
    }
}

/// Looks for the outermost points of a mesh only once, so that a scene of many objects takes no longer than what has changed in it.
final class OuterPointFinder {
    private var known: [UUID: (mesh: Revision, vertices: [Vertex])] = [:]

    func points(of project: Project, at moments: [Project.ObjectPose]) -> [SIMD3<Float>] {
        var used: Set<UUID> = []
        defer { known = known.filter { used.contains($0.key) } }
        return project.outerPoints(at: moments) { layer in
            used.insert(layer.id)
            if let old = known[layer.id], old.mesh == layer.mesh.revision { return old.vertices }
            let vertices = layer.mesh.outerVertices
            known[layer.id] = (layer.mesh.revision, vertices)
            return vertices
        }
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
        approach(points, around: center, area, of: size) { camera, missing, _ in
            camera.offset += SIMD2(-missing.x, missing.y) / SIMD2(Float(size.width), Float(size.height)) * 2
        }
    }

    /// Moves back and sideways until all points fill an area of the view. From then on, the camera circles and zooms
    /// around whatever is in the middle of that area.
    mutating func compose(_ points: [SIMD3<Float>], around center: SIMD3<Float>, in area: CGRect, of size: CGSize) {
        offset = SIMD2(Float(area.midX / size.width) * 2 - 1, 1 - Float(area.midY / size.height) * 2)
        approach(points, around: center, area, of: size) { camera, missing, share in
            let way = missing * share * camera.unitsPerPoint(at: camera.target, in: size)
            camera.target += camera.right * way.x - camera.up * way.y
        }
    }

    /// The shape on screen changes with every step closer, so this takes a few rounds. Whatever is closer to the camera moves and grows faster, and with
    /// something long that is a lot. So every round goes by how far away the outermost points are, and is exact for as long as these are the same ones.
    ///
    /// `shift` hears how far the points are from the middle of the area, and how far away the outermost ones are along both axes, as a share of the distance.
    private mutating func approach(
        _ points: [SIMD3<Float>], around center: SIMD3<Float>, _ area: CGRect, of size: CGSize, shift: (inout OrbitCamera, SIMD2<Float>, SIMD2<Float>) -> Void
    ) {
        guard !points.isEmpty, area.width > 1, area.height > 1 else { return }
        target = center
        (coveredHeight, coveredWidth) = (0, 0)
        distance = max(points.map { simd_distance($0, center) }.max()! * 4, 1)
        let nearest = isOrthographic ? 0 : points.map { dot($0 - center, back) }.max()!
        let middle = SIMD2(Float(area.midX), Float(area.midY)), room = SIMD2(Float(area.width), Float(area.height))
        for _ in 0..<8 {
            guard let seen = edges(of: points, in: size) else { return }
            let missing = (seen.low + seen.high) / 2 - middle
            shift(&self, missing, 2 * seen.lowDepth * seen.highDepth / (seen.lowDepth + seen.highDepth) / distance)
            guard let seen = edges(of: points, in: size), let start = project(target, in: size) else { return }
            let axis = SIMD2(Float(start.x), Float(start.y)), length = seen.high - seen.low
            let growth = (seen.high - axis) / seen.highDepth - (seen.low - axis) / seen.lowDepth
            /// The distance from which it fits along one of the axes.
            func fitting(_ axis: Int) -> Float { distance + (growth[axis] > 0 ? length[axis] / growth[axis] : distance) * (length[axis] / room[axis] - 1) }
            // The larger one counts, and the camera never comes past what is nearest.
            let next = max(fitting(0), fitting(1), nearest + (distance - nearest) / 10), isThere = abs(next - distance) < distance * 1e-5 && simd_length(missing) < room.min() * 1e-4
            distance = min(max(next, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
            if isThere { return }
        }
    }

    /// The outermost points on screen along both axes, and how far away from the camera they are. Nil when one of them is behind it.
    private func edges(of points: [SIMD3<Float>], in size: CGSize) -> (low: SIMD2<Float>, high: SIMD2<Float>, lowDepth: SIMD2<Float>, highDepth: SIMD2<Float>)? {
        var low = SIMD2<Float>(repeating: .infinity), high = -low, lowDepth = SIMD2(repeating: distance), highDepth = lowDepth
        for point in points {
            guard let seen = project(point, in: size) else { return nil }
            let place = SIMD2(Float(seen.x), Float(seen.y)), depth = isOrthographic ? distance : -dot(point - position, back)
            for axis in 0..<2 {
                if place[axis] < low[axis] { (low[axis], lowDepth[axis]) = (place[axis], depth) }
                if place[axis] > high[axis] { (high[axis], highDepth[axis]) = (place[axis], depth) }
            }
        }
        return (low, high, lowDepth, highDepth)
    }
}
