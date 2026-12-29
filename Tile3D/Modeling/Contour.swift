import CoreGraphics
import simd

/// Edges that can be part of the outline of a mesh, with the tiles beside them.
///
/// Which of them are depends on the point of view: those between a tile that faces the viewer and one that does not.
nonisolated struct Contour: Sendable {
    private struct Side {
        var start: SIMD3<Float>
        var end: SIMD3<Float>
        var normals: (SIMD3<Float>, SIMD3<Float>)
        /// Nothing continues here, so this always is an outline.
        var isRim: Bool
    }

    private var sides: [Side] = []

    init(_ mesh: Mesh) {
        let normals = mesh.faces.indices.map { mesh.normal(of: $0) }
        for (edge, faces) in EdgeTable(mesh).pairs {
            let first = normals[faces.0], second = faces.1.map { normals[$0] }
            // Between tiles of a flat surface there never is one.
            if let second, dot(first, second) > 0.9999 { continue }
            sides.append(Side(start: mesh.position(edge.a), end: mesh.position(edge.b), normals: (first, second ?? first), isRim: second == nil))
        }
    }

    /// The outline as ways that go on for as long as they can. One that ends where it began is closed.
    ///
    /// See through lines have no dots where they meet when they are drawn as one way.
    func paths(_ camera: OrbitCamera, in size: CGSize, moved matrix: simd_float4x4) -> [[SIMD3<Float>]] {
        let lines = lines(camera, moved: matrix)
        guard lines.count < 4000 else { return lines.map { [$0.0, $0.1] } }
        var meeting: [SIMD3<Float>: [Int]] = [:], isDone = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() { for point in [line.0, line.1] { meeting[point, default: []].append(index) } }
        func follow(_ path: inout [SIMD3<Float>]) {
            while let last = path.last, let next = meeting[last]?.first(where: { !isDone[$0] }) {
                isDone[next] = true
                path.append(lines[next].0 == last ? lines[next].1 : lines[next].0)
            }
        }
        return lines.indices.compactMap { index in
            guard !isDone[index] else { return nil }
            isDone[index] = true
            var path = [lines[index].0, lines[index].1]
            follow(&path)
            if path.first != path.last {
                path.reverse()
                follow(&path)
            }
            return Self.simplified(path, camera, size)
        }
    }

    /// Leaves out all points that nobody would miss on the screen. A finely divided model has hundreds of them, and lines get darker where many
    /// short pieces follow each other.
    ///
    /// From the last point that stays, a straight line has to come close to everything that is left out. That leaves less and less room for its
    /// direction, until something does not fit anymore.
    private static func simplified(_ path: [SIMD3<Float>], _ camera: OrbitCamera, _ size: CGSize) -> [SIMD3<Float>] {
        let places = path.compactMap { camera.project($0, in: size).map { SIMD2(Float($0.x), Float($0.y)) } }, slack: Float = 0.4
        guard path.count > 3, places.count == path.count else { return path }
        var result = [path[0]], base = places[0], last: Int?, start: Float = 0, low: Float = 0, high: Float = 0, farthest: Float = 0, index = 1
        while index < path.count {
            let way = places[index] - base, length = simd_length(way), angle = atan2(way.y, way.x), room = asin(min(slack / max(length, slack), 1))
            if let corner = last {
                let turn = remainder(angle - start, 2 * .pi)
                guard length > farthest - slack, turn >= low, turn <= high else {
                    result.append(path[corner])
                    (base, last) = (places[corner], nil)
                    continue
                }
                (last, low, high, farthest) = (index, max(low, turn - room), min(high, turn + room), max(farthest, length))
            } else if length > 1.5 {
                // Whatever is closer says nothing about the direction.
                (last, start, low, high, farthest) = (index, angle, -room, room, length)
            }
            index += 1
        }
        return result + [path[path.count - 1]]
    }

    /// The outline of the mesh after it was moved by a matrix.
    private func lines(_ camera: OrbitCamera, moved matrix: simd_float4x4) -> [(SIMD3<Float>, SIMD3<Float>)] {
        // Looks from where the viewer would be if the mesh had stayed. That is right for any matrix.
        let back = matrix.inverse, viewer = back.transform(point: camera.position), direction = back.transform(direction: camera.back)
        let isMoved = matrix != .identity
        return sides.compactMap { side in
            if !side.isRim {
                let way = camera.isOrthographic ? direction : viewer - side.start
                guard (dot(side.normals.0, way) > 0) != (dot(side.normals.1, way) > 0) else { return nil }
            }
            return isMoved ? (matrix.transform(point: side.start), matrix.transform(point: side.end)) : (side.start, side.end)
        }
    }
}

nonisolated extension SceneFrame {
    /// Draws the line around objects that are in hand.
    mutating func addOutline(of contours: [Contour], moved: simd_float4x4 = .identity, size: CGSize) {
        for contour in contours {
            let paths = contour.paths(camera, in: size, moved: moved)
            // The light rim comes first, so that it never covers a line.
            for path in paths { overlay.path(path, colors.halo.opacity(0.7), width: 6) }
            for path in paths {
                overlay.path(path, colors.selection, width: 3.5)
                // Hidden parts shine through a little.
                overlay.path(path, colors.selection.opacity(0.3), width: 2, onTop: true)
            }
        }
    }
}
