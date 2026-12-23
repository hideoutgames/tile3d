import simd
@testable import Tile3D

/// Flat pieces of any shape and direction. Their pixels are always squares of the same size.
extension Sculptor {
    // MARK: One piece

    /// Corners go counterclockwise as seen from outside.
    ///
    /// The picture stands upright on walls, runs along the slope on slopes, and lies the same way everywhere on level ground. A tile starts
    /// at `grid`, so pieces with the same grid continue each other. Without a grid, the piece shows the part of the tile that the skin names.
    mutating func face(_ corners: [Point], _ skin: Skin, grid: Point? = nil, along: Point? = nil) {
        face(corners, grid: grid, along: along) { _, _ in skin }
    }

    /// The same with another tile for every column and row, counted from the start of the grid.
    mutating func face(_ corners: [Point], grid: Point? = nil, along: Point? = nil, skin: (_ column: Int, _ row: Int) -> Skin) {
        if corners.count == 4, Self.isBent(corners) {
            face([corners[0], corners[1], corners[2]], grid: grid, along: along, skin: skin)
            face([corners[0], corners[2], corners[3]], grid: grid, along: along, skin: skin)
            return
        }
        let normal = Self.normal(corners)
        guard normal != .zero else { return }
        let axes = Self.axes(of: normal, along: along)
        let flat = corners.map { SIMD2(dot($0, axes.right), -dot($0, axes.up)) }
        let low = flat.reduce(flat[0], simd_min), size = flat.reduce(flat[0], simd_max) - low
        let first = skin(0, 0), inset = SIMD2(Float(first.dx), Float(first.dy))
        let start: SIMD2<Float> = if let grid {
            SIMD2(dot(grid, axes.right), -dot(grid, axes.up)) - inset
        } else {
            // Whatever fits into one tile stays in one tile.
            low - simd_min(inset, simd_max(16 - size, .zero).rounded(.down))
        }
        let spots = zip(corners, flat).map { Spot(point: $0, place: ($1 - start).onBorders) }, surface = Surface(spots)
        let from = spots.map(\.place).reduce(spots[0].place, simd_min) / 16, to = spots.map(\.place).reduce(spots[0].place, simd_max) / 16
        for row in Int(from.y.rounded(.down))..<max(Int(to.y.rounded(.up)), Int(from.y.rounded(.down)) + 1) {
            for column in Int(from.x.rounded(.down))..<max(Int(to.x.rounded(.up)), Int(from.x.rounded(.down)) + 1) {
                let base = SIMD2(Float(column), Float(row)) * 16
                var part = spots
                for (axis, limit, above) in [(0, base.x, true), (0, base.x + 16, false), (1, base.y, true), (1, base.y + 16, false)] {
                    part = Spot.cut(part, axis: axis, at: limit, keepsAbove: above)
                }
                // Neighbors reach their common corners along different edges, but have to meet in the same point.
                for index in part.indices { part[index].point = surface.point(at: part[index].place) }
                add(part, skin(column, row), base: base)
            }
        }
    }

    /// A piece that shows any part of a tile, for things that have grown. Its place decides which part. When it only fits into one tile
    /// along one of its edges, the picture lies along that edge.
    mutating func facet(_ corners: [Point], _ tile: Skin) {
        let normal = Self.normal(corners)
        guard normal != .zero else { return }
        func size(_ along: Point?) -> SIMD2<Float> {
            let axes = Self.axes(of: normal, along: along), flat = corners.map { SIMD2(dot($0, axes.right), dot($0, axes.up)) }
            return flat.reduce(flat[0], simd_max) - flat.reduce(flat[0], simd_min)
        }
        let edges = corners.indices.map { corners[($0 + 1) % corners.count] - corners[$0] }.filter { simd_length($0) > 1 }
        let along = ([nil] + edges).first { size($0).max() <= 16 } ?? edges.min { size($0).x * size($0).y < size($1).x * size($1).y }
        let room = simd_max(16 - size(along ?? nil), .zero), middle = (corners.reduce(.zero, +) / Float(corners.count)).rounded(.toNearestOrAwayFromZero)
        face(corners, tile.at(Int(Dice.at(middle, 0...Int(room.x), salt: 5)), Int(Dice.at(middle, 0...Int(room.y), salt: 6))), along: along ?? nil)
    }

    /// Level ground of any outline, seen from above. Every tile belongs to one grid.
    mutating func ground(_ outline: [SIMD2<Float>], y: Float, skin: (_ column: Int, _ row: Int) -> Skin?) {
        let low = outline.reduce(outline[0], simd_min) / 16, high = outline.reduce(outline[0], simd_max) / 16
        var spots = outline.map { Spot(point: Point($0.x, y, $0.y), place: $0.onBorders) }
        // Whatever the order of the corners is, the picture faces up.
        if Spot.area(spots) > 0 { spots.reverse() }
        for row in Int(low.y.rounded(.down))..<Int(high.y.rounded(.up)) {
            for column in Int(low.x.rounded(.down))..<Int(high.x.rounded(.up)) {
                guard let skin = skin(column, row) else { continue }
                let base = SIMD2(Float(column), Float(row)) * 16
                var part = spots
                for (axis, limit, above) in [(0, base.x, true), (0, base.x + 16, false), (1, base.y, true), (1, base.y + 16, false)] {
                    part = Spot.cut(part, axis: axis, at: limit, keepsAbove: above)
                }
                for convex in Spot.convexParts(of: part) { add(convex, skin, base: base) }
            }
        }
    }

    /// Whether four corners are so far from one plane that the picture would be stretched. Such a piece becomes two flat ones.
    private static func isBent(_ corners: [Point]) -> Bool {
        let across = corners[2] - corners[0], side = corners[3] - corners[0], length = simd_length(across)
        guard length > 0 else { return false }
        return abs(dot(side, normal(Array(corners.prefix(3))))) > 0.23 * simd_length(cross(across, side)) / length
    }

    // MARK: Round things

    /// Corners around a middle, counterclockwise as seen from above.
    static func ring(_ sides: Int, _ radius: SIMD2<Float>, y: Float, at middle: Point = .zero, turn: Float = 0) -> [Point] {
        (0..<sides).map { side in
            let angle = (Float(side) + turn) / Float(sides) * 2 * .pi
            return middle + Point(cos(angle) * radius.x, y, -sin(angle) * radius.y)
        }
    }

    static func ring(_ sides: Int, _ radius: Float, y: Float, at middle: Point = .zero, turn: Float = 0) -> [Point] {
        ring(sides, SIMD2(radius, radius), y: y, at: middle, turn: turn)
    }

    /// Corners around a middle in an upright plane, counterclockwise as seen from the front.
    static func upright(_ sides: Int, _ radius: Float, at middle: Point) -> [Point] {
        (0..<sides).map { side in
            let angle = (Float(side) + 0.5) / Float(sides) * 2 * .pi
            return middle + Point(cos(angle), sin(angle), 0) * radius
        }
    }

    /// The outside between two rings, the lower one first.
    mutating func band(_ low: [Point], _ high: [Point], skin: (_ side: Int) -> Skin) {
        for side in low.indices {
            let next = (side + 1) % low.count
            face([low[side], low[next], high[next], high[side]], skin(side))
        }
    }

    /// The same for things that have grown.
    mutating func grownBand(_ low: [Point], _ high: [Point], _ tile: Skin) {
        for side in low.indices {
            let next = (side + 1) % low.count
            facet([low[side], low[next], high[next], high[side]], tile)
        }
    }

    /// The outside between two rings with different numbers of corners, for shapes that get narrower toward the lower one.
    mutating func narrowing(_ low: [Point], _ high: [Point], _ tile: (_ side: Int) -> Skin) {
        for side in high.indices {
            let from = (side * low.count + high.count / 2) / high.count, to = ((side + 1) * low.count + high.count / 2) / high.count
            let a = low[from % low.count], b = low[to % low.count], c = high[(side + 1) % high.count], d = high[side]
            facet(from == to ? [a, c, d] : [a, b, c, d], tile(side))
        }
    }

    /// Closes a ring with a point above or below it.
    mutating func tip(_ ring: [Point], _ point: Point, _ tile: Skin) {
        let isAbove = point.y > ring.map(\.y).reduce(0, +) / Float(ring.count)
        for side in ring.indices {
            let next = (side + 1) % ring.count
            facet(isAbove ? [ring[side], ring[next], point] : [ring[next], ring[side], point], tile)
        }
    }

    // MARK: Parts

    /// A level piece around a middle.
    static func flat(_ middle: Point, _ size: SIMD2<Float>) -> [Point] {
        let x = size.x / 2, z = size.y / 2
        return [middle + Point(-x, 0, z), middle + Point(x, 0, z), middle + Point(x, 0, -z), middle + Point(-x, 0, -z)]
    }

    /// A straight piece of wood from the middle of one end to the middle of the other. Its grain runs along the way.
    mutating func timber(from a: Point, to b: Point, wide: Float, thick: Float, up: Point = Point(0, 1, 0), _ grain: Skin = Tile.board, end: Skin = Tile.logEnd.at(6, 6), without open: Set<BlockSide> = []) {
        let along = simd_normalize(b - a), side = simd_normalize(cross(along, up)) * wide / 2, high = simd_normalize(cross(side, along)) * thick / 2
        for place in BlockSide.allCases where !open.contains(place) {
            switch place {
            case .front: face([a + side - high, b + side - high, b + side + high, a + side + high], grain, along: along)
            case .back: face([b - side - high, a - side - high, a - side + high, b - side + high], grain, along: -along)
            case .top: face([a + side + high, b + side + high, b - side + high, a - side + high], grain, along: along)
            case .bottom: face([a - side - high, b - side - high, b + side - high, a + side - high], grain, along: along)
            case .right: face([b + side - high, b - side - high, b - side + high, b + side + high], end)
            case .left: face([a - side - high, a + side - high, a + side + high, a - side + high], end)
            }
        }
    }

    /// Two crossed ribbons that look like a rope from every side.
    mutating func rope(_ way: [Point], wide: Float = 2) {
        for (a, b) in zip(way, way.dropFirst()) {
            let along = simd_normalize(b - a), side = simd_normalize(cross(along, Point(0, 1, 0))) * wide / 2
            for wide in [side, cross(side, along)] { face([a - wide, b - wide, b + wide, a + wide], Tile.rope, along: along) }
        }
    }

    /// The part of an outline on one side of a line.
    static func cut(_ outline: [SIMD2<Float>], axis: Int, at limit: Float, keepsAbove: Bool) -> [SIMD2<Float>] {
        Spot.cut(outline.map { Spot(point: .zero, place: $0) }, axis: axis, at: limit, keepsAbove: keepsAbove).map(\.place)
    }

    static func normal(_ corners: [Point]) -> Point {
        var sum = Point.zero
        for index in corners.indices {
            let a = corners[index] - corners[0], b = corners[(index + 1) % corners.count] - corners[0]
            sum += cross(a, b)
        }
        return simd_length(sum) > 1e-4 ? simd_normalize(sum) : .zero
    }

    private static func axes(of normal: Point, along: Point?) -> (right: Point, up: Point) {
        var right = along ?? (abs(normal.y) > 0.995 ? Point(1, 0, 0) : cross(Point(0, 1, 0), normal))
        right = simd_normalize(right - normal * dot(right, normal))
        return (right, cross(normal, right))
    }

    private mutating func add(_ part: [Spot], _ skin: Skin, base: SIMD2<Float>) {
        let part = Spot.tidied(part)
        // Even the smallest sliver would leave a hole that flashes when the view turns.
        guard part.count > 2, abs(Spot.area(part)) > 1e-7 else { return }
        let origin = SIMD2(Float(skin.column), Float(skin.row)) * 16 - base
        var index = 1
        while index < part.count - 1 {
            let picked = index + 2 < part.count ? [part[0], part[index], part[index + 1], part[index + 2]] : [part[0], part[index], part[index + 1]]
            add(picked.map(\.point), picked.map { $0.place + origin })
            index += picked.count - 2
        }
    }
}

/// The surface of a piece before it is cut. Four corners are never exactly in one plane, so it consists of triangles.
private struct Surface {
    private let spots: [Spot]

    init(_ spots: [Spot]) { self.spots = spots }

    func point(at place: SIMD2<Float>) -> SIMD3<Float> {
        var best: (inside: Float, point: SIMD3<Float>)?
        for index in 1..<max(spots.count - 1, 1) {
            let a = spots[0], b = spots[index], c = spots[index + 1], area = Spot.turn(a.place, b.place, c.place)
            guard abs(area) > 1e-6 else { continue }
            let u = Spot.turn(place, b.place, c.place) / area, v = Spot.turn(a.place, place, c.place) / area, w = 1 - u - v
            // On the edge of two triangles, both have the same answer.
            guard min(u, v, w) > best?.inside ?? -.infinity else { continue }
            best = (min(u, v, w), a.point * u + b.point * v + c.point * w)
        }
        return best?.point ?? spots[0].point
    }
}

/// A corner in space and on the sheet, where y points down.
private struct Spot {
    var point: SIMD3<Float>
    var place: SIMD2<Float>

    static func cut(_ spots: [Spot], axis: Int, at limit: Float, keepsAbove: Bool) -> [Spot] {
        spots.indices.flatMap { index -> [Spot] in
            let a = spots[index], b = spots[(index + 1) % spots.count]
            func isInside(_ spot: Spot) -> Bool { keepsAbove ? spot.place[axis] >= limit : spot.place[axis] <= limit }
            var kept = isInside(a) ? [a] : []
            if isInside(a) != isInside(b), a.place[axis] != limit, b.place[axis] != limit {
                let share = (limit - a.place[axis]) / (b.place[axis] - a.place[axis])
                var spot = Spot(point: simd_mix(a.point, b.point, SIMD3(repeating: share)), place: simd_mix(a.place, b.place, SIMD2(repeating: share)))
                spot.place[axis] = limit
                kept.append(spot)
            }
            return kept
        }
    }

    /// Without corners that lie on top of each other or in the middle of an edge.
    static func tidied(_ spots: [Spot]) -> [Spot] {
        var result: [Spot] = []
        for spot in spots where result.last.map({ simd_distance($0.place, spot.place) > 2e-4 }) ?? true { result.append(spot) }
        while result.count > 2, simd_distance(result[0].place, result.last!.place) <= 2e-4 { result.removeLast() }
        return result.indices.filter { index in
            let a = result[(index + result.count - 1) % result.count].place, b = result[index].place, c = result[(index + 1) % result.count].place
            return abs(turn(a, b, c)) > 2e-4 * simd_distance(a, c)
        }.map { result[$0] }
    }

    static func area(_ spots: [Spot]) -> Float {
        spots.indices.reduce(0) { sum, index in
            let a = spots[index].place, b = spots[(index + 1) % spots.count].place
            return sum + (a.x * b.y - a.y * b.x) / 2
        }
    }

    static func turn(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) }

    /// Cuts off one corner after the other until nothing points inward anymore.
    static func convexParts(of spots: [Spot]) -> [[Spot]] {
        var rest = tidied(spots), parts: [[Spot]] = []
        guard rest.count > 2 else { return [] }
        let sign: Float = area(rest) > 0 ? 1 : -1
        while rest.count > 3, rest.indices.contains(where: { turn(rest[($0 + rest.count - 1) % rest.count].place, rest[$0].place, rest[($0 + 1) % rest.count].place) * sign < 0 }) {
            let ear = rest.indices.first { index in
                let a = rest[(index + rest.count - 1) % rest.count], b = rest[index], c = rest[(index + 1) % rest.count]
                guard turn(a.place, b.place, c.place) * sign > 0 else { return false }
                return !rest.indices.contains { other in
                    let p = rest[other].place
                    return p != a.place && p != b.place && p != c.place && turn(a.place, b.place, p) * sign > 0 && turn(b.place, c.place, p) * sign > 0 && turn(c.place, a.place, p) * sign > 0
                }
            }
            guard let ear else { break }
            parts.append([rest[(ear + rest.count - 1) % rest.count], rest[ear], rest[(ear + 1) % rest.count]])
            rest.remove(at: ear)
        }
        return parts + [rest]
    }
}

private extension SIMD2 where Scalar == Float {
    /// Snaps places that are almost on the border of a tile, so that no slivers are cut off.
    var onBorders: SIMD2<Float> {
        let border = (self / 16).rounded(.toNearestOrAwayFromZero) * 16
        return replacing(with: border, where: simd_abs(border - self) .< 0.02)
    }
}

extension [SIMD3<Float>] {
    /// The same piece seen from its other side.
    func turnedOver(_ isTurned: Bool = true) -> [SIMD3<Float>] { isTurned ? reversed() : self }
}
