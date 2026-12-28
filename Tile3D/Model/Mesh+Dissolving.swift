import simd

nonisolated extension Mesh {
    /// Takes points out of a surface, and closes it over the places where they were. Tiles that have nothing left to hold on to are gone.
    ///
    /// The new tiles keep as close to the old shape as they can: a point on a straight edge leaves that edge the way it is, and the corner of a block
    /// is cut off. Only `allowed` tiles take part, or all of them. Things that mirror each other end up the same.
    mutating func dissolve(_ points: Set<Int>, among allowed: Set<Int>? = nil, mirror: Mirror? = nil) {
        var touched = faces(using: points).filter { allowed?.contains($0) ?? true }
        // Whatever is selected as a whole just goes.
        let whole = Set(pieces.filter { piece in piece.allSatisfy { face in faces[face].indices.allSatisfy(points.contains) && allowed?.contains(face) ?? true } }.joined())
        if !whole.isEmpty {
            guard whole.count < touched.count else { return removeFaces(whole) }
            touched.removeAll(where: whole.contains)
        }
        guard !touched.isEmpty else { return }
        var surgery = Surgery(self, touched, points: points, mirror: mirror)
        for point in points.filter({ vertices.indices.contains($0) }).sorted(by: { surgery.precedes($0, $1) }) { surgery.remove(point) }
        let (faces, isNew) = surgery.result
        self = Mesh(vertices: vertices, faces: faces)
        chooseDiagonals(of: isNew)
        removeFaces(whole)
        removeUnusedVertices()
    }

    /// Points that are only there for some edges, like those of a cut that went around a block. Without the edges, nobody needs them.
    func points(onlyOn edges: Set<Edge>, among allowed: Set<Int>? = nil) -> Set<Int> {
        let ends = Set(edges.flatMap { [$0.a, $0.b] })
        return faces(using: ends).filter { allowed?.contains($0) ?? true }.reduce(into: ends) { ends, face in
            let sides = faces[face].edges.filter(edges.contains)
            for corner in faces[face].indices where !sides.contains(where: { $0.a == corner || $0.b == corner }) { ends.remove(corner) }
        }
    }
}

/// Removes points one after the other. Points keep their numbers all the way.
private nonisolated struct Surgery {
    private struct Tile {
        var face: Face
        /// The tile that its picture came from, which may have had corners that are gone by now.
        var source: Face
        /// Where it goes in the list. Whatever comes later in there lies on top.
        var home: Int
        var isNew = false
    }

    /// Tiles around a point that show one picture, which goes on from one to the next.
    private struct Family {
        var tiles: [Tile]
        var area: Float
        var normal: SIMD3<Float>
        /// What the picture shows at every corner, also at those that are gone.
        var corners: [Int: FaceCorner] = [:]
        var largest: Tile { tiles[0] }
    }

    private let mesh: Mesh
    private let mirror: Mirror?
    private var tiles: [Int: Tile] = [:]
    private var next: Int
    /// The tiles at every point that goes.
    private var users: [Int: Set<Int>]
    /// The corners of tiles that stay, so that no second one gets into the same place.
    private var taken: [Set<Int>] = []

    init(_ mesh: Mesh, _ touched: [Int], points: Set<Int>, mirror: Mirror?) {
        (self.mesh, self.mirror, next) = (mesh, mirror, mesh.faces.count)
        users = Dictionary(uniqueKeysWithValues: points.map { ($0, []) })
        let near = mesh.vertices(of: touched), going = Set(touched)
        for index in touched { add(Tile(face: mesh.faces[index], source: mesh.faces[index], home: index), as: index) }
        for (index, face) in mesh.faces.enumerated() where !going.contains(index) && near.contains(face[0]) && face.indices.allSatisfy(near.contains) { taken.append(Set(face.indices)) }
    }

    /// All tiles in their order, and the numbers of those that are new.
    var result: (faces: [Face], isNew: [Int]) {
        var pieces: [Int: [Tile]] = [:], faces: [Face] = [], isNew: [Int] = []
        for (_, tile) in tiles.sorted(by: { $0.key < $1.key }) { pieces[tile.home, default: []].append(tile) }
        let going = Set(touchedHomes)
        for index in mesh.faces.indices {
            guard going.contains(index) else {
                faces.append(mesh.faces[index])
                continue
            }
            for tile in pieces[index] ?? [] {
                if tile.isNew { isNew.append(faces.count) }
                faces.append(tile.face)
            }
        }
        return (faces, isNew)
    }

    private var touchedHomes: [Int] = []

    private mutating func add(_ tile: Tile, as number: Int) {
        if number == tile.home, !tile.isNew { touchedHomes.append(number) }
        tiles[number] = tile
        for corner in tile.face.indices { users[corner]?.insert(number) }
    }

    private func rank(_ place: SIMD3<Float>) -> SIMD3<Float> { mirror?.rank(place) ?? place }

    /// Twins come right after each other, so both sides go the same way.
    func precedes(_ a: Int, _ b: Int) -> Bool {
        let first = rank(mesh.position(a)), second = rank(mesh.position(b))
        return first == second ? a < b : Mirror.precedes(first, second)
    }

    private func normal(_ face: Face) -> SIMD3<Float> {
        let points = face.indices.map { mesh.position($0) }
        return (points.count == 4 ? cross(points[2] - points[0], points[3] - points[1]) : cross(points[1] - points[0], points[2] - points[0])).normalizedOrZero
    }

    private func area(_ face: Face) -> Float {
        face.triangles.reduce(0) { sum, corners in
            let a = mesh.position(face[corners.0])
            return sum + simd_length(cross(mesh.position(face[corners.1]) - a, mesh.position(face[corners.2]) - a)) / 2
        }
    }

    // MARK: One point

    mutating func remove(_ point: Int) {
        var open = (users[point] ?? []).sorted()
        while !open.isEmpty {
            let fan = fan(around: point, &open), rim = rim(of: fan.tiles, around: point, isClosed: fan.isClosed)
            let new = mend(rim, fan.tiles.map { tiles[$0]! }, around: point, isClosed: fan.isClosed)
            for number in fan.tiles {
                for corner in tiles[number]!.face.indices { users[corner]?.remove(number) }
                tiles[number] = nil
            }
            for tile in new where !taken.contains(Set(tile.face.indices)) {
                add(tile, as: next)
                next += 1
            }
        }
        users[point] = nil
    }

    /// The corners after and before a point in a tile.
    private func sides(_ number: Int, at point: Int) -> (after: Int, before: Int) {
        let corners = tiles[number]!.face.indices, index = corners.firstIndex(of: point)!
        return (corners[(index + 1) % corners.count], corners[(index + corners.count - 1) % corners.count])
    }

    /// Takes tiles around a point that hang together there, counterclockwise. Tiles that only show the back of others do not belong to them.
    private func fan(around point: Int, _ open: inout [Int]) -> (tiles: [Int], isClosed: Bool) {
        let around = open.map { (number: $0, sides: sides($0, at: point), normal: normal(tiles[$0]!.face)) }
        func follow(_ index: Int, among free: Set<Int>) -> Int? {
            free.filter { around[$0].sides.after == around[index].sides.before && dot(around[$0].normal, around[index].normal) > -0.999 }
                .max { (dot(around[$0].normal, around[index].normal), $1) < (dot(around[$1].normal, around[index].normal), $0) }
        }
        let all = Set(around.indices)
        // It begins at an open side, if there is one.
        let start = around.indices.first { index in
            !around.indices.contains { $0 != index && around[$0].sides.before == around[index].sides.after && dot(around[$0].normal, around[index].normal) > -0.999 }
        } ?? 0
        var way = [start], free = all.subtracting([start])
        while let step = follow(way.last!, among: free) {
            way.append(step)
            free.remove(step)
        }
        open = free.sorted().map { around[$0].number }
        return (way.map { around[$0].number }, way.count > 1 && around[way.last!].sides.before == around[start].sides.after)
    }

    /// The points around the fan.
    private func rim(of fan: [Int], around point: Int, isClosed: Bool) -> [Int] {
        var rim: [Int] = []
        for number in fan {
            let corners = tiles[number]!.face.indices, index = corners.firstIndex(of: point)!
            // The last corner is the first one of the next tile.
            rim += (1..<corners.count - 1).map { corners[(index + $0) % corners.count] }
        }
        return isClosed ? rim : rim + [sides(fan.last!, at: point).before]
    }

    // MARK: New tiles

    /// Fills the rim of a fan without its middle.
    private func mend(_ rim: [Int], _ fan: [Tile], around point: Int, isClosed: Bool) -> [Tile] {
        guard rim.count > 2 else { return [] }
        let normals = fan.map { normal($0.face) }, middle = mesh.position(point), size = rim.map { simd_distance(mesh.position($0), middle) }.max()!
        guard size > 0 else { return [] }
        let places = rim.map { mesh.position($0) }, corners = fan.map(\.face.corners)
        /// The tile that these are corners of already.
        func owner(_ a: Int, _ b: Int, _ c: Int) -> Int? {
            func has(_ tile: SIMD4<Int32>, _ corner: Int) -> Bool { tile.x == corner || tile.y == corner || tile.z == corner || tile.w == corner }
            return corners.firstIndex { has($0, a) && has($0, b) && has($0, c) }
        }

        /// Something that would face the other way is only right where nothing else is possible, and a tile without any area never is.
        func cost(_ a: Int, _ b: Int, _ c: Int) -> Float {
            guard rim[a] != rim[b], rim[b] != rim[c], rim[c] != rim[a] else { return 1e9 }
            let (p, q, r) = (places[a], places[b], places[c]), across = cross(q - p, r - p), area = simd_length(across) / 2
            guard area > size * size * 1e-5 else { return 1e8 }
            var facing = -Float.infinity
            for normal in normals { facing = max(facing, dot(normal, across)) }
            // How much of the shape is lost or won. After that, tiles that keep their picture count, and then short sides.
            let volume = abs(dot(across, middle - p)) / 6 / (size * size * size), around = simd_distance(p, q) + simd_distance(q, r) + simd_distance(r, p)
            return (facing < 0.04 * area ? 1e6 : 0) + volume * 1e4 + (owner(rim[a], rim[b], rim[c]) != nil ? 0 : area / (size * size) + around / size * 0.1 + twist(p, q, r))
        }
        /// Decides between equals in the same way on both sides of a mirror.
        func twist(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ r: SIMD3<Float>) -> Float {
            guard mirror != nil else { return 0 }
            let sum = rank(p) + rank(q) + rank(r), mixed = dot(sum, SIMD3(0.137, 0.291, 0.411))
            return (mixed - mixed.rounded(.down)) * 1e-3
        }

        // The cheapest way to fill what lies between every two points of the rim.
        let count = rim.count
        var best = [Float](repeating: 0, count: count * count), tips = [Int](repeating: 0, count: count * count)
        for length in 2..<count {
            for first in 0..<count - length {
                let last = first + length
                var least = Float.infinity
                for tip in first + 1..<last {
                    let known = best[first * count + tip] + best[tip * count + last]
                    guard known < least, case let sum = known + cost(first, tip, last), sum < least else { continue }
                    (least, tips[first * count + last]) = (sum, tip)
                }
                best[first * count + last] = least
            }
        }
        var triangles: [[Int]] = [], waiting = [(0, count - 1)]
        while let (first, last) = waiting.popLast() {
            guard last - first > 1 else { continue }
            let tip = tips[first * count + last], own = cost(first, tip, last)
            // At an open side, a dent stays a dent.
            if own < (isClosed ? 1e8 : 1e6) { triangles.append([rim[first], rim[tip], rim[last]]) }
            waiting += [(first, tip), (tip, last)]
        }

        let families = families(fan, normals, around: point, isClosed: isClosed)
        let owners = triangles.map { owner($0[0], $0[1], $0[2]) }, pieces = joined(zip(triangles, owners).filter { $1 == nil }.map(\.0)) { a, b in dot(a, b) > 0.7 }
        var result = zip(triangles, owners).compactMap { piece, owner in owner.map { part(piece, of: fan[$0]) } }
        for piece in pieces {
            if let tile = picture(piece, families, isLast: piece.count == 3) { result.append(tile) } else {
                for triangle in [[piece[0], piece[1], piece[2]], [piece[0], piece[2], piece[3]]] { if let tile = picture(triangle, families, isLast: true) { result.append(tile) } }
            }
        }
        return merged(result)
    }

    /// Triangles that make one good tile together. `isFlat` compares their directions.
    private func joined(_ triangles: [[Int]], isFlat: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> [[Int]] {
        var candidates: [(first: Int, second: Int, quad: [Int], quality: Float, rank: SIMD3<Float>)] = []
        for first in triangles.indices {
            for second in triangles.indices where second > first {
                guard let quad = Self.quad(triangles[first], triangles[second]), isFlat(normal(of: triangles[first]), normal(of: triangles[second])) else { continue }
                let quality = quality(quad)
                if quality > 0.03 { candidates.append((first, second, quad, quality, rank(quad.reduce(.zero) { $0 + mesh.position($1) } / 4))) }
            }
        }
        var used: Set<Int> = [], result: [[Int]] = []
        for candidate in candidates.sorted(by: { abs($0.quality - $1.quality) < 1e-4 ? Mirror.precedes($0.rank, $1.rank) : $0.quality > $1.quality })
        where used.isDisjoint(with: [candidate.first, candidate.second]) {
            used.formUnion([candidate.first, candidate.second])
            result.append(candidate.quad)
        }
        return result + triangles.indices.filter { !used.contains($0) }.map { triangles[$0] }
    }

    /// Two triangles with a side in common, around both of them. That side runs between the first and the third corner.
    private static func quad(_ a: [Int], _ b: [Int]) -> [Int]? {
        for corner in 0..<3 {
            let start = a[corner], end = a[(corner + 1) % 3]
            if let other = b.firstIndex(of: end), b[(other + 1) % 3] == start { return [start, b[(other + 2) % 3], end, a[(corner + 2) % 3]] }
        }
        return nil
    }

    private func normal(of piece: [Int]) -> SIMD3<Float> {
        cross(mesh.position(piece[1]) - mesh.position(piece[0]), mesh.position(piece[2]) - mesh.position(piece[0])).normalizedOrZero
    }

    /// Zero or less for quads with a dent, and larger the squarer they are.
    private func quality(_ quad: [Int]) -> Float {
        let points = quad.map { mesh.position($0) }, normal = cross(points[2] - points[0], points[3] - points[1]).normalizedOrZero
        return (0..<4).map { corner in
            let here = points[corner]
            return dot(cross((points[(corner + 1) % 4] - here).normalizedOrZero, (points[(corner + 3) % 4] - here).normalizedOrZero), normal)
        }.min()!
    }

    // MARK: Pictures

    private func families(_ fan: [Tile], _ normals: [SIMD3<Float>], around point: Int, isClosed: Bool) -> [Family] {
        func corner(_ tile: Tile, _ vertex: Int) -> FaceCorner? { tile.face.indices.firstIndex(of: vertex).map { tile.face.corner($0) } }
        /// Whether a picture goes on over the side between two tiles, and is not folded there.
        func goesOn(_ a: Tile, _ b: Tile) -> Bool {
            guard a.face.sheet == b.face.sheet, Self.isTurned(a.face) == Self.isTurned(b.face) else { return false }
            let shared = a.face.indices.filter(b.face.indices.contains)
            return shared.count > 1 && shared.allSatisfy { simd_distance(corner(a, $0)!.uv, corner(b, $0)!.uv) < 0.01 }
        }
        var numbers = Array(fan.indices)
        for index in fan.indices where index > 0 || isClosed && fan.count > 2 {
            let before = (index + fan.count - 1) % fan.count
            if goesOn(fan[before], fan[index]) { let old = numbers[index], new = numbers[before]; numbers = numbers.map { $0 == old ? new : $0 } }
        }
        return Dictionary(grouping: fan.indices, by: { numbers[$0] }).sorted { $0.key < $1.key }.map { _, members in
            let sorted = members.sorted { area(fan[$0].face) > area(fan[$1].face) }
            var family = Family(
                tiles: sorted.map { fan[$0] }, area: members.reduce(0) { $0 + area(fan[$1].face) }, normal: members.reduce(.zero) { $0 + normals[$1] * area(fan[$1].face) }.normalizedOrZero)
            for tile in family.tiles {
                for face in [tile.face, tile.source] { for (index, vertex) in face.indices.enumerated() where family.corners[vertex] == nil { family.corners[vertex] = face.corner(index) } }
            }
            return family
        }
    }

    /// Whether the picture runs the other way around than the corners.
    private static func isTurned(_ face: Face) -> Bool { (0..<face.count).reduce(0) { $0 + cross(face.uv(at: $1), face.uv(at: ($1 + 1) % face.count)).z } > 0 }

    /// A part of a tile, with the same picture.
    private func part(_ piece: [Int], of tile: Tile) -> Tile {
        let corners = piece.map { vertex in tile.face.corner(tile.face.indices.firstIndex(of: vertex)!) }
        return Tile(face: Face(corners, from: tile.face), source: tile.source, home: tile.home, isNew: true)
    }

    /// Lets a new tile show the picture of the ones that it goes on from. Corners that these never had take the place of the closest one that is gone.
    /// Nil when that would fold the picture. The last try takes whatever there is.
    private func picture(_ piece: [Int], _ families: [Family], isLast: Bool) -> Tile? {
        let direction = normal(of: piece)
        func weight(_ family: Family) -> Float {
            let known = piece.count { family.corners[$0] != nil }
            return family.area * max(dot(family.normal, direction), 0.05) * (known == 0 ? 1e-6 : known >= piece.count - 1 ? 1 : 0.5)
        }
        let order = families.sorted { a, b in
            let (first, second) = (weight(a), weight(b))
            guard abs(first - second) <= max(first, second) * 1e-3 else { return first > second }
            return Mirror.precedes(rank(center(a.largest.face)), rank(center(b.largest.face)))
        }
        for family in order {
            var used: [SIMD2<Float>] = [], corners = [FaceCorner?](repeating: nil, count: piece.count)
            for (slot, vertex) in piece.enumerated() { if let corner = family.corners[vertex] { (corners[slot], used) = (corner, used + [corner.uv]) } }
            for (slot, vertex) in piece.enumerated() where corners[slot] == nil {
                let place = mesh.position(vertex)
                let free = family.corners.filter { known in !used.contains { simd_distance($0, known.value.uv) < 0.01 } }
                guard var corner = free.min(by: { (simd_distance(mesh.position($0.key), place), $0.key) < (simd_distance(mesh.position($1.key), place), $1.key) })?.value else { continue }
                corner.vertex = vertex
                (corners[slot], used) = (corner, used + [corner.uv])
            }
            let found = corners.compactMap(\.self)
            guard found.count == piece.count else { continue }
            let face = Face(found, from: family.largest.face)
            if isLast && family.tiles.count == families.reduce(0, { $0 + $1.tiles.count }) || !isFolded(face, isTurned: Self.isTurned(family.largest.source)) {
                return Tile(face: face, source: family.largest.source, home: family.largest.home, isNew: true)
            }
        }
        guard isLast, let family = order.first else { return nil }
        let corners = family.largest.source
        return Tile(face: Face(piece.enumerated().map { slot, vertex in
            var corner = corners.corner(slot % corners.count)
            corner.vertex = vertex
            return corner
        }, from: corners), source: corners, home: family.largest.home, isNew: true)
    }

    private func center(_ face: Face) -> SIMD3<Float> { face.indices.reduce(.zero) { $0 + mesh.position($1) } / Float(face.count) }

    /// Whether some part of the picture would lie over another one, or shrink to a line.
    private func isFolded(_ face: Face, isTurned: Bool) -> Bool {
        let corners = face.count == 3 ? [[0, 1, 2]] : [[0, 1, 2], [0, 2, 3], [0, 1, 3], [1, 2, 3]]
        return corners.contains { corners in
            let (a, b, c) = (face.uv(at: corners[0]), face.uv(at: corners[1]), face.uv(at: corners[2])), turn = cross(b - a, c - a).z
            return abs(turn) < 0.01 || (turn > 0) != isTurned
        }
    }

    /// Puts triangles together again when they lie in one plane and show one picture.
    private func merged(_ new: [Tile]) -> [Tile] {
        var result = new.filter { $0.face.count == 4 }
        let triangles = new.filter { $0.face.count == 3 }
        let quads = joined(triangles.map(\.face.indices)) { dot($0, $1) > 0.9999 }
        for piece in quads {
            guard piece.count == 4 else {
                result += triangles.filter { Set($0.face.indices) == Set(piece) }.prefix(1)
                continue
            }
            let parts = triangles.filter { Set(piece).isSuperset(of: $0.face.indices) }
            var corners: [Int: FaceCorner] = [:], isOne = parts.count == 2 && parts[0].face.sheet == parts[1].face.sheet && parts[0].face.bone == parts[1].face.bone && parts[0].face.isSmooth == parts[1].face.isSmooth
            for part in parts {
                for index in 0..<3 {
                    let corner = part.face.corner(index)
                    if let known = corners[corner.vertex], simd_distance(known.uv, corner.uv) > 0.01 || known.tint != corner.tint { isOne = false }
                    corners[corner.vertex] = corner
                }
            }
            let face = Face(piece.compactMap { corners[$0] }, from: parts[0].face)
            if isOne, face.count == 4, !isFolded(face, isTurned: Self.isTurned(face)) {
                result.append(Tile(face: face, source: parts[0].source, home: parts[0].home, isNew: true))
            } else {
                result += parts
            }
        }
        return result
    }
}
