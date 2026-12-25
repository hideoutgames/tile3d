import Foundation
import simd

/// Tiles that lie side by side on their sheet, like a box of paper that was folded open. One picture runs around the edges between them then.
///
/// Every tile keeps the shape that it has on the sheet. It is only moved, turned and mirrored, and scaled where its neighbor shows the common
/// edge larger or smaller.
nonisolated struct TextureNet {
    private typealias Outline = [SIMD2<Double>]

    /// Where the corners of each tile go, in pixels from the upper left corner of the net.
    private var places: [Int: Outline] = [:]
    /// In whole tiles.
    private(set) var size = PixelSize(width: 0, height: 0)
    /// The place on the sheet where everything begins, also in tiles.
    private var home = SIMD2(0, 0)
    private let tileSize: Int

    /// Tiles without a common edge become pieces of their own, one beside the other, in rows that are as wide as the sheet.
    init(_ faces: Set<Int>, of mesh: Mesh, pixelsPerUnit: Float, tileSize: Int, columns: Int) {
        self.tileSize = tileSize
        var rest = faces.filter(mesh.faces.indices.contains), pieces: [[Int: Outline]] = []
        guard !rest.isEmpty else { return }
        let table = EdgeTable(mesh), shapes = Dictionary(uniqueKeysWithValues: rest.map { ($0, Self.shape(of: $0, in: mesh, pixelsPerUnit)) })
        while let first = Self.first(of: rest, in: mesh) {
            let piece = Self.unfold(from: first, among: rest, mesh, table, shapes)
            rest.subtract(piece.keys)
            pieces.append(piece)
        }

        // Counted in whole tiles, so that everything that was on the grid of the sheet stays there.
        let tile = Double(tileSize)
        let boxes = pieces.map { piece in
            let corners = piece.values.joined(), low = corners.reduce(corners.first!, simd_min) / tile, high = corners.reduce(corners.first!, simd_max) / tile
            let start = SIMD2<Int>((low + 1e-3).rounded(.down))
            return (low: start, size: pointwiseMax(SIMD2<Int>((high - 1e-3).rounded(.up)) &- start, SIMD2(1, 1)))
        }
        var starts: [SIMD2<Int>] = [], next = SIMD2(0, 0), row = 0, whole = SIMD2(0, 0)
        for box in boxes {
            if next.x > 0, next.x + box.size.x > columns { (next, row) = (SIMD2(0, next.y + row), 0) }
            starts.append(next)
            whole = pointwiseMax(whole, next &+ box.size)
            next.x += box.size.x
            row = max(row, box.size.y)
        }
        (size, home) = (PixelSize(width: whole.x, height: whole.y), boxes[0].low)
        for index in pieces.indices {
            let way = SIMD2<Double>(starts[index] &- boxes[index].low) * tile
            for (face, outline) in pieces[index] { places[face] = outline.map { Self.settled($0 + way) } }
        }
    }

    /// The tile where the net begins on a sheet. The first one stays where it is, if everything else has room around it. Nil when the sheet is
    /// too small.
    func place(on sheet: PixelSize) -> PixelPoint? {
        let room = SIMD2(sheet.width / tileSize - size.width, sheet.height / tileSize - size.height)
        guard all(room .>= 0) else { return nil }
        let place = pointwiseMax(pointwiseMin(home, room), SIMD2(0, 0))
        return PixelPoint(x: place.x, y: place.y)
    }

    private func corner(at place: PixelPoint) -> SIMD2<Double> { SIMD2(Double(place.x * tileSize), Double(place.y * tileSize)) }

    /// Shows on every tile what is at its place now.
    func apply(to mesh: inout Mesh, at place: PixelPoint) {
        let start = corner(at: place)
        mesh.edit { _, faces in
            for (index, outline) in places { for corner in outline.indices { faces[index].setUV(SIMD2<Float>(outline[corner] + start), at: corner) } }
        }
    }

    /// Draws what the tiles of a mesh show at the places that they are going to have.
    func paint(_ mesh: Mesh, on image: inout PixelImage, at place: PixelPoint) {
        let old = image, width = image.width, columns = size.width * tileSize
        let area = PixelRect(x: place.x * tileSize, y: place.y * tileSize, width: columns, height: size.height * tileSize)
        var isDrawn = [Bool](repeating: false, count: columns * area.height)
        image.edit(in: area) { out in
            // Pixels at a slanted edge belong to the tile that has their middle. Where there is none, any tile that touches them will do.
            for reach in [1e-6, 0.75] {
                for index in places.keys.sorted() {
                    let face = mesh.faces[index], outline = places[index]!, shown = face.uvBounds
                    let first = SIMD2<Int>((shown.min + 0.001).rounded(.down)), last = pointwiseMax(SIMD2<Int>((shown.max - 0.001).rounded(.up)) &- 1, first)
                    for corners in face.triangles {
                        let numbers = [corners.0, corners.1, corners.2], triangle = numbers.map { outline[$0] }, source = numbers.map { SIMD2<Double>(face.uv(at: $0)) }
                        let sides = (triangle[1] - triangle[0], triangle[2] - triangle[0]), whole = cross(sides.0, sides.1).z
                        guard abs(whole) > 1e-9 else { continue }
                        let low = simd_max(triangle.reduce(triangle[0], simd_min) - reach, .zero), high = simd_min(triangle.reduce(triangle[0], simd_max) + reach, SIMD2(Double(columns), Double(area.height)))
                        for y in Int(low.y)..<max(Int(high.y.rounded(.up)), Int(low.y)) {
                            for x in Int(low.x)..<max(Int(high.x.rounded(.up)), Int(low.x)) where !isDrawn[y * columns + x] {
                                let point = SIMD2(Double(x) + 0.5, Double(y) + 0.5), way = point - triangle[0]
                                var share = SIMD3(0, cross(way, sides.1).z / whole, cross(sides.0, way).z / whole)
                                share.x = 1 - share.y - share.z
                                share = simd_max(share, .zero) / simd_max(share, .zero).sum()
                                guard simd_distance(triangle[0] * share.x + triangle[1] * share.y + triangle[2] * share.z, point) < reach else { continue }
                                let from = SIMD2<Int>((source[0] * share.x + source[1] * share.y + source[2] * share.z).rounded(.down)).clamped(lowerBound: first, upperBound: last)
                                isDrawn[y * columns + x] = true
                                guard old.contains(from.x, from.y) else { continue }
                                out[(area.y + y) * width + area.x + x] = old[from.x, from.y]
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Folding open

    /// What a tile shows. One that only shows a dot or a line gets the shape that it has in space.
    private static func shape(of index: Int, in mesh: Mesh, _ pixelsPerUnit: Float) -> Outline {
        let face = mesh.faces[index], shown = (0..<face.count).map { SIMD2<Double>(face.uv(at: $0)) }
        guard area(shown) < 0.5 else { return shown }
        let axes = Mesh.surfaceAxes(normal: mesh.normal(of: index)), points = mesh.positions(of: index).map { SIMD2(dot($0, axes.right), -dot($0, axes.up)) * pixelsPerUnit }
        let low = points.reduce(points[0], simd_min), start = shown.reduce(shown[0], simd_min).rounded(.down)
        return points.map { start + SIMD2<Double>($0 - low) }
    }

    private static func area(_ outline: Outline) -> Double { abs(outline.indices.reduce(0) { $0 + cross(outline[$1], outline[($1 + 1) % outline.count]).z }) / 2 }

    /// Where a net begins: at the front, because pictures stand upright there, and at its upper left tile.
    private static func first(of faces: Set<Int>, in mesh: Mesh) -> Int? {
        func rank(_ face: Int) -> (Float, Float, Float, Float, Int) {
            let normal = mesh.normal(of: face), center = mesh.center(of: face)
            return (abs(normal.y) < 0.7 ? 0 : 1, -(normal.z * 100).rounded(), -(center.y * 100).rounded(), (center.x * 100).rounded(), face)
        }
        return faces.map { (rank($0), $0) }.min { $0.0 < $1.0 }?.1
    }

    /// An edge that leads from a tile that lies there to its neighbor.
    private struct Way {
        var from: Int
        var corner: Int
        var to: Int
        var other: Int
    }

    /// Lays one tile after the other beside those that are there. Two tiles never cover the same place, so some may be left over.
    private static func unfold(from first: Int, among faces: Set<Int>, _ mesh: Mesh, _ table: EdgeTable, _ shapes: [Int: Outline]) -> [Int: Outline] {
        var places = [first: shapes[first]!], ways: [[Way]] = [[], [], []], next = [0, 0, 0], ground = Ground(around: shapes[first]!)
        func look(around face: Int) {
            let normal = mesh.normal(of: face)
            for (corner, edge) in mesh.faces[face].edges.enumerated() {
                for use in table.uses(of: edge) where use.face != face && faces.contains(use.face) && places[use.face] == nil {
                    let other = mesh.normal(of: use.face)
                    // Flat parts stay in one piece, then come the walls around a corner, and at last what is above and below them.
                    let rank = dot(normal, other) > 0.999 ? 0 : abs(normal.y) < 0.7 && abs(other.y) < 0.7 ? 1 : 2
                    ways[rank].append(Way(from: face, corner: corner, to: use.face, other: use.corner))
                }
            }
        }
        look(around: first)
        while let rank = ways.indices.first(where: { next[$0] < ways[$0].count }) {
            let way = ways[rank][next[rank]]
            next[rank] += 1
            guard places[way.to] == nil, let outline = lay(shapes[way.to]!, along: way, beside: places[way.from]!, mesh), ground.add(outline) else { continue }
            places[way.to] = outline
            look(around: way.to)
        }
        return places
    }

    /// Moves a tile until the common edge is at the same place, with the tile on the other side of it.
    private static func lay(_ shape: Outline, along way: Way, beside place: Outline, _ mesh: Mesh) -> Outline? {
        let start = place[way.corner], side = place[(way.corner + 1) % place.count] - start
        var from = way.other, to = (way.other + 1) % shape.count
        if mesh.faces[way.to][from] != mesh.faces[way.from][way.corner] { swap(&from, &to) }
        let edge = shape[to] - shape[from], length = dot(edge, edge)
        guard length > 1e-6, dot(side, side) > 1e-6 else { return nil }
        let turn = SIMD2(dot(edge, side), cross(edge, side).z) / length
        func laid(_ point: SIMD2<Double>, isMirrored: Bool) -> SIMD2<Double> {
            var offset = point - shape[from]
            if isMirrored { offset = edge * (2 * dot(offset, edge) / length) - offset }
            return start + SIMD2(offset.x * turn.x - offset.y * turn.y, offset.x * turn.y + offset.y * turn.x)
        }
        func beside(_ outline: Outline) -> Double { cross(side, outline.reduce(.zero, +) / Double(outline.count) - start).z }
        let own = beside(place), plain = shape.map { laid($0, isMirrored: false) }
        let result = (beside(plain) < 0) != (own < 0) ? plain : shape.map { laid($0, isMirrored: true) }
        return abs(own) > 1e-6 && abs(beside(result)) > 1e-6 ? result.map(settled) : nil
    }

    /// Takes away what counting has left behind, so that corners that meet are the same.
    private static func settled(_ place: SIMD2<Double>) -> SIMD2<Double> {
        let whole = place.rounded(.toNearestOrAwayFromZero), fine = (place * 1024).rounded(.toNearestOrAwayFromZero) / 1024
        return fine.replacing(with: whole, where: simd_abs(whole - place) .< 0.01)
    }

    /// Knows which places are taken.
    private struct Ground {
        private var outlines: [Outline] = []
        private var cells: [SIMD2<Int>: [Int]] = [:]
        private let size: Double

        init(around outline: Outline) {
            let low = outline.reduce(outline[0], simd_min), high = outline.reduce(outline[0], simd_max)
            size = max((high - low).max() * 2, 8)
            add(outline)
        }

        /// Returns false when something is already there. Common edges do not count.
        @discardableResult
        mutating func add(_ outline: Outline) -> Bool {
            let low = (outline.reduce(outline[0], simd_min) / size).rounded(.down), high = (outline.reduce(outline[0], simd_max) / size).rounded(.down)
            // A tile that is scaled this much is not worth laying anywhere.
            guard simd_reduce_max(high - low) < 64, simd_reduce_max(simd_abs(low)) < 1e6 else { return false }
            let keys = (Int(low.y)...Int(high.y)).flatMap { y in (Int(low.x)...Int(high.x)).map { SIMD2($0, y) } }
            guard !Set(keys.flatMap { cells[$0] ?? [] }).contains(where: { Self.overlap(outlines[$0], outline) }) else { return false }
            for key in keys { cells[key, default: []].append(outlines.count) }
            outlines.append(outline)
            return true
        }

        private static func overlap(_ a: Outline, _ b: Outline) -> Bool {
            for (one, other) in [(a, b), (b, a)] {
                for index in one.indices {
                    let side = one[(index + 1) % one.count] - one[index], length = simd_length(side)
                    guard length > 1e-6 else { continue }
                    let axis = SIMD2(-side.y, side.x) / length, first = one.map { dot($0, axis) }, second = other.map { dot($0, axis) }
                    if first.max()! < second.min()! + 0.05 || second.max()! < first.min()! + 0.05 { return false }
                }
            }
            return true
        }
    }
}
