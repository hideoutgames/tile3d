import Foundation
import simd

/// Lets tiles stand out that lie directly on others, such as moss, a poster or a door on a wall.
///
/// On the canvas, whatever comes later is on top, see `TileLevels`. An engine only goes by how far away things are, and where that is the same,
/// both of them flicker. So in files the upper one is a little in front, which is too little to be seen.
nonisolated struct TileStack {
    /// A flat piece of a tile, and how far it stands out.
    private struct Piece {
        var tile: FlatTile
        var face: Int32
        var height: Float = 0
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

    private var tiles: [Piece] = []
    private var boxes: [FlatTile.Box] = []
    private var cells: TileCells
    /// How far one tile is in front of the next.
    private let step: Float
    /// Tiles that are closer than this are in the same plane.
    private let slack: Float
    private let margin: Float

    /// All meshes that will be added, and the size of a pixel in their space.
    init(_ meshes: [Mesh], pixel: Float) {
        step = pixel / 50
        (slack, margin) = (step / 2, pixel / 16)
        let count = meshes.reduce(0) { $0 + $1.faces.count }
        cells = TileCells(size: TileCells.size(for: meshes, pixel: pixel), slack: slack, count: count)
        tiles.reserveCapacity(count)
        boxes.reserveCapacity(count)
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
                    let corners = faces[index].corners
                    func corner(_ number: Int32) -> SIMD3<Float> { vertices[Int(number)].position + origin }
                    FlatTile.pieces(corner(corners.x), corner(corners.y), corner(corners.z), corners.w < 0 ? nil : corner(corners.w), normal: normals[index], slack: slack) {
                        tiles.append(Piece(tile: $0, face: Int32(index)))
                        boxes.append($0.box)
                    }
                }
            }
        }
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
                    let box = boxes[index], piece = tiles[index], tile = piece.tile
                    guard let area = cells.area(of: box), tile.normal != .zero else { continue }
                    var height: Float = 0, meetsBack = false

                    func look(at other: Int) {
                        guard box.reaches(boxes[other], by: margin) else { return }
                        let below = tiles[other].tile, facing = dot(tile.normal, below.normal)
                        guard abs(facing) > 0.9995, below.isLevel(with: tile, slack), !tile.isApart(from: below, margin), !below.isApart(from: tile, margin) else { return }
                        guard facing > 0 else { return meetsBack = true }
                        height = max(height, tiles[other].height + step)
                        if other >= first, tiles[other].face != piece.face { shared.formUnion(mesh.points(sharedBy: Int(piece.face), Int(tiles[other].face))) }
                    }

                    if area.isLarge {
                        for other in 0..<index { look(at: other) }
                    } else {
                        for other in cells.large { look(at: Int(other)) }
                        cells.visit(area, look)
                    }
                    cells.add(index, area)

                    if meetsBack, height == 0 {
                        // Blocks that touch hide this place. Something flat, such as a poster on the inside of a wall, is meant to be seen from its front.
                        let known = table ?? VertexTable(mesh)
                        table = known
                        if mesh.isLoose(Int(piece.face), normals, known) { height = step }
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

    // MARK: Moving

    /// Moves the points of all tiles that lie on others. Tiles next to them share these points, so the surface stays closed. Only where a tile
    /// shares a point with one that it covers, it gets a point of its own.
    private mutating func raise(_ mesh: inout Mesh, from first: Int, shared: Set<Int>) -> [Int] {
        var pushes: [SIMD3<Float>: [Push]] = [:], added: [Int] = [], copies: [Copy: Int] = [:]
        let raised = tiles[first...].filter { $0.height > 0 }
        for tile in raised {
            for corner in mesh.faces[Int(tile.face)].indices {
                let place = mesh.position(corner)
                if pushes[place]?.contains(where: { $0.height == tile.height && dot($0.normal, tile.tile.normal) > 0.9999 }) != true { pushes[place, default: []].append(Push(normal: tile.tile.normal, height: tile.height)) }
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
            for corner in mesh.faces[Int(tiles[index].face)].indices where ways[corner] != .zero { tiles[index].height = max(tiles[index].height, dot(ways[corner], tiles[index].tile.normal)) }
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
