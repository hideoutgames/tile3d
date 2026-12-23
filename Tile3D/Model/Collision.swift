import Foundation
import simd

/// Makes a layer a shape that the players of a game bump into. It is never a part of the picture.
nonisolated struct Collision: Codable, Equatable, Sendable {
    /// The color of the outline. With several of them, walls and triggers can be told apart.
    enum Hue: String, Codable, CaseIterable, Sendable { case green, blue, purple, pink, orange, yellow }

    var hue = Hue.green
    /// Whether it is made from the level that it belongs to, whenever that changes. Nil for all others.
    var followsLevel: Bool?
}

nonisolated extension ModelLayer {
    var isCollision: Bool { collision != nil }
    /// Whether the layer can be seen in pictures.
    var isShown: Bool { isVisible && !isCollision }
}

/// Ready made collisions for an object.
nonisolated enum CollisionShape: CaseIterable, Sendable {
    /// Follows the model with a few simple shapes.
    case automatic
    /// One shape around everything.
    case box, simple
    /// Every tile of the model.
    case exact
}

nonisolated extension SceneObject {
    /// Everything that makes up the picture of the object, hidden layers included.
    var pictureLayers: [ModelLayer] { layers.filter { !$0.isCollision } }

    /// A shape around everything that can be seen of the object. Its faces name a sheet like all others, but nobody ever sees it.
    func collisionMesh(_ shape: CollisionShape, sheets: [Sheet]) -> Mesh {
        guard let sheet = sheets.first?.id else { return Mesh() }
        let shown = layers.contains(where: \.isShown) ? layers.filter(\.isShown) : pictureLayers
        let points = shown.flatMap { $0.mesh.vertices.map(\.position) }
        switch shape {
        case .automatic:
            let tiles = Self.solidTiles(of: shown.map(\.mesh), sheets: sheets)
            var mesh = Mesh()
            for points in ConvexParts(tiles).points { mesh.append(Mesh(hullAround: points, sheet: sheet)) }
            return mesh
        case .box: return Mesh(boxAround: points, sheet: sheet)
        case .simple: return Mesh(hullAround: points, sheet: sheet)
        case .exact:
            var mesh = Mesh()
            for layer in shown { mesh.append(layer.mesh) }
            mesh.removeWeights()
            mesh.updateFaces { $1.tints = Face.untinted }
            mesh.weld()
            return mesh.withoutSeams()
        }
    }
}

nonisolated extension SceneObject {
    private struct Look: Hashable {
        var sheet: UUID
        var low: SIMD2<Float>
        var high: SIMD2<Float>
    }

    /// Everything but decoration: grass, leaves and smoke consist of tiles that are mostly see-through, and nobody bumps into them. When there is
    /// not much else, they count.
    static func solidTiles(of meshes: [Mesh], sheets: [Sheet]) -> [ConvexParts.Tile] {
        let images = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, $0.composite) })
        var seen: [Look: Bool] = [:]
        func isClear(_ face: Face) -> Bool {
            let area = face.uvBounds, look = Look(sheet: face.sheet, low: area.min, high: area.max)
            if let known = seen[look] { return known }
            let result = images[face.sheet].map { $0.isMostlyClear(at: area) } ?? false
            seen[look] = result
            return result
        }
        var solid: [ConvexParts.Tile] = [], others: [ConvexParts.Tile] = []
        for mesh in meshes {
            for piece in mesh.pieces {
                let tiles = piece.map { ConvexParts.Tile(points: mesh.positions(of: $0), normal: mesh.normal(of: $0)) }
                if piece.count(where: { isClear(mesh.faces[$0]) }) * 2 > piece.count { others += tiles } else { solid += tiles }
            }
        }
        func reach(_ tiles: [ConvexParts.Tile]) -> Float {
            let points = tiles.lazy.flatMap(\.points)
            guard let first = tiles.first?.points.first else { return 0 }
            return simd_length(points.reduce(first, simd_max) - points.reduce(first, simd_min))
        }
        return reach(solid) > reach(solid + others) * 0.6 ? solid : solid + others
    }
}

nonisolated private extension PixelImage {
    /// Whether a fifth of an area lets something else shine through.
    func isMostlyClear(at area: (min: SIMD2<Float>, max: SIMD2<Float>)) -> Bool {
        let low = SIMD2<Int>(simd_clamp(area.min.rounded(.down), .zero, SIMD2(Float(width - 1), Float(height - 1))))
        let high = SIMD2<Int>(simd_clamp(area.max.rounded(.up) - 1, SIMD2<Float>(low), SIMD2(Float(width - 1), Float(height - 1))))
        let step = SIMD2(max((high.x - low.x) / 16, 1), max((high.y - low.y) / 16, 1))
        var clear = 0, all = 0
        for y in stride(from: low.y, through: high.y, by: step.y) {
            for x in stride(from: low.x, through: high.x, by: step.x) {
                all += 1
                if self[x, y].a < 230 { clear += 1 }
            }
        }
        return clear * 5 > all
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

    /// A convex shape with few faces around some points.
    init(hullAround points: [SIMD3<Float>], sheet: UUID) {
        self.init(boxAround: points, sheet: sheet)
        // Something flat stays a box, because it has nothing to cut off.
        guard let first = points.first, let exact = ConvexShape(around: points) else { return }
        let size = points.reduce(first, simd_max) - points.reduce(first, simd_min), length = simd_length(size)
        guard size.min() > length * 0.02 else { return }
        // Small corners are not worth a face, unless the whole shape is a simple one.
        let simple = ConvexShape(box: faces.indices.map { positions(of: $0) }, cutLike: exact, slack: length * 0.035, limit: 20)
        let isBetter = exact.sides.count <= simple.sides.count || exact.sides.count <= 12 && exact.volume < simple.volume * 0.97
        self = Mesh()
        addCollision(polygons: (isBetter ? exact : simple).sides, sheet: sheet)
    }

    /// Adds the sides of a closed shape: flat, convex polygons that go around counterclockwise. Corners that nearly meet become one.
    private mutating func addCollision(polygons: [[SIMD3<Float>]], sheet: UUID) {
        guard let first = polygons.first?.first else { return }
        let points = polygons.joined(), slack = simd_length(points.reduce(first, simd_max) - points.reduce(first, simd_min)) * 1e-3
        var corners: [SIMD3<Float>] = [], faces: [Face] = []
        for polygon in polygons {
            var ring: [Int] = []
            for point in polygon {
                let known = corners.firstIndex { simd_distance($0, point) < slack }
                if known == nil { corners.append(point) }
                let corner = known ?? corners.count - 1
                if !ring.contains(corner) { ring.append(corner) }
            }
            var next = 1
            while next + 1 < ring.count {
                let face = next + 2 < ring.count ? [ring[0], ring[next], ring[next + 1], ring[next + 2]] : [ring[0], ring[next], ring[next + 1]]
                faces.append(Face(face.map { FaceCorner(vertex: $0, uv: .zero, tint: .white) }, sheet: sheet))
                next += face.count - 2
            }
        }
        append(Mesh(vertices: corners.map { Vertex(position: $0) }, faces: faces))
    }
}

nonisolated extension Project {
    /// Whether anything in the scene is a collision.
    var hasCollisions: Bool { objects.contains { $0.layers.contains(where: \.isCollision) } }

    /// Adds a collision to an object, below all of its other layers. Without a shape it is empty. Returns its id.
    mutating func addCollision(_ shape: CollisionShape?, to id: UUID) -> UUID? {
        guard let index = objectIndex(id) else { return nil }
        // Another color for every one of them, as long as there are enough.
        let used = objects[index].layers.compactMap { $0.collision?.hue }, hue = Collision.Hue.allCases.first { !used.contains($0) } ?? .green
        var layer = ModelLayer(name: focusing(on: id).freeLayerName(like: String(localized: "Collision")), mesh: shape.map { objects[index].collisionMesh($0, sheets: sheets) } ?? Mesh())
        (layer.collision, layer.ignoresBones) = (Collision(hue: hue), true)
        objects[index].layers.insert(layer, at: 0)
        return layer.id
    }

    /// The layer that work goes on with when nothing else says so.
    var topLayer: ModelLayer? { layers.last { !$0.isCollision && !$0.isFolder } ?? layers.last { !$0.isFolder } ?? layers.last }
}
