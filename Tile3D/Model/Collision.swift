import Foundation
import simd

/// Makes a layer a shape that the players of a game bump into. It is never a part of the picture.
nonisolated struct Collision: Codable, Equatable, Sendable {
    /// The color of the outline. With several of them, walls and triggers can be told apart.
    enum Hue: String, Codable, CaseIterable, Sendable { case green, blue, purple, pink, orange, yellow }

    var hue = Hue.green
}

nonisolated extension ModelLayer {
    var isCollision: Bool { collision != nil }
    /// Whether the layer can be seen in pictures.
    var isShown: Bool { isVisible && !isCollision }
}

/// Ready made collisions for an object.
nonisolated enum CollisionShape: CaseIterable, Sendable {
    case box, simple, exact, empty
}

nonisolated extension SceneObject {
    /// Everything that makes up the picture of the object, hidden layers included.
    var pictureLayers: [ModelLayer] { layers.filter { !$0.isCollision } }

    /// A shape around everything that can be seen of the object. Its faces name a sheet like all others, but nobody ever sees it.
    func collisionMesh(_ shape: CollisionShape, sheet: UUID) -> Mesh {
        let shown = layers.contains(where: \.isShown) ? layers.filter(\.isShown) : pictureLayers
        let points = shown.flatMap { $0.mesh.vertices.map(\.position) }
        switch shape {
        case .empty: return Mesh()
        case .box: return Mesh(boxAround: points, sheet: sheet)
        case .simple: return Mesh(hullAround: points, sheet: sheet)
        case .exact:
            var mesh = Mesh()
            for layer in shown { mesh.append(layer.mesh) }
            mesh.removeWeights()
            mesh.updateFaces { $1.tints = Face.untinted }
            mesh.weld()
            return mesh
        }
    }
}

nonisolated extension Mesh {
    /// The smallest box around some points that stands upright. It turns with things that do not follow the axes.
    init(boxAround points: [SIMD3<Float>], sheet: UUID) {
        self.init()
        guard let first = points.first else { return }
        let low = points.reduce(first, simd_min), high = points.reduce(first, simd_max)
        let angle = Self.bestTurn(of: points.map { SIMD2($0.x, $0.z) }, low: SIMD2(low.x, low.z), high: SIMD2(high.x, high.z))
        let right = SIMD3(cos(angle), 0, sin(angle)), front = SIMD3(-sin(angle), 0, cos(angle))
        let x = points.map { dot($0, right) }, z = points.map { dot($0, front) }
        func corner(_ a: Float, _ y: Float, _ b: Float) -> SIMD3<Float> { right * a + front * b + SIMD3(0, y, 0) }
        // Flat things get a little body, because most games fall through a surface without any.
        let space: Float = 1 / 64
        let (x0, x1) = Self.widened(x.min()!, x.max()!, space), (y0, y1) = Self.widened(low.y, high.y, space), (z0, z1) = Self.widened(z.min()!, z.max()!, space)
        addCollision(polygons: [
            [corner(x0, y0, z1), corner(x1, y0, z1), corner(x1, y1, z1), corner(x0, y1, z1)],
            [corner(x1, y0, z0), corner(x0, y0, z0), corner(x0, y1, z0), corner(x1, y1, z0)],
            [corner(x1, y0, z1), corner(x1, y0, z0), corner(x1, y1, z0), corner(x1, y1, z1)],
            [corner(x0, y0, z0), corner(x0, y0, z1), corner(x0, y1, z1), corner(x0, y1, z0)],
            [corner(x0, y1, z1), corner(x1, y1, z1), corner(x1, y1, z0), corner(x0, y1, z0)],
            [corner(x0, y0, z0), corner(x1, y0, z0), corner(x1, y0, z1), corner(x0, y0, z1)]
        ], sheet: sheet)
    }

    private static func widened(_ low: Float, _ high: Float, _ least: Float) -> (Float, Float) {
        high - low >= least ? (low, high) : ((low + high - least) / 2, (low + high + least) / 2)
    }

    /// How far a box has to turn to fit best. Zero unless that makes it clearly smaller.
    private static func bestTurn(of points: [SIMD2<Float>], low: SIMD2<Float>, high: SIMD2<Float>) -> Float {
        let hull = convexHull(points), straight = (high.x - low.x) * (high.y - low.y)
        var best: (angle: Float, area: Float) = (0, straight * 0.96)
        for index in hull.indices {
            let side = hull[(index + 1) % hull.count] - hull[index]
            guard simd_length(side) > 1e-4 else { continue }
            let angle = remainder(atan2(side.y, side.x), .pi / 2), right = SIMD2(cos(angle), sin(angle)), up = SIMD2(-right.y, right.x)
            let x = hull.map { dot($0, right) }, y = hull.map { dot($0, up) }
            let area = (x.max()! - x.min()!) * (y.max()! - y.min()!)
            if area < best.area { best = (angle, area) }
        }
        return best.angle
    }

    private static func convexHull(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let sorted = Set(points.map { ($0 * 4096).rounded(.toNearestOrAwayFromZero) / 4096 }).sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard sorted.count > 2 else { return sorted }
        func half(_ points: some Sequence<SIMD2<Float>>) -> [SIMD2<Float>] {
            var result: [SIMD2<Float>] = []
            for point in points {
                while result.count > 1, case let a = result[result.count - 2], case let b = result[result.count - 1],
                      (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x) <= 0 { result.removeLast() }
                result.append(point)
            }
            return result.dropLast()
        }
        return half(sorted) + half(sorted.reversed())
    }

    /// A convex shape with few faces around some points: a box, with everything cut off that sticks out from the points.
    init(hullAround points: [SIMD3<Float>], sheet: UUID) {
        self.init(boxAround: points, sheet: sheet)
        guard let first = points.first else { return }
        let size = points.reduce(first, simd_max) - points.reduce(first, simd_min), length = simd_length(size)
        // Something flat has nothing to cut off.
        guard size.min() > length * 0.02 else { return }
        var polygons = faces.indices.map { positions(of: $0) }
        // The corners of a box lie in these directions, seen in the proportions of the points, and so do the middles of its edges.
        let directions = [-1, 0, 1].flatMap { x in [-1, 0, 1].flatMap { y in [-1, 0, 1].map { z in SIMD3<Float>(x, y, z) } } }
            .filter { simd_length_squared($0) > 1.5 }.map { simd_normalize($0 / simd_max(size, SIMD3(repeating: length * 0.02))) }
        for direction in directions {
            let reach = points.map { dot($0, direction) }.max()!, now = polygons.joined().map { dot($0, direction) }.max()!
            // Small corners are not worth a face.
            if now - reach > length * 0.035 { polygons = Self.cut(polygons, along: direction, at: reach) }
        }
        self = Mesh()
        addCollision(polygons: polygons, sheet: sheet)
    }

    /// Takes away the part of a closed convex shape that lies beyond a plane, and closes it again.
    private static func cut(_ polygons: [[SIMD3<Float>]], along normal: SIMD3<Float>, at reach: Float) -> [[SIMD3<Float>]] {
        var rim: [SIMD3<Float>] = []
        var result = polygons.compactMap { polygon -> [SIMD3<Float>]? in
            var kept: [SIMD3<Float>] = []
            for index in polygon.indices {
                let a = polygon[index], b = polygon[(index + 1) % polygon.count], from = dot(a, normal) - reach, to = dot(b, normal) - reach
                if from <= 1e-5 { kept.append(a) }
                if abs(from) <= 1e-5 { rim.append(a) }
                if from > 1e-5 && to < -1e-5 || from < -1e-5 && to > 1e-5 {
                    let point = simd_mix(a, b, SIMD3(repeating: from / (from - to)))
                    kept.append(point)
                    rim.append(point)
                }
            }
            return kept.count > 2 ? kept : nil
        }
        // The lid goes around the points where the sides were cut.
        guard !rim.isEmpty else { return result }
        let center = rim.reduce(.zero, +) / Float(rim.count), axis = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3(1, 0, 0)
        let right = simd_normalize(cross(axis, normal)), up = cross(normal, right)
        var lid: [SIMD3<Float>] = []
        for point in rim.sorted(by: { atan2(dot($0 - center, up), dot($0 - center, right)) < atan2(dot($1 - center, up), dot($1 - center, right)) }) {
            if !lid.contains(where: { simd_distance($0, point) < 1e-4 }) { lid.append(point) }
        }
        if lid.count > 2 { result.append(lid) }
        return result
    }

    /// Adds flat, convex polygons that go around counterclockwise.
    private mutating func addCollision(polygons: [[SIMD3<Float>]], sheet: UUID) {
        for polygon in polygons {
            var corner = 1
            while corner + 1 < polygon.count {
                let points = corner + 2 < polygon.count ? [polygon[0], polygon[corner], polygon[corner + 1], polygon[corner + 2]] : [polygon[0], polygon[corner], polygon[corner + 1]]
                setFace(points, uv: Array(repeating: .zero, count: points.count), sheet: sheet)
                corner += points.count - 2
            }
        }
    }
}

nonisolated extension Project {
    /// Whether anything in the scene is a collision.
    var hasCollisions: Bool { objects.contains { $0.layers.contains(where: \.isCollision) } }

    /// Adds a collision to an object, below all of its other layers. Returns its id.
    mutating func addCollision(_ shape: CollisionShape, to id: UUID) -> UUID? {
        guard let index = objectIndex(id), let sheet = mostUsedSheet else { return nil }
        // Another color for every one of them, as long as there are enough.
        let used = objects[index].layers.compactMap { $0.collision?.hue }, hue = Collision.Hue.allCases.first { !used.contains($0) } ?? .green
        var layer = ModelLayer(name: focusing(on: id).freeLayerName(like: String(localized: "Collision")), mesh: objects[index].collisionMesh(shape, sheet: sheet))
        (layer.collision, layer.ignoresBones) = (Collision(hue: hue), true)
        objects[index].layers.insert(layer, at: 0)
        return layer.id
    }

    /// The layer that work goes on with when nothing else says so.
    var topLayer: ModelLayer? { layers.last { !$0.isCollision } ?? layers.last }
}
