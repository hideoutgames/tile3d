import Foundation
import simd

/// Where somebody stands who draws a thing.
nonisolated enum ViewSide: Int, CaseIterable, Identifiable, Sendable {
    case front, side, top

    var id: Int { rawValue }

    /// The direction that the picture shows nothing of.
    fileprivate var axis: Int { [2, 0, 1][rawValue] }
}

/// What a picture shows of a thing, without anything around it.
nonisolated struct ThingView: Equatable, Sendable {
    let sheet: UUID
    /// The part of the sheet that the thing fills.
    let area: PixelRect
    /// For every pixel of the area 0 when it is clear, and what `Sheet.solidParts` says otherwise.
    let parts: [UInt8]
    /// Set when front and back have to trade places. Without it, somebody seen from the side looks to the right, and from above down.
    var isTurned = false

    /// Nil when nothing is there. Without a mask, every solid pixel counts.
    init?(_ area: PixelRect, of sheet: Sheet, only mask: PixelMask? = nil) {
        let area = area.intersection(sheet.bounds), parts = area.isEmpty ? [] : sheet.solidParts(of: area, only: mask)
        let filled = parts.indices.filter { parts[$0] > 0 }.map { PixelPoint(x: area.x + $0 % area.width, y: area.y + $0 / area.width) }
        guard let first = filled.first else { return nil }
        let low = filled.reduce(first) { PixelPoint(x: min($0.x, $1.x), y: min($0.y, $1.y)) }, high = filled.reduce(first) { PixelPoint(x: max($0.x, $1.x), y: max($0.y, $1.y)) }
        let tight = PixelRect(from: low, to: high)
        (self.sheet, self.area) = (sheet.id, tight)
        self.parts = (tight.y..<tight.maxY).flatMap { y in parts[(y - area.y) * area.width + tight.x - area.x..<(y - area.y) * area.width + tight.maxX - area.x] }
    }

    /// How large it is in the world when it was drawn from a side, in pixels. In the direction that nobody sees, that is 0.
    fileprivate func extent(from side: ViewSide) -> SIMD3<Int> {
        switch side {
        case .front: SIMD3(area.width, area.height, 0)
        case .side: SIMD3(0, area.height, area.width)
        case .top: SIMD3(area.width, 0, area.height)
        }
    }
}

/// The body that pictures from several sides agree on. Every solid pixel goes straight through it, and only what is solid from all sides stays.
///
/// Its cells are as large as a pixel. They count to the right, down, and from the back to the front.
nonisolated struct CarvedBody: Sendable {
    let size: SIMD3<Int>
    private let views: [ViewSide: ThingView]
    /// Where the corner of each view is in the grid, in the directions that it shows.
    private let corners: [ViewSide: SIMD3<Int>]
    /// One bit for each cell. A row goes to the right and has `length` numbers.
    private var cells: [UInt64]
    private let length: Int

    /// Views of a different size meet in the middle and on the floor. Nil with less than two of them.
    init?(_ views: [ViewSide: ThingView]) {
        guard views.count > 1 else { return nil }
        let size = views.reduce(SIMD3<Int>()) { pointwiseMax($0, $1.value.extent(from: $1.key)) }
        (self.size, self.views, length) = (size, views, (size.x + 63) / 64)
        corners = Self.corners(of: views, in: size)
        cells = [UInt64](repeating: 0, count: length * size.y * size.z)

        func rows(_ side: ViewSide, _ count: Int, _ cell: (Int, Int) -> SIMD3<Int>) -> [[UInt64]] {
            (0..<count).map { row in
                var bits = [UInt64](repeating: 0, count: length)
                for x in 0..<size.x where views[side] == nil || part(side, at: cell(x, row)) > 0 { bits[x / 64] |= 1 << UInt64(x % 64) }
                return bits
            }
        }
        let front = rows(.front, size.y) { SIMD3($0, $1, 0) }, top = rows(.top, size.z) { SIMD3($0, 0, $1) }
        for z in 0..<size.z {
            for y in 0..<size.y where views[.side] == nil || part(.side, at: SIMD3(0, y, z)) > 0 {
                for word in 0..<length { cells[(z * size.y + y) * length + word] = front[y][word] & top[z][word] }
            }
        }
    }

    /// Something that was only seen from one side. The field knows how deep it is at every pixel.
    init(_ view: ThingView, from side: ViewSide, _ field: DepthField) {
        let (width, height, depth) = (view.area.width, view.area.height, field.depth)
        var size = view.extent(from: side)
        size[side.axis] = depth
        (self.size, views, length) = (size, [side: view], (size.x + 63) / 64)
        corners = Self.corners(of: views, in: size)
        cells = [UInt64](repeating: 0, count: length * size.y * size.z)
        for index in view.parts.indices where view.parts[index] > 0 {
            let (x, y) = (index % width, index / width), (column, row) = view.isTurned ? (width - 1 - x, height - 1 - y) : (x, y)
            for place in field.cells(atPixel: x, y) {
                // Toward whoever has drawn it: to the front, to the left and up.
                let cell = switch side {
                case .front: SIMD3(x, y, place)
                case .side: SIMD3(view.isTurned ? place : depth - 1 - place, y, column)
                case .top: SIMD3(column, depth - 1 - place, row)
                }
                cells[(cell.z * size.y + cell.y) * length + cell.x / 64] |= 1 << UInt64(cell.x % 64)
            }
        }
    }

    /// Every view stands on the floor, in the middle of the others.
    private static func corners(of views: [ViewSide: ThingView], in size: SIMD3<Int>) -> [ViewSide: SIMD3<Int>] {
        Dictionary(uniqueKeysWithValues: views.map { side, view in
            let gap = size &- view.extent(from: side)
            return (side, SIMD3(gap.x / 2, gap.y, gap.z / 2))
        })
    }

    var isEmpty: Bool { cells.allSatisfy { $0 == 0 } }
    var count: Int { cells.reduce(0) { $0 + $1.nonzeroBitCount } }

    // MARK: Views

    /// Where a point of the grid is on the sheet of a view.
    private func pixel(_ side: ViewSide, at point: SIMD3<Float>) -> SIMD2<Float> {
        let view = views[side]!, area = view.area, place = point - SIMD3<Float>(corners[side]!), width = Float(area.width), height = Float(area.height)
        let inside = switch side {
        case .front: SIMD2(place.x, place.y)
        case .side: SIMD2(view.isTurned ? width - place.z : place.z, place.y)
        case .top: view.isTurned ? SIMD2(width - place.x, height - place.z) : SIMD2(place.x, place.z)
        }
        return SIMD2(Float(area.x), Float(area.y)) + inside
    }

    private func part(_ side: ViewSide, at cell: SIMD3<Int>) -> UInt8 {
        let area = views[side]!.area, place = pixel(side, at: SIMD3<Float>(cell) + 0.5), x = Int(place.x.rounded(.down)) - area.x, y = Int(place.y.rounded(.down)) - area.y
        return x >= 0 && y >= 0 && x < area.width && y < area.height ? views[side]!.parts[y * area.width + x] : 0
    }

    /// The solid pixels of a view that the body does not have, because another view has nothing there.
    func missing(from side: ViewSide) -> PixelMask? {
        guard let view = views[side], let corner = corners[side] else { return nil }
        // What can be seen of the body from this side. A picture from the side sees whole rows.
        var seen = [UInt64](repeating: 0, count: length * max(size.y, size.z))
        if side != .side {
            for z in 0..<size.z {
                for y in 0..<size.y { for word in 0..<length { seen[(side == .front ? y : z) * length + word] |= cells[(z * size.y + y) * length + word] } }
            }
        }
        let (width, height) = (view.area.width, view.area.height)
        let bits = view.parts.indices.map { index -> Bool in
            guard view.parts[index] > 0 else { return false }
            let x = view.isTurned && side != .front ? width - 1 - index % width : index % width, y = view.isTurned && side == .top ? height - 1 - index / width : index / width
            if side == .side {
                let row = ((corner.z + x) * size.y + corner.y + y) * length
                return cells[row..<row + length].allSatisfy { $0 == 0 }
            }
            let place = corner.x + x, row = side == .front ? corner.y + y : corner.z + y
            return seen[row * length + place / 64] >> UInt64(place % 64) & 1 == 0
        }
        return PixelMask(view.area, bits: bits)
    }

    /// Where a view is, in the directions that it shows, counted in pixels from the middle of the body and from the floor.
    func place(of side: ViewSide) -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
        guard let view = views[side], let corner = corners[side] else { return nil }
        let extent = view.extent(from: side), low = SIMD3(corner.x - size.x / 2, size.y - corner.y - extent.y, corner.z - size.z / 2)
        return (SIMD3<Float>(low), SIMD3<Float>(low &+ extent))
    }

    // MARK: Surface

    /// What lies in one plane and looks the same way.
    private struct Layer {
        var side: BlockSide
        /// The place of its cells along the axis of the side.
        var index: Int
        var area: PixelRect
        /// For each cell in the area 0 when it has no surface here, or else the part of the picture that it shows.
        var parts: [UInt8]

        /// The axes that go to the right and down on it.
        var across: Int { side.axis == 0 ? 2 : 0 }
        var down: Int { side.axis == 1 ? 2 : 1 }
        /// On these, whoever looks at it sees left and right the other way around.
        var isMirrored: Bool { [.back, .right, .bottom].contains(side) }

        func point(_ column: Int, _ row: Int) -> SIMD3<Int> {
            var result = SIMD3<Int>()
            result[across] = area.x + column
            result[down] = area.y + row
            // Heights count down.
            result[side.axis] = side.isPositive != (side.axis == 1) ? index + 1 : index
            return result
        }
    }

    /// The view that a side shows, and whether it looks right at it. Without one, the side shows the pixels at its edge, like that of a sprite.
    private func view(of side: BlockSide) -> (side: ViewSide, isStraight: Bool) {
        let straight: ViewSide = [.side, .top, .front][side.axis]
        if views[straight] != nil { return (straight, true) }
        return (views.count == 1 ? views.keys.first! : side.axis == 2 ? .side : .front, false)
    }

    private var layers: [Layer] {
        var places = BlockSide.allCases.map { [[SIMD2<Int>]](repeating: [], count: size[$0.axis]) }
        let sides = Dictionary(uniqueKeysWithValues: BlockSide.allCases.enumerated().map { ($1, $0) })
        let (right, left, top, bottom, front, back) = (sides[.right]!, sides[.left]!, sides[.top]!, sides[.bottom]!, sides[.front]!, sides[.back]!)
        for z in 0..<size.z {
            for y in 0..<size.y {
                let row = (z * size.y + y) * length
                func others(_ y: Int, _ z: Int, _ word: Int) -> UInt64 { y >= 0 && z >= 0 && y < size.y && z < size.z ? cells[(z * size.y + y) * length + word] : 0 }
                for word in 0..<length where cells[row + word] != 0 {
                    let bits = cells[row + word]
                    func add(_ open: UInt64, _ side: Int, _ place: (Int) -> (layer: Int, place: SIMD2<Int>)) {
                        var open = open
                        while open != 0 {
                            let (layer, place) = place(word * 64 + open.trailingZeroBitCount)
                            places[side][layer].append(place)
                            open &= open - 1
                        }
                    }
                    add(bits & ~(bits >> 1 | (word + 1 < length ? cells[row + word + 1] << 63 : 0)), right) { ($0, SIMD2(z, y)) }
                    add(bits & ~(bits << 1 | (word > 0 ? cells[row + word - 1] >> 63 : 0)), left) { ($0, SIMD2(z, y)) }
                    add(bits & ~others(y - 1, z, word), top) { (y, SIMD2($0, z)) }
                    add(bits & ~others(y + 1, z, word), bottom) { (y, SIMD2($0, z)) }
                    add(bits & ~others(y, z + 1, word), front) { (z, SIMD2($0, y)) }
                    add(bits & ~others(y, z - 1, word), back) { (z, SIMD2($0, y)) }
                }
            }
        }
        return BlockSide.allCases.enumerated().flatMap { number, side in
            places[number].enumerated().compactMap { index, cells -> Layer? in
                guard let first = cells.first else { return nil }
                let low = cells.reduce(first, pointwiseMin), high = cells.reduce(first, pointwiseMax)
                let area = PixelRect(from: PixelPoint(x: low.x, y: low.y), to: PixelPoint(x: high.x, y: high.y)), view = view(of: side).side
                var layer = Layer(side: side, index: index, area: area, parts: [UInt8](repeating: 0, count: area.width * area.height))
                for cell in cells {
                    var place = SIMD3<Int>()
                    (place[layer.across], place[layer.down], place[side.axis]) = (cell.x, cell.y, index)
                    layer.parts[(cell.y - area.y) * area.width + cell.x - area.x] = part(view, at: place)
                }
                return layer
            }
        }
    }

    /// How far a corner of the grid moves, so that a view has no stairs left.
    private func move(at point: SIMD3<Int>, for side: ViewSide, _ outline: SoftOutline) -> SIMD3<Float> {
        let view = views[side]!, place = pixel(side, at: SIMD3<Float>(point)) - SIMD2(Float(view.area.x), Float(view.area.y)), column = Int(place.x), row = Int(place.y), crossing = row * (view.area.width + 1) + column
        // Two bodies that touch along an edge stay two.
        guard column >= 0, row >= 0, column <= view.area.width, row <= view.area.height, outline.others[crossing] == nil else { return .zero }
        let move = outline.moves[crossing], turn: Float = view.isTurned ? -1 : 1
        return switch side {
        case .front: SIMD3(move.x, move.y, 0)
        case .side: SIMD3(0, move.y, move.x * turn)
        case .top: SIMD3(move.x * turn, 0, move.y * turn)
        }
    }

    /// The surface in few large pieces, around the middle of the world and with the lowest row on the floor. Every side shows the view that looks at it.
    /// When it is smooth, there are slopes where the outline of a view has stairs.
    func mesh(pixelsPerUnit: Int, isSmooth: Bool = false) -> Mesh {
        let outlines = isSmooth ? views.mapValues { SoftOutline($0.parts.map { $0 > 0 }, width: $0.area.width) } : [:]
        func wish(_ point: SIMD3<Int>) -> SIMD3<Float> {
            ViewSide.allCases.reduce(into: SIMD3<Float>.zero) { result, side in
                guard let outline = outlines[side] else { return }
                let move = self.move(at: point, for: side, outline)
                result.replace(with: move, where: simd_abs(move) .> simd_abs(result))
            }
        }
        func move(_ point: SIMD3<Int>) -> SIMD3<Float> {
            var move = wish(point)
            for axis in 0..<3 where move[axis] != 0 {
                // Two views know nothing of each other, and must not leave nothing between two corners.
                var next = point
                next[axis] += move[axis] > 0 ? 1 : -1
                let other = wish(next)[axis], sum = abs(move[axis]) + abs(other)
                if other * move[axis] < 0, sum > 0.75 { move[axis] *= 0.75 / sum }
            }
            return move
        }
        /// The view that a cell of a side shows. A slope can be seen from the front or from the side, and shows what is there.
        func shown(on layer: Layer, column: Int, row: Int) -> (side: ViewSide, isStraight: Bool) {
            guard let front = outlines[.front], let side = outlines[.side], layer.side == .bottom || layer.side == .top && views[.top] == nil else { return view(of: layer.side) }
            let corners = [layer.point(column, row), layer.point(column + 1, row), layer.point(column, row + 1), layer.point(column + 1, row + 1)]
            let isSeenFromFront = corners.contains { self.move(at: $0, for: .side, side) != .zero }, isSeenFromSide = corners.contains { self.move(at: $0, for: .front, front) != .zero }
            return isSeenFromFront || isSeenFromSide ? (isSeenFromFront ? .front : .side, false) : view(of: layer.side)
        }
        var layers = layers
        if isSmooth {
            for index in layers.indices {
                let layer = layers[index], columns = layer.area.width
                let kinds = layer.parts.indices.map { layer.parts[$0] > 0 ? Int(layer.parts[$0]) + 256 * shown(on: layer, column: $0 % columns, row: $0 / columns).side.rawValue : 0 }
                layers[index].parts = Silhouette.joining(kinds, columns: columns) { crossing in
                    let point = layer.point(crossing % (columns + 1), crossing / (columns + 1))
                    return SIMD3<Float>(point) + move(point)
                }
            }
        }
        // A corner of one side has to be a corner of all others that meet there, or an engine may show a gap.
        let turns = layers.map { Silhouette.turns(of: $0.parts, columns: $0.area.width) }
        var known = [Bool](repeating: false, count: (size.x + 1) * (size.y + 1) * (size.z + 1))
        func number(_ point: SIMD3<Int>) -> Int { (point.z * (size.y + 1) + point.y) * (size.x + 1) + point.x }
        for (layer, turns) in zip(layers, turns) { for turn in turns { known[number(layer.point(turn % (layer.area.width + 1), turn / (layer.area.width + 1)))] = true } }

        var numbers: [SIMD3<Int>: Int] = [:], points: [SIMD3<Int>] = [], faces: [Face] = [], sides: [BlockSide] = []
        for layer in layers {
            let columns = layer.area.width, axis = layer.side.axis
            let shape = Silhouette(parts: layer.parts, x: (0...columns).map(Float.init), y: (0...layer.area.height).map(Float.init)) {
                known[number(layer.point($0 % (columns + 1), $0 / (columns + 1)))]
            }
            let places = shape.points.map { layer.point(Int($0.x), Int($0.y)) }
            for piece in shape.pieces {
                let (view, isStraight) = isSmooth ? shown(on: layer, column: Int(piece.map { shape.points[$0].x }.min()!), row: Int(piece.map { shape.points[$0].y }.min()!)) : view(of: layer.side)
                let depths = piece.map { Float(places[$0][view.axis]) }, low = depths.min()!, high = depths.max()!
                var face = Face(piece.map { corner in
                    var place = SIMD3<Float>(places[corner])
                    if !isStraight { place[axis] = Float(layer.index) + (place[view.axis] - low) / (high - low) }
                    if numbers[places[corner]] == nil {
                        numbers[places[corner]] = points.count
                        points.append(places[corner])
                    }
                    return FaceCorner(vertex: numbers[places[corner]]!, uv: pixel(view, at: place), tint: .white)
                }, sheet: views[view]!.sheet)
                if layer.isMirrored { face.reverse() }
                faces.append(face)
                sides.append(layer.side)
            }
        }
        let middle = SIMD3(size.x / 2, size.y, size.z / 2), positions = points.map { SIMD3(Float($0.x - middle.x), Float(middle.y - $0.y), Float($0.z - middle.z)) }, scale = 1 / Float(pixelsPerUnit)
        var mesh = Mesh(separating: faces, looking: sides.map(\.direction), at: positions, scale: scale)
        guard isSmooth else { return mesh }
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            let place = SIMD3<Int>((vertex.position / scale).rounded(.toNearestOrAwayFromZero)), move = move(SIMD3(place.x + middle.x, middle.y - place.y, place.z + middle.z))
            vertex.position += SIMD3(move.x, -move.y, move.z) * scale
        }
        mesh.divideFromTheMiddle()
        return mesh
    }
}

private nonisolated extension Mesh {
    /// A closed surface out of tiles that only know the places of their corners, and along which axis they look. Where two bodies touch along an
    /// edge, each gets points of its own, because no more than two sides may ever meet at an edge.
    init(separating faces: [Face], looking normals: [SIMD3<Float>], at places: [SIMD3<Float>], scale: Float) {
        // Corners of tiles that go on with each other around a point, one after the other, have the same number in the end.
        var fans = Array(0..<faces.count * 4), sides: [Edge: [Int]] = [:]
        func root(_ index: Int) -> Int {
            var index = index
            while fans[index] != index {
                fans[index] = fans[fans[index]]
                index = fans[index]
            }
            return index
        }
        for (index, face) in faces.enumerated() { for corner in 0..<face.count { sides[Edge(face[corner], face[(corner + 1) % face.count]), default: []].append(index * 4 + corner) } }
        /// The cell behind a side, times two. Tiles that belong together go along it in opposite directions, so it is the one at the end that both agree on.
        func cell(_ side: Int) -> SIMD3<Float> {
            let face = faces[side / 4], normal = normals[side / 4], start = places[face[side % 4]], end = places[face[(side % 4 + 1) % face.count]], way = simd_normalize(end - start)
            return (simd_min(start, end) * 2 + simd_abs(way) + cross(normal, way) - normal).rounded(.toNearestOrAwayFromZero)
        }
        for uses in sides.values {
            for (number, first) in uses.enumerated() {
                for second in uses[(number + 1)...] where uses.count == 2 || cell(first) == cell(second) {
                    let (a, b) = (faces[first / 4], faces[second / 4])
                    fans[root(first)] = root(second / 4 * 4 + (second % 4 + 1) % b.count)
                    fans[root(first / 4 * 4 + (first % 4 + 1) % a.count)] = root(second)
                }
            }
        }
        var vertices: [Vertex] = [], numbers: [Int: Int] = [:]
        let separated = faces.enumerated().map { index, face in
            var face = face
            for corner in 0..<face.count {
                let fan = root(index * 4 + corner)
                if numbers[fan] == nil {
                    numbers[fan] = vertices.count
                    vertices.append(Vertex(position: places[face[corner]] * scale))
                }
                face[corner] = numbers[fan]!
            }
            return face
        }
        self.init(vertices: vertices, faces: separated)
    }
}
