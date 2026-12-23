import Foundation
import simd

/// Says that a mesh is there for things to bump into. Most files have no word for that, so every engine goes by names.
nonisolated struct ImportCollider: Sendable {
    /// The name without what only an engine understands.
    var name = ""
    /// The engine puts one shape without any dent around the mesh.
    var isConvex = false
    /// Every connected part of the mesh has one of its own.
    var isDivided = false
    /// The mesh is a part of the model at the same time.
    var isShown = false
    /// The name of the mesh that it belongs to, perhaps with a number behind it.
    var owner: String?
    /// Its own name could just as well mean something else when there is no such mesh.
    var needsOwner = false
    var hue: Collision.Hue?

    init(name: String) { self.name = name }

    /// A note of this app. It speaks of the parts of a mesh.
    init(isConvex: Bool) { (self.isConvex, isDivided) = (isConvex, true) }

    /// Nil for the name of anything else.
    init?(named name: String) {
        // Many apps put a number behind the names of copies.
        let tail = name.reversed().prefix { $0.isWhitespace || "0123456789._".contains($0) }.count, stem = name.dropLast(tail), small = stem.lowercased()
        for (ending, isConvex, isShown) in [("convcolonly", true, false), ("colonly", false, false), ("convcol", true, true), ("col", false, true)] {
            guard ["-", "_", "$"].contains(where: { small.hasSuffix($0 + ending) }) else { continue }
            (self.name, self.isConvex, self.isShown) = (String(stem.dropLast(ending.count + 1)), isConvex, isShown)
            return
        }
        let start = name.prefix(4).lowercased()
        guard ["ucx_", "ubx_", "usp_", "ucp_"].contains(start), name.count > 4 else { return nil }
        (isConvex, owner, needsOwner) = (true, String(name.dropFirst(4)), start != "ucx_")
    }

    /// Whether a name ends the way this app and many people call such a mesh in files for all other engines.
    static func isPlainName(_ name: String) -> Bool {
        let small = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789._- "))
        return ["collision", "collider"].contains(where: small.hasSuffix)
    }

    /// The color that a material of this app stands for.
    static func hue(ofMaterial name: String) -> Collision.Hue? {
        let words = name.lowercased().split { !$0.isLetter }
        return words.count == 2 && words[0] == "collision" ? Collision.Hue(rawValue: String(words[1])) : nil
    }
}

// MARK: Shapes

nonisolated extension ImportScene.Part {
    /// Which polygons make up each shape.
    ///
    /// Files repeat points wherever a surface has an edge, so only places can tell what is connected. Two boxes side by side
    /// share places as well, and still they are two. A solid ends where it is closed all around.
    func shapes(sharesPoints: Bool) -> [[Int]] {
        var groups = Groups(polygons.count), outlines: [[Int]] = [], index = PointIndex(capacity: points.count), places = [Int](repeating: -1, count: points.count)
        for polygon in polygons {
            var outline: [Int] = []
            for corner in corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] {
                let point = Int(corner.point)
                if places[point] < 0 {
                    places[point] = sharesPoints ? point : index.find(points[point]) ?? point
                    if !sharesPoints, places[point] == point { index.insert(point, at: points[point]) }
                }
                if outline.last != places[point] { outline.append(places[point]) }
            }
            if outline.count > 1, outline.first == outline.last { outline.removeLast() }
            outlines.append(outline.count > 2 ? outline : [])
        }
        // Without a file that knows better, something that is closed never belongs to what it touches.
        let isClosed = sharesPoints ? [Bool](repeating: false, count: polygons.count) : joinSolids(outlines, &groups)
        var first = [Int](repeating: -1, count: points.count)
        for (polygon, outline) in outlines.enumerated() where !isClosed[polygon] {
            for place in outline { if first[place] < 0 { first[place] = polygon } else { groups.join(first[place], polygon) } }
        }
        var numbers: [Int: Int] = [:], result: [[Int]] = []
        for polygon in outlines.indices where !outlines[polygon].isEmpty {
            let root = groups.root(polygon)
            if let known = numbers[root] {
                result[known].append(polygon)
            } else {
                numbers[root] = result.count
                result.append([polygon])
            }
        }
        return result
    }

    /// One side of a polygon. It runs forward when it goes from the smaller point to the larger one.
    private struct Side {
        var edge: UInt64
        var polygon: Int
        var isForward: Bool
    }

    /// Joins the polygons that surround the same solid. Returns for every polygon whether its solid has no hole.
    private func joinSolids(_ outlines: [[Int]], _ groups: inout Groups) -> [Bool] {
        var sides: [Side] = [], missing = outlines.map(\.count)
        for (polygon, outline) in outlines.enumerated() {
            for (corner, a) in outline.enumerated() {
                let b = outline[(corner + 1) % outline.count]
                sides.append(Side(edge: UInt64(min(a, b)) << 32 | UInt64(max(a, b)), polygon: polygon, isForward: a < b))
            }
        }
        sides.sort { ($0.edge, $0.polygon) < ($1.edge, $1.polygon) }
        func join(_ a: Int, _ b: Int) {
            groups.join(a, b)
            missing[a] -= 1
            missing[b] -= 1
        }
        // Where only two polygons meet, there is no doubt. The others can go by what that has shown.
        var start = 0, doubtful: [Range<Int>] = []
        while start < sides.count {
            var end = start + 1
            while end < sides.count, sides[end].edge == sides[start].edge { end += 1 }
            if end - start == 2 { if sides[start].polygon != sides[start + 1].polygon { join(sides[start].polygon, sides[start + 1].polygon) } } else { doubtful.append(start..<end) }
            start = end
        }
        let known = doubtful.isEmpty ? [] : outlines.indices.map { groups.root($0) }
        for range in doubtful { for (a, b) in partners(sides[range], outlines, known: known) { join(a, b) } }
        let open = Set(missing.indices.filter { missing[$0] > 0 }.map { groups.root($0) })
        return outlines.indices.map { !open.contains(groups.root($0)) }
    }

    /// Which polygons continue each other across an edge where solids touch. Each solid fills the space from one polygon to the
    /// next one around the edge.
    private func partners(_ sides: ArraySlice<Side>, _ outlines: [[Int]], known: [Int]) -> [(Int, Int)] {
        // So many polygons around one edge are no solids.
        guard let first = sides.first, (3...24).contains(sides.count) else { return [] }
        let axis = (points[Int(first.edge & 0xFFFF_FFFF)] - points[Int(first.edge >> 32)]).normalizedOrZero, frame = Mesh.surfaceAxes(normal: axis)
        func angle(_ side: Side) -> Float {
            let outline = outlines[side.polygon].map { points[$0] }
            let normal = outline.indices.reduce(SIMD3<Float>.zero) { $0 + cross(outline[$1] - outline[0], outline[($1 + 1) % outline.count] - outline[0]) }
            let way = side.isForward ? cross(normal, axis) : cross(axis, normal)
            return atan2(dot(way, frame.up), dot(way, frame.right))
        }
        // The inside of a solid begins at a side that runs backward, and ends at one that runs forward.
        var pairs: [(isKnown: Bool, way: Float, begin: Int, end: Int)] = []
        for begin in sides where !begin.isForward {
            for end in sides where end.isForward && end.polygon != begin.polygon {
                let way = (angle(end) - angle(begin)).truncatingRemainder(dividingBy: 2 * .pi)
                // Two polygons at the same place are the walls of neighbors, not of something without any thickness.
                pairs.append((known[begin.polygon] == known[end.polygon], way < 1e-3 ? way + 2 * .pi : way, begin.polygon, end.polygon))
            }
        }
        var taken: Set<Int> = [], result: [(Int, Int)] = []
        for pair in pairs.sorted(by: { ($0.isKnown ? 0 : 1, $0.way, $0.begin, $0.end) < ($1.isKnown ? 0 : 1, $1.way, $1.begin, $1.end) }) where !taken.contains(pair.begin) && !taken.contains(pair.end) {
            taken.formUnion([pair.begin, pair.end])
            result.append((pair.begin, pair.end))
        }
        return result
    }

    /// Nothing but some of the polygons, without any color.
    func extracting(_ numbers: [Int]) -> Self {
        var result = Self(), known: [Int32: Int32] = [:]
        for polygon in numbers.map({ polygons[$0] }) {
            let outline = corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].map { corner in
                if let point = known[corner.point] { return ImportScene.Corner(point: point) }
                result.points.append(points[Int(corner.point)])
                known[corner.point] = Int32(result.points.count - 1)
                return ImportScene.Corner(point: Int32(result.points.count - 1))
            }
            result.add(outline, material: -1)
        }
        return result
    }
}

/// Things with numbers that belong together.
private nonisolated struct Groups {
    private var parents: [Int]

    init(_ count: Int) { parents = Array(0..<count) }

    mutating func root(_ index: Int) -> Int {
        var index = index
        while parents[index] != index {
            parents[index] = parents[parents[index]]
            index = parents[index]
        }
        return index
    }

    mutating func join(_ a: Int, _ b: Int) { parents[root(b)] = root(a) }
}
