import Foundation
import simd

/// The surface of a model as evenly spread points, turned so that it faces positive z and stands on y = 0 with its
/// middle at x = 0. Skeletons are fitted to this.
nonisolated struct ModelShape: Sendable {
    struct Point: Sendable {
        var place: SIMD3<Float>
        var normal: SIMD3<Float>
        /// The area that this point stands for.
        var area: Float

        /// Whether the surface closes off its part along an axis, like the lid of a box.
        func isLid(_ axis: Int) -> Bool { abs(normal[axis]) > 0.9 }
    }

    struct Box: Sendable, Equatable {
        var min: SIMD3<Float>
        var max: SIMD3<Float>

        var size: SIMD3<Float> { max - min }
        var center: SIMD3<Float> { (min + max) / 2 }

        init?(_ points: some Sequence<SIMD3<Float>>) {
            var low = SIMD3<Float>(repeating: .infinity), high = -low
            for point in points { (low, high) = (simd_min(low, point), simd_max(high, point)) }
            guard low.x <= high.x else { return nil }
            (min, max) = (low, high)
        }
    }

    let points: [Point]
    let box: Box
    /// The distance between points next to each other.
    let spacing: Float
    /// How much of the surface has a counterpart on the other side, from 0 to 1.
    let symmetry: Float
    let facing: Facing
    /// The corners of all tiles. Joints work best where tiles end.
    private let corners: [SIMD3<Float>]
    /// The places of all corners along each axis, in ascending order.
    private let edges: [[Float]]
    /// From bottom to top.
    private let byHeight: [SIMD3<Float>]
    /// The place in the model that is the origin here.
    private let origin: SIMD3<Float>

    var height: Float { box.size.y }

    /// Returns nil when there is nothing to look at.
    init?(_ meshes: [Mesh], facing: Facing) {
        self.facing = facing
        let back = facing.turn.inverse
        let places = meshes.map { mesh in mesh.vertices.map { back.act($0.position) } }
        guard let whole = Box(places.joined()), whole.size.max() > 1e-3 else { return nil }
        let spacing = whole.size.max() / 44
        self.spacing = spacing

        var points: [Point] = []
        for (mesh, places) in zip(meshes, places) {
            for face in mesh.faces { Self.spread(face.indices.map { places[$0] }, spacing, into: &points) }
        }
        guard !points.isEmpty else { return nil }
        points = Self.thinned(points, cell: spacing * 0.6)

        let middle = Self.middle(of: points, whole)
        symmetry = middle.symmetry
        let origin = SIMD3(middle.x, whole.min.y, whole.center.z)
        self.origin = facing.turn.act(origin)
        self.points = points.map { Point(place: $0.place - origin, normal: $0.normal, area: $0.area) }
        box = Box([whole.min - origin, whole.max - origin])!
        // Many tiles share their corners.
        var seen: Set<SIMD3<Int32>> = []
        let corners = places.joined().map { $0 - origin }.filter { seen.insert(SIMD3<Int32>(($0 * 1000).rounded(.toNearestOrAwayFromZero))).inserted }
        self.corners = corners
        edges = (0..<3).map { axis in Self.distinct(corners.map { $0[axis] }, spacing) }
        byHeight = self.points.map(\.place).sorted { $0.y < $1.y }
    }

    /// Leaves out values that are too close to the one before to make a difference.
    private static func distinct(_ values: [Float], _ spacing: Float) -> [Float] {
        let gap = max(2e-3, spacing * 0.15)
        return values.sorted().reduce(into: []) { result, value in if result.last.map({ value - $0 > gap }) ?? true { result.append(value) } }
    }

    private static func spread(_ corners: [SIMD3<Float>], _ spacing: Float, into points: inout [Point]) {
        let a = corners[0], b = corners[1], c = corners[2], d = corners.count > 3 ? corners[3] : corners[2]
        let across = corners.count > 3 ? cross(c - a, d - b) : cross(b - a, c - a)
        let area = length(across) / 2
        guard area > 1e-9 else { return }
        let columns = max(1, Int((max(distance(a, b), distance(d, c)) / spacing).rounded(.up)))
        let rows = max(1, Int((max(distance(a, d), distance(b, c)) / spacing).rounded(.up)))
        let normal = normalize(across), share = area / Float(columns * rows)
        for row in 0..<rows {
            let t = (Float(row) + 0.5) / Float(rows), left = a + (d - a) * t, right = b + (c - b) * t
            for column in 0..<columns {
                points.append(Point(place: left + (right - left) * ((Float(column) + 0.5) / Float(columns)), normal: normal, area: share))
            }
        }
    }

    /// Lets one point stand for all others close to it that look the same way, so that tiny tiles do not slow anything down.
    private static func thinned(_ points: [Point], cell: Float) -> [Point] {
        guard points.count > 4000 else { return points }
        struct Key: Hashable { let place: SIMD3<Int32>, side: SIMD3<Int8> }
        var known: [Key: Int] = [:], result: [Point] = []
        for point in points {
            let key = Key(
                place: SIMD3<Int32>((point.place / cell).rounded(.down)), side: SIMD3<Int8>(point.normal.rounded(.toNearestOrAwayFromZero)))
            if let index = known[key] {
                result[index].area += point.area
            } else {
                known[key] = result.count
                result.append(point)
            }
        }
        return result
    }

    /// Finds the plane between left and right. Things that are only on one side, such as a sword, do not move it.
    private static func middle(of points: [Point], _ box: Box) -> (x: Float, symmetry: Float) {
        let cell = max(box.size.max() / 24, 1e-3)
        func key(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>(((place - box.min) / cell).rounded(.down)) }
        let filled = Set(points.map { key($0.place) })
        func symmetry(_ x: Float) -> Float {
            var all: Float = 0, same: Float = 0
            for point in points {
                all += point.area
                let other = SIMD3(2 * x - point.place.x, point.place.y, point.place.z)
                if [0, 0.3, -0.3].contains(where: { filled.contains(key(other + SIMD3($0 * cell, 0, 0))) }) { same += point.area }
            }
            return same / all
        }
        func center(_ isInside: (Float) -> Bool) -> Float? {
            Box(points.map(\.place).filter { isInside(($0.y - box.min.y) / max(box.size.y, 1e-4)) }).map(\.center.x)
        }
        var best = (x: box.center.x, symmetry: symmetry(box.center.x))
        for x in [0, center { $0 < 0.12 }, center { $0 < 0.3 }, center { $0 > 0.8 }].compactMap({ $0 }) where x > box.min.x && x < box.max.x {
            let value = symmetry(x)
            if value > best.symmetry + 0.02 { best = (x, value) }
        }
        return best
    }

    // MARK: Reading

    /// Where the plane between left and right is, the way a skeleton keeps it.
    var center: Float { dot(origin, facing.side) }

    /// Takes a place found here back to the model.
    func place(_ point: SIMD3<Float>) -> SIMD3<Float> { facing.turn.act(point) + origin }

    /// The space around some of the points. They lie inside of their tiles, so the sides move out to where the tiles end.
    func box(where isInside: (SIMD3<Float>) -> Bool) -> Box? {
        guard var box = Box(points.map(\.place).filter(isInside)) else { return nil }
        for axis in 0..<3 {
            if let low = edges[axis].last(where: { $0 <= box.min[axis] + 1e-3 }), box.min[axis] - low < spacing * 0.6 { box.min[axis] = low }
            if let high = edges[axis].first(where: { $0 >= box.max[axis] - 1e-3 }), high - box.max[axis] < spacing * 0.6 { box.max[axis] = high }
        }
        return box
    }

    /// Where tiles end along an axis, in ascending order.
    func seams(_ axis: Int, where isInside: ((SIMD3<Float>) -> Bool)? = nil) -> [Float] {
        guard let isInside else { return edges[axis] }
        return Self.distinct(corners.filter(isInside).map { $0[axis] }, spacing)
    }

    /// The space around all points between two heights.
    func band(from low: Float, to high: Float) -> Box? {
        func first(above y: Float) -> Int {
            var range = byHeight.startIndex..<byHeight.endIndex
            while !range.isEmpty {
                let middle = (range.lowerBound + range.upperBound) / 2
                range = byHeight[middle].y > y ? range.lowerBound..<middle : middle + 1..<range.upperBound
            }
            return range.lowerBound
        }
        let start = first(above: low), end = first(above: high)
        return start < end ? Box(byHeight[start..<end]) : nil
    }

    /// The closest seam, if one is within reach.
    func seam(_ axis: Int, near value: Float, within reach: Float, where isInside: ((SIMD3<Float>) -> Bool)? = nil) -> Float? {
        seams(axis, where: isInside).filter { abs($0 - value) <= reach }.min { abs($0 - value) < abs($1 - value) }
    }

    /// The seam around a part that comes closest to where a joint should be. Nil when nothing can bend there.
    func joint(_ axis: Int, from start: Float, to end: Float, at share: Float = 0.5, in area: Box) -> Float? {
        let low = min(start, end), high = max(start, end), room = (high - low) * 0.2, slack = spacing * 0.6
        let wanted = start + (end - start) * share, others = (0..<3).filter { $0 != axis }
        let inside = corners.filter { place in (0..<3).allSatisfy { place[$0] > area.min[$0] - slack && place[$0] < area.max[$0] + slack } }
        let rings = Dictionary(grouping: inside) { Int32(($0[axis] * 500).rounded(.toNearestOrAwayFromZero)) }
        return Self.distinct(inside.map { $0[axis] }, spacing).filter { value in
            guard value > low + room, value < high - room else { return false }
            let key = Int32((value * 500).rounded(.toNearestOrAwayFromZero))
            guard let ring = Box((key - 1...key + 1).flatMap { rings[$0] ?? [] }) else { return false }
            // Something that only touches the part on one side does not divide it.
            return others.allSatisfy { ring.size[$0] >= area.size[$0] * 0.8 - 1e-3 }
        }.min { abs($0 - wanted) < abs($1 - wanted) - 1e-4 }
    }

    /// A stretch along one axis with what the surface covers there, not counting lids.
    struct Slice: Sendable {
        var start: Float
        var end: Float
        var places: [SIMD3<Float>] = []

        var box: Box? { Box(places) }
    }

    /// Cuts a stretch into slices, at most `count` and never so many that some fall between the points.
    func slices(_ axis: Int, count: Int, from low: Float, to high: Float, where isInside: (SIMD3<Float>) -> Bool = { _ in true }) -> [Slice] {
        let count = max(1, min(count, Int((high - low) / (spacing * 1.2)))), step = max((high - low) / Float(count), 1e-6)
        var result = (0..<count).map { Slice(start: low + Float($0) * step, end: low + Float($0 + 1) * step) }
        for point in points where !point.isLid(axis) && point.place[axis] >= low && point.place[axis] <= high && isInside(point.place) {
            result[min(Int((point.place[axis] - low) / step), count - 1)].places.append(point.place)
        }
        return result
    }
}

nonisolated extension Facing {
    /// The upright direction that the walls of a model look in, at most an eighth of a turn away from the front.
    /// Models are built from blocks, so this tells how far one was turned after it was built.
    static func along(_ meshes: [Mesh]) -> Facing {
        var sum = SIMD2<Float>.zero, total: Float = 0
        for mesh in meshes {
            for face in mesh.faces {
                let points = face.indices.map(mesh.position), across = cross(points[2] - points[0], points[points.count - 1] - points[1])
                let size = simd_length(SIMD2(across.x, across.z))
                guard size > 1e-9 else { continue }
                // Four times the angle is the same for all four walls of a block.
                let angle = atan2(across.x, across.z) * 4
                sum += SIMD2(cos(angle), sin(angle)) * size
                total += size
            }
        }
        // Something round looks everywhere.
        guard simd_length(sum) > total * 0.4 else { return .front }
        let yaw = atan2(sum.y, sum.x) / 4
        return abs(yaw) < 0.01 ? .front : Facing(forward: SIMD3(sin(yaw), 0, cos(yaw)))
    }
}
