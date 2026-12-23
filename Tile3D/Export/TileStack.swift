import Foundation
import simd

/// Lets tiles stand out that lie directly on others, such as moss, a poster or a door on a wall.
///
/// On the canvas, whatever comes later is on top. An engine only goes by how far away things are, and where that is the same, both of them
/// flicker. So in files the upper one is a little in front, which is too little to be seen.
nonisolated struct TileStack {
    /// The space that something takes up.
    private struct Box {
        var low: SIMD3<Float>
        var high: SIMD3<Float>
    }

    /// A flat piece with up to four corners. Triangles have their last one twice.
    private struct Tile {
        var a, b, c, d: SIMD3<Float>
        var normal: SIMD3<Float>
        var face: Int32
        /// How far it stands out.
        var height: Float = 0

        var box: Box { Box(low: simd_min(simd_min(a, b), simd_min(c, d)), high: simd_max(simd_max(a, b), simd_max(c, d))) }

        /// Whether another tile is in the same plane.
        func isLevel(with other: Tile, _ slack: Float) -> Bool {
            func isLevel(_ corner: SIMD3<Float>) -> Bool { abs(dot(corner - a, normal)) < slack }
            return isLevel(other.a) && isLevel(other.b) && isLevel(other.c) && isLevel(other.d)
        }

        /// Whether a straight line along one side keeps another tile apart. Having less than `margin` in common does not count.
        func isApart(from other: Tile, _ margin: Float) -> Bool {
            func separates(_ start: SIMD3<Float>, _ end: SIMD3<Float>) -> Bool {
                let out = cross(end - start, normal), border = dot(start, out) - margin * simd_length(out)
                return start != end && dot(other.a, out) >= border && dot(other.b, out) >= border && dot(other.c, out) >= border && dot(other.d, out) >= border
            }
            return separates(a, b) || separates(b, c) || separates(c, d) || separates(d, a)
        }
    }

    /// The direction that a point has to move in, and how far.
    private struct Push {
        var normal: SIMD3<Float>
        var height: Float
    }

    private struct Copy: Hashable {
        var vertex: Int
        var height: Float
    }

    private var tiles: [Tile] = []
    private var boxes: [Box] = []
    /// The latest tile in every cell of space, and the one before each of them.
    private var latest: [Int32]
    private var entries: [(tile: Int32, before: Int32)] = []
    /// Those that take up so many cells that it is faster to look at them every time.
    private var large: [Int32] = []
    private let cell: Float
    /// How far one tile is in front of the next.
    private let step: Float
    /// Tiles that are closer than this are in the same plane.
    private let slack: Float
    private let margin: Float

    /// All meshes that will be added, and the size of a pixel in their space.
    init(_ meshes: [Mesh], pixel: Float) {
        step = pixel / 50
        (slack, margin) = (step / 2, pixel / 16)
        var count = 0, length: Float = 0
        for mesh in meshes {
            count += mesh.faces.count
            // A few of them tell how large most tiles are.
            let share = max(mesh.faces.count / 64, 1)
            for index in stride(from: 0, to: mesh.faces.count, by: share) {
                let corners = mesh.faces[index].corners
                length += simd_distance(mesh.position(Int(corners.x)), mesh.position(Int(corners.z))) * Float(share)
            }
        }
        cell = max(length / Float(max(count, 1)) * 1.4, pixel)
        latest = Array(repeating: -1, count: 1 << (Int.bitWidth - max(count, 8).leadingZeroBitCount + 1))
        tiles.reserveCapacity(count)
        boxes.reserveCapacity(count)
        entries.reserveCapacity(count * 3)
    }

    /// Adds the next mesh, from bottom to top. `normals` has one direction for every face. Returns the number of the old point for every
    /// point that was added, or nil when the mesh stays the same.
    mutating func add(_ mesh: inout Mesh, normals: [SIMD3<Float>], at origin: SIMD3<Float>) -> [Int]? {
        let first = tiles.count
        addTiles(of: mesh, normals: normals, at: origin)
        let (isRaised, shared) = stack(from: first, mesh, normals)
        return isRaised ? raise(&mesh, from: first, shared: shared) : nil
    }

    private mutating func addTiles(of mesh: Mesh, normals: [SIMD3<Float>], at origin: SIMD3<Float>) {
        mesh.vertices.withUnsafeBufferPointer { vertices in
            mesh.faces.withUnsafeBufferPointer { faces in
                for index in faces.indices {
                    let corners = faces[index].corners, normal = normals[index], face = Int32(index)
                    let a = vertices[Int(corners.x)].position + origin, b = vertices[Int(corners.y)].position + origin, c = vertices[Int(corners.z)].position + origin
                    guard corners.w >= 0 else {
                        add(Tile(a: a, b: b, c: c, d: c, normal: normal, face: face))
                        continue
                    }
                    let d = vertices[Int(corners.w)].position + origin, isFlat = abs(dot(b - a, normal)) < slack && abs(dot(c - a, normal)) < slack && abs(dot(d - a, normal)) < slack
                    if isFlat, dot(cross(b - a, d - a), normal) > 0, dot(cross(d - c, b - c), normal) > 0 {
                        add(Tile(a: a, b: b, c: c, d: d, normal: normal, face: face))
                    } else {
                        // Both halves of a bent tile are flat.
                        add(Tile(a: a, b: b, c: c, d: c, normal: cross(b - a, c - a).normalizedOrZero, face: face))
                        add(Tile(a: a, b: c, c: d, d: d, normal: cross(c - a, d - a).normalizedOrZero, face: face))
                    }
                }
            }
        }
    }

    private mutating func add(_ tile: Tile) {
        tiles.append(tile)
        boxes.append(tile.box)
    }

    // MARK: Finding

    /// Finds out how far every new tile has to stand out. Also returns the points that a tile shares with one that it covers.
    private mutating func stack(from first: Int, _ mesh: Mesh, _ normals: [SIMD3<Float>]) -> (isRaised: Bool, shared: Set<Int>) {
        var isRaised = false, shared: Set<Int> = [], table: VertexTable?, tiles = tiles
        let boxes = boxes
        // Nobody else holds on to them while they change.
        self.tiles = []
        tiles.withUnsafeMutableBufferPointer { tiles in
            boxes.withUnsafeBufferPointer { boxes in
                for index in first..<tiles.count {
                    let box = boxes[index], (low, high, isLarge) = cells(box), tile = tiles[index]
                    guard low.x <= high.x, tile.normal != .zero else { continue }
                    var height: Float = 0, meetsBack = false

                    func look(at other: Int) {
                        // Two of its own cells can share a place in the table, and then a tile comes across itself.
                        guard other != index else { return }
                        // Two tiles in one plane have an area in common only if they do so along two axes at least.
                        let common = simd_min(box.high, boxes[other].high) - simd_max(box.low, boxes[other].low)
                        guard SIMD3<Int32>.zero.replacing(with: 1, where: common .> margin).wrappedSum() > 1 else { return }
                        let facing = dot(tile.normal, tiles[other].normal)
                        guard abs(facing) > 0.9995, tiles[other].isLevel(with: tile, slack), !tile.isApart(from: tiles[other], margin), !tiles[other].isApart(from: tile, margin) else { return }
                        guard facing > 0 else { return meetsBack = true }
                        height = max(height, tiles[other].height + step)
                        if other >= first, tiles[other].face != tile.face { shared.formUnion(mesh.points(sharedBy: Int(tile.face), Int(tiles[other].face))) }
                    }

                    if isLarge {
                        for other in 0..<index { look(at: other) }
                        large.append(Int32(index))
                    } else {
                        for other in large { look(at: Int(other)) }
                        for z in low.z...high.z {
                            for y in low.y...high.y {
                                for x in low.x...high.x {
                                    let place = place(x, y, z)
                                    var entry = latest[place]
                                    while entry >= 0 {
                                        look(at: Int(entries[Int(entry)].tile))
                                        entry = entries[Int(entry)].before
                                    }
                                    entries.append((Int32(index), latest[place]))
                                    latest[place] = Int32(entries.count - 1)
                                }
                            }
                        }
                    }

                    if meetsBack, height == 0 {
                        // Blocks that touch hide this place. Something flat, such as a poster on the inside of a wall, is meant to be seen from its front.
                        let known = table ?? VertexTable(mesh)
                        table = known
                        if mesh.isLoose(Int(tile.face), normals, known) { height = step }
                    }
                    guard height > 0 else { continue }
                    tiles[index].height = min(height, step * 25)
                    isRaised = true
                }
            }
        }
        self.tiles = tiles
        return (isRaised, shared)
    }

    /// The first and the last cell that something reaches into. The first one comes after the last one for places that make no sense.
    private func cells(_ box: Box) -> (low: SIMD3<Int32>, high: SIMD3<Int32>, isLarge: Bool) {
        // Many planes are at whole numbers, where a cell should not begin.
        let low = ((box.low - slack) / cell + 0.37).rounded(.down), high = ((box.high + slack) / cell + 0.37).rounded(.down), size = high - low + 1
        guard simd_reduce_max(simd_max(simd_abs(low), simd_abs(high))) < 1e9 else { return (.one, .zero, false) }
        return (SIMD3<Int32>(low), SIMD3<Int32>(high), size.x * size.y * size.z > 128)
    }

    private func place(_ x: Int32, _ y: Int32, _ z: Int32) -> Int {
        Int(truncatingIfNeeded: UInt32(bitPattern: x &* 73_856_093 ^ y &* 19_349_663 ^ z &* 83_492_791)) & (latest.count - 1)
    }

    // MARK: Moving

    /// Moves the points of all tiles that lie on others. Tiles next to them share these points, so the surface stays closed. Only where a tile
    /// shares a point with one that it covers, it gets a point of its own.
    private mutating func raise(_ mesh: inout Mesh, from first: Int, shared: Set<Int>) -> [Int] {
        var pushes: [SIMD3<Float>: [Push]] = [:], added: [Int] = [], copies: [Copy: Int] = [:]
        let raised = tiles[first...].filter { $0.height > 0 }
        for tile in raised {
            for corner in mesh.faces[Int(tile.face)].indices {
                let place = mesh.position(corner)
                if pushes[place]?.contains(where: { $0.height == tile.height && dot($0.normal, tile.normal) > 0.9999 }) != true { pushes[place, default: []].append(Push(normal: tile.normal, height: tile.height)) }
            }
        }
        var ways = [SIMD3<Float>](repeating: .zero, count: mesh.vertices.count)
        for (index, vertex) in mesh.vertices.enumerated() where !shared.contains(index) { if let pushes = pushes[vertex.position] { ways[index] = Self.way(pushes) } }
        mesh.edit { vertices, faces in
            for tile in raised where !shared.isEmpty {
                for corner in 0..<faces[Int(tile.face)].count {
                    let vertex = faces[Int(tile.face)][corner], copy = Copy(vertex: vertex, height: tile.height)
                    guard shared.contains(vertex) else { continue }
                    if copies[copy] == nil {
                        copies[copy] = vertices.count
                        vertices.append(vertices[vertex])
                        ways.append(Self.way(pushes[vertices[vertex].position]!.filter { $0.height == tile.height }))
                        added.append(vertex)
                    }
                    faces[Int(tile.face)][corner] = copies[copy]!
                }
            }
            for index in ways.indices where ways[index] != .zero { vertices[index].position += ways[index] }
        }
        // Whatever comes next has to stand out from where these tiles are now.
        for index in first..<tiles.count {
            for corner in mesh.faces[Int(tiles[index].face)].indices where ways[corner] != .zero { tiles[index].height = max(tiles[index].height, dot(ways[corner], tiles[index].normal)) }
        }
        return added
    }

    /// The shortest way that brings a point far enough in every direction.
    private static func way(_ pushes: [Push]) -> SIMD3<Float> {
        var way = SIMD3<Float>.zero
        for _ in 0..<8 {
            for push in pushes { way += push.normal * max(push.height - dot(way, push.normal), 0) }
        }
        return way
    }
}

private nonisolated extension Mesh {
    func points(sharedBy a: Int, _ b: Int) -> Set<Int> { Set(faces[a].indices).intersection(faces[b].indices) }

    /// Whether everything that shares a point with a face is as flat as the face itself.
    func isLoose(_ face: Int, _ normals: [SIMD3<Float>], _ table: VertexTable) -> Bool {
        (0..<faces[face].count).allSatisfy { corner in table.faces(of: faces[face][corner]).allSatisfy { abs(dot(normals[Int($0)], normals[face])) > 0.999 } }
    }
}
