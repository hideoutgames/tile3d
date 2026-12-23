import simd

/// A closed shape without any dent. Its sides are flat and go around counterclockwise, seen from the outside.
nonisolated struct ConvexShape: Sendable {
    var sides: [[SIMD3<Float>]]

    /// The smallest one around some points. Nil when all of them lie in one plane, or so close to it that nothing is left between the sides.
    init?(around points: [SIMD3<Float>]) {
        guard let first = points.first, let hull = Hull(Array(Set(points)).map(SIMD3<Double>.init)) else { return nil }
        sides = hull.polygons.map { $0.map(SIMD3<Float>.init) }
        let size = (points.reduce(first, simd_max) - points.reduce(first, simd_min)).max()
        guard sides.count > 3, volume > size * size * size * 1e-6 else { return nil }
    }

    /// A box, with the sides of another shape cut off it until there is no big difference any more. Nothing of that shape sticks out.
    init(box: [[SIMD3<Float>]], cutLike shape: ConvexShape, slack: Float, limit: Int) {
        sides = box
        var planes = shape.sides.map { side -> (normal: SIMD3<Float>, reach: Float) in
            let normal = Self.normal(of: side)
            return (normal, side.map { dot($0, normal) }.max()!)
        }
        while sides.count < limit {
            // What sticks out farthest goes first.
            let excess = planes.map { plane in sides.joined().map { dot($0, plane.normal) }.max()! - plane.reach }
            guard let worst = excess.indices.max(by: { excess[$0] < excess[$1] }), excess[worst] > slack else { return }
            let plane = planes.remove(at: worst)
            cut(along: plane.normal, at: plane.reach)
        }
    }

    static func normal(of side: [SIMD3<Float>]) -> SIMD3<Float> {
        side.indices.reduce(SIMD3<Float>.zero) { $0 + cross(side[$1] - side[0], side[($1 + 1) % side.count] - side[0]) }.normalizedOrZero
    }

    var volume: Float {
        sides.reduce(0) { sum, side in sum + (1..<side.count - 1).reduce(0) { $0 + dot(side[0], cross(side[$1], side[$1 + 1])) } } / 6
    }

    /// Takes away the part beyond a plane, and closes the shape again.
    private mutating func cut(along normal: SIMD3<Float>, at reach: Float) {
        var rim: [SIMD3<Float>] = []
        sides = sides.compactMap { side in
            var kept: [SIMD3<Float>] = []
            for index in side.indices {
                let a = side[index], b = side[(index + 1) % side.count], from = dot(a, normal) - reach, to = dot(b, normal) - reach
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
        guard !rim.isEmpty else { return }
        let center = rim.reduce(.zero, +) / Float(rim.count), axis = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3(1, 0, 0)
        let right = simd_normalize(cross(axis, normal)), up = cross(normal, right)
        func angle(_ point: SIMD3<Float>) -> Float { atan2(dot(point - center, up), dot(point - center, right)) }
        var lid: [SIMD3<Float>] = []
        for point in rim.sorted(by: { angle($0) < angle($1) }) where !lid.contains(where: { simd_distance($0, point) < 1e-4 }) { lid.append(point) }
        if lid.count > 2 { sides.append(lid) }
    }
}

/// Finds the smallest convex shape around points: starts with four of them, and pulls the shape out to the farthest one that is left outside.
///
/// It counts in small steps, so all numbers are whole and nothing is ever rounded. Otherwise a point that lies in the plane of a side would be in
/// front of it one time and behind it the next.
nonisolated struct Hull {
    struct Side {
        var a: Int, b: Int, c: Int
        /// Points outward. Its length is twice the size of the side.
        var normal: SIMD3<Double>
        var reach: Double
        /// Points in front of this side.
        fileprivate var outside: [Int] = []
    }

    /// Where everything is, in steps.
    private var steps: [SIMD3<Double>] = []
    private let points: [SIMD3<Double>]
    /// How long a step is, and where counting begins.
    private let step: Double
    private let start: SIMD3<Double>
    private(set) var sides: [Side] = []

    /// As far as points in one plane can be away from it, because planes that are not straight are never exactly where the steps are.
    private static let slack = 3.0

    /// Nil when all points lie in one plane.
    init?(_ all: [SIMD3<Double>]) {
        guard let first = all.first else { return nil }
        let low = all.reduce(first, simd_min), size = (all.reduce(first, simd_max) - low).max()
        guard size > 0 else { return nil }
        // Models on the grid lose nothing this way, because their points are at halves of halves.
        (step, start) = (exp2(log2(size / 8192).rounded(.up)), low)
        var seen: Set<SIMD3<Double>> = [], kept: [SIMD3<Double>] = []
        for point in all {
            let place = ((point - low) / step).rounded(.toNearestOrAwayFromZero)
            guard seen.insert(place).inserted else { continue }
            steps.append(place)
            kept.append(point)
        }
        points = kept
        guard steps.count > 3, let corners = firstCorners() else { return nil }
        let middle = corners.reduce(SIMD3<Double>.zero) { $0 + steps[$1] } / 4
        for (a, b, c) in [(0, 1, 2), (0, 1, 3), (0, 2, 3), (1, 2, 3)] {
            let side = side(corners[a], corners[b], corners[c])
            sides.append(dot(middle, side.normal) > side.reach ? self.side(corners[a], corners[c], corners[b]) : side)
        }
        share(steps.indices, among: 0)
        while let next = sides.firstIndex(where: { !$0.outside.isEmpty }) { grow(sides[next]) }
    }

    private func side(_ a: Int, _ b: Int, _ c: Int) -> Side {
        let normal = cross(steps[b] - steps[a], steps[c] - steps[a])
        return Side(a: a, b: b, c: c, normal: normal, reach: dot(steps[a], normal))
    }

    /// The plane of a side in the space of the points: which way it looks, and how far it is from the middle of the scene.
    func plane(of side: Side) -> (normal: SIMD3<Double>, reach: Double) {
        let normal = simd_normalize(side.normal)
        return (normal, dot(steps[side.a] * step + start, normal))
    }

    /// Four corners that are as far apart as possible.
    private func firstCorners() -> [Int]? {
        func farthest(_ distance: (SIMD3<Double>) -> Double) -> Int? {
            let index = steps.indices.max { distance(steps[$0]) < distance(steps[$1]) }!
            return distance(steps[index]) > 0 ? index : nil
        }
        let a = steps.indices.min { (steps[$0].x, steps[$0].y, steps[$0].z) < (steps[$1].x, steps[$1].y, steps[$1].z) }!, first = steps[a]
        guard let b = farthest({ simd_length_squared($0 - first) }), let c = farthest({ simd_length_squared(cross($0 - first, steps[b] - first)) }) else { return nil }
        let normal = cross(steps[b] - first, steps[c] - first)
        guard let d = farthest({ abs(dot($0 - first, normal)) }), abs(dot(steps[d] - first, normal)) > Self.slack * simd_length(normal) else { return nil }
        return [a, b, c, d]
    }

    /// Hands points to one of the sides that they lie in front of. Those that are inside of all are done.
    private mutating func share(_ indices: some Sequence<Int>, among first: Int) {
        for index in indices {
            if let side = sides.indices[first...].first(where: { dot(steps[index], sides[$0].normal) > sides[$0].reach }) { sides[side].outside.append(index) }
        }
    }

    private mutating func grow(_ side: Side) {
        let corner = side.outside.max { dot(steps[$0], side.normal) < dot(steps[$1], side.normal) }!, place = steps[corner]
        var open: Set<SIMD2<Int>> = [], left: [Int] = [], kept: [Side] = []
        for side in sides {
            if dot(place, side.normal) > side.reach {
                open.formUnion(edges(of: side))
                left += side.outside
            } else {
                kept.append(side)
            }
        }
        sides = kept
        for edge in open where !open.contains(SIMD2(edge.y, edge.x)) { sides.append(self.side(edge.x, edge.y, corner)) }
        share(left.filter { $0 != corner }, among: kept.count)
    }

    /// The sides, with triangles in the same plane put together.
    var polygons: [[SIMD3<Double>]] {
        let sizes = sides.map { simd_length($0.normal) }
        // Nobody can say which way a sliver looks, so it goes with any side that it lies in.
        let isSliver = sides.indices.map { index in
            let corners = [sides[index].a, sides[index].b, sides[index].c].map { steps[$0] }
            return sizes[index] < Self.slack * max(simd_distance(corners[0], corners[1]), simd_distance(corners[1], corners[2]), simd_distance(corners[2], corners[0]))
        }
        var owner: [SIMD2<Int>: Int] = [:]
        for (index, side) in sides.enumerated() { for edge in edges(of: side) { owner[edge] = index } }
        var group = [Int](repeating: -1, count: sides.count), groups: [[Int]] = []
        // Large sides know best where their plane is.
        for first in sides.indices.sorted(by: { (sizes[$0], $0) > (sizes[$1], $1) }) where group[first] < 0 {
            let normal = sides[first].normal / sizes[first], reach = sides[first].reach / sizes[first]
            var members = [first], next = 0
            group[first] = groups.count
            while next < members.count {
                for edge in edges(of: sides[members[next]]) {
                    guard let other = owner[SIMD2(edge.y, edge.x)], group[other] < 0, dot(sides[other].normal, normal) > (isSliver[other] ? 0 : sizes[other] * 0.9) else { continue }
                    guard [sides[other].a, sides[other].b, sides[other].c].allSatisfy({ abs(dot(steps[$0], normal) - reach) <= Self.slack }) else { continue }
                    group[other] = groups.count
                    members.append(other)
                }
                next += 1
            }
            groups.append(members)
        }
        // Real corners are where three sides meet. All others lie on an edge.
        var meeting: [Int: Set<Int>] = [:]
        for (index, side) in sides.enumerated() { for corner in [side.a, side.b, side.c] { meeting[corner, default: []].insert(group[index]) } }
        return groups.indices.compactMap { index in
            var next: [Int: Int] = [:]
            for member in groups[index] {
                for edge in edges(of: sides[member]) where owner[SIMD2(edge.y, edge.x)].map({ group[$0] }) != index { next[edge.x] = edge.y }
            }
            guard let start = next.keys.min() else { return nil }
            var ring = [start]
            while let step = next[ring.last!], step != start, ring.count <= next.count { ring.append(step) }
            let corners = ring.filter { meeting[$0]!.count > 2 }
            return corners.count > 2 ? corners.map { points[$0] } : nil
        }
    }

    private func edges(of side: Side) -> [SIMD2<Int>] { [SIMD2(side.a, side.b), SIMD2(side.b, side.c), SIMD2(side.c, side.a)] }
}
