import Foundation
import simd

/// Makes one out of everything that lies on top of each other.
nonisolated extension Mesh {
    /// What is left after overlapping things were joined.
    struct Joined: Sendable {
        var mesh: Mesh
        /// How many points gave way to another one.
        var pointCount: Int
        /// How many tiles are gone because another one lies in the same place.
        var tileCount: Int
        /// Where each old vertex and each old face ended up, the same way as `weld` tells it.
        var vertices: [Int]
        var faces: [Int?]
    }

    /// Joins points that are closer together than a distance, and leaves out tiles that nobody needs then. Nil when nothing overlaps.
    ///
    /// Only the points of some tiles take part. With some points given, those are joined with whatever is close to them, and all others stay the
    /// way they are. Points meet where the one of them was that is closest to the pixel grid. With the tile sizes of the sheets, tiles that
    /// change show more or less of their picture instead of stretching it.
    func joiningOverlaps(
        within distance: Float, among tiles: Set<Int>, only points: Set<Int>? = nil, pixel: Float, mirror: Mirror? = nil, clipping tileSizes: [UUID: Float]? = nil
    ) -> Joined? {
        let (target, places) = meetings(within: distance, of: vertices(of: tiles), only: points, pixel: pixel, mirror: mirror)
        let moved = target.indices.filter { index in places[target[index]].map { $0 != position(index) } ?? false }
        var result = self
        if !moved.isEmpty {
            let changed = faces(using: Set(moved))
            result.updateVertices(moved) { $1.position = places[target[$0]]! }
            if let tileSizes { result.clipTextures(of: changed, since: self, tileSizes: tileSizes) }
            result.chooseDiagonals(of: changed)
        }
        let joined = result.join(target)
        var left = Set(tiles.compactMap { joined.faces[$0] })
        // Points whose tiles have all collapsed are gone.
        if let points { left.formIntersection(result.faces(using: Set(points.map { joined.vertices[$0] }.filter { $0 >= 0 }))) }
        let doubles = result.doubles(among: left), pointCount = target.indices.count { target[$0] != $0 }
        guard pointCount > 0 || !doubles.isEmpty else { return nil }
        let rest = result.leaveOut(doubles)
        return Joined(
            mesh: result, pointCount: pointCount, tileCount: doubles.count, vertices: joined.vertices.map { $0 < 0 ? -1 : rest.vertices[$0] },
            faces: joined.faces.map { $0.flatMap { rest.faces[$0] } })
    }

    // MARK: Points

    /// Finds for every vertex the one that it gives way to, or itself, and the places of those that others give way to.
    private func meetings(
        within distance: Float, of candidates: Set<Int>, only selected: Set<Int>?, pixel: Float, mirror: Mirror?
    ) -> (target: [Int], places: [Int: SIMD3<Float>]) {
        // Points that are exactly that far apart stay, whatever is lost to rounding.
        let reach = max(distance - pixel * 0.01, Self.weldDistance), order = candidates.sorted()
        let spots = Dictionary(uniqueKeysWithValues: zip(order, spots(of: order, only: selected, within: reach, mirror)))
        var crowds: [SIMD3<Float>: Int] = [:]
        for spot in spots.values { crowds[spot, default: 0] += 1 }

        /// Both sides meet on the mirror, so what lies there comes first. Then it goes by the distance to the grid. When there still is a choice,
        /// points that nobody has selected stay where they are, and so do most of the others.
        let ranked = order.map { index -> (index: Int, weight: (Int, Int, Int, Int), rank: SIMD3<Float>) in
            let spot = spots[index]!, steps = spot / pixel, gap = simd_distance(steps, steps.rounded(.toNearestOrAwayFromZero))
            let planes = mirror.map { mirror in mirror.axes.count { abs(spot[$0] - mirror.place[$0]) < Mirror.reach } } ?? 0
            return (index, (-planes, Int((gap * 64).rounded()), selected?.contains(index) == true ? 1 : 0, -crowds[spot]!), mirror?.rank(spot) ?? spot)
        }.sorted { a, b in
            if a.weight != b.weight { return a.weight < b.weight }
            return a.rank == b.rank ? a.index < b.index : Mirror.precedes(a.rank, b.rank)
        }
        var leaders = PointIndex(capacity: ranked.count, reach: reach), target = Array(vertices.indices), places: [Int: SIMD3<Float>] = [:]
        for (index, _, _) in ranked {
            let isFree = selected?.contains(index) ?? true
            if let leader = leaders.closest(to: spots[index]!, where: { isFree || selected!.contains($0) }) {
                (target[index], places[leader]) = (leader, spots[leader])
            } else {
                leaders.insert(index, at: spots[index]!)
            }
        }
        return (target, places)
    }

    /// Where points are, or where they meet their twin on the other side of a mirror when that is close enough.
    private func spots(of points: [Int], only selected: Set<Int>?, within reach: Float, _ mirror: Mirror?) -> [SIMD3<Float>] {
        guard let mirror else { return points.map(position) }
        var known = PointIndex(capacity: points.count)
        for point in points { known.insert(point, at: position(point)) }
        return points.map { point in
            var spot = position(point)
            guard selected?.contains(point) ?? true else { return spot }
            for axis in mirror.axes where abs(spot[axis] - mirror.place[axis]) * 2 < reach {
                if known.find(Reflection(across: [axis], at: mirror.place)(position(point))) != nil { spot[axis] = mirror.place[axis] }
            }
            return spot
        }
    }

    // MARK: Tiles

    /// Tiles that nobody needs: those below another one with the same corners, and both sides of a wall inside of the model.
    private func doubles(among part: Set<Int>) -> Set<Int> {
        var first: [SIMD4<Int32>: Int] = [:], groups: [SIMD4<Int32>: [Int]] = [:]
        first.reserveCapacity(part.count)
        for face in part.sorted() {
            let place = MeshBuilder.place(of: faces[face])
            if let other = first[place] { groups[place, default: [other]].append(face) } else { first[place] = face }
        }
        var gone: Set<Int> = [], pairs: [(Int, Int)] = []
        for group in groups.values {
            // The last one is drawn over the others.
            let upper = group.last!, same = group.filter { faces[$0].runs(like: faces[upper]) == true }, opposite = group.filter { faces[$0].runs(like: faces[upper]) == false }
            gone.formUnion(same.dropLast() + opposite.dropLast())
            if let other = opposite.last { pairs.append((upper, other)) }
        }
        return gone.union(innerWalls(among: pairs, without: gone))
    }

    /// Of all pairs of tiles that look into opposite directions, those that have something solid in front of both. The model goes on at all of
    /// their edges, on both sides and away from where they look. A leaf ends somewhere, and a wall between two rooms can be seen.
    private func innerWalls(among pairs: [(Int, Int)], without gone: Set<Int>) -> Set<Int> {
        guard !pairs.isEmpty else { return [] }
        let table = EdgeTable(self, without: gone)
        var walls = Set(pairs.indices), numbers: [Int: Int] = [:]
        for (index, pair) in pairs.enumerated() { (numbers[pair.0], numbers[pair.1]) = (index, index) }
        func isInside(_ index: Int) -> Bool {
            let pair = pairs[index], face = faces[pair.0], normal = normal(of: pair.0)
            return (0..<face.count).allSatisfy { corner in
                let from = face[corner], to = face[(corner + 1) % face.count], middle = (position(from) + position(to)) / 2
                var goesOn = (front: false, back: false), meetsWall = false
                for use in table.uses(of: Edge(from, to)) where use.face != pair.0 && use.face != pair.1 {
                    if let other = numbers[use.face] {
                        if walls.contains(other) { meetsWall = true }
                        continue
                    }
                    // Tiles of the same surface go along their common edge in opposite directions.
                    let continuesFirst = faces[use.face][use.corner] == to, way = (center(of: use.face) - middle).normalizedOrZero
                    guard dot(way, continuesFirst ? normal : -normal) < 0.02 else { return false }
                    if continuesFirst { goesOn.front = true } else { goesOn.back = true }
                }
                return meetsWall || goesOn.front && goesOn.back
            }
        }
        // Without a neighbor, a tile is no part of a wall any more, which can also be true for the next one then.
        while true {
            let loose = walls.filter { !isInside($0) }
            if loose.isEmpty { return Set(walls.flatMap { [pairs[$0].0, pairs[$0].1] }) }
            walls.subtract(loose)
        }
    }

    private mutating func leaveOut(_ gone: Set<Int>) -> (vertices: [Int], faces: [Int?]) {
        guard !gone.isEmpty else { return (Array(vertices.indices), faces.indices.map { $0 }) }
        var next = 0
        let numbers = faces.indices.map { index -> Int? in
            if gone.contains(index) { return nil }
            next += 1
            return next - 1
        }
        edit { _, faces in faces = faces.indices.filter { !gone.contains($0) }.map { faces[$0] } }
        return (removeUnusedVertices(), numbers)
    }
}

private nonisolated extension Face {
    /// Whether it goes around the same corners in the same direction. False for the opposite direction, and nil for another shape.
    func runs(like other: Face) -> Bool? {
        guard count == other.count, let start = indices.firstIndex(of: other[0]) else { return nil }
        if (0..<count).allSatisfy({ self[(start + $0) % count] == other[$0] }) { return true }
        return (0..<count).allSatisfy { self[(start + count - $0) % count] == other[$0] } ? false : nil
    }
}
