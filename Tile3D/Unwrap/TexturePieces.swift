import Foundation
import simd

/// A face the way it lies on a texture of its own: upright, and with as many pixels as it needs.
///
/// Whoever looks at a model should not see any difference after it was unwrapped. So the pixels go on running the way they did before, and a
/// picture keeps all of its rows and columns wherever that comes close to the right number of pixels.
nonisolated struct FlatFace {
    /// The corners in pixels, with y pointing down. Only their distances matter, and where they are between two pixels.
    var outline: [SIMD2<Double>]
    /// Whether the picture would lose a row or a column if any corner moved.
    var isExact = false
    /// Whether one of its sides runs along the pixels. Turned by a few degrees, such a side would have stairs.
    var isAligned = false
    var normal: SIMD3<Float>
    var isSmooth = false

    /// How far the number of pixels may be from the right one before a face gets others. In between, one pixel of a tile stays one pixel, also
    /// on a slope.
    static let least: Float = 0.69, most: Float = 1.45

    /// `density` is how many pixels a unit in space should get. Plain faces have a single color, so nothing can get lost on them. `keepsPixels` is for
    /// faces that have more than that, and should never lose any.
    init(_ index: Int, of mesh: Mesh, density: Float, isPlain: Bool, keepsPixels: Bool = false) {
        let face = mesh.faces[index], count = face.count, points = mesh.positions(of: index), axes = Mesh.surfaceAxes(normal: mesh.normal(of: index))
        (normal, isSmooth) = (mesh.normal(of: index), face.isSmooth)
        guard normal != .zero else {
            // Nobody can see it, but it gets a place like all others.
            outline = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)].prefix(count).map { $0 }
            return
        }
        let rows = Rows(face, points)
        var right = axes.right, across = density, down = density
        var fixed: (x: (Int) -> Double, y: (Int) -> Double)?
        if let rows, !rows.isLeaning, !isPlain || rows.run(along: points) {
            // Of the four ways in which the pixels run, the one that is closest to what people would call right.
            let ways = [(rows.right, 0, Float(1)), (-rows.right, 0, -1), (rows.down, 1, 1), (-rows.down, 1, -1)]
            let best = ways.max { dot(normalize($0.0), axes.right) < dot(normalize($1.0), axes.right) }!
            right = normalize(best.0)
            let up = cross(normal, right), other = best.1 == 0 ? rows.down : rows.right, isUpward = dot(other, up) > 0
            if !isPlain {
                let (x, y) = (Self.wholeSteps(1 / simd_length(best.0), density, keepsPixels), Self.wholeSteps(1 / simd_length(other), density, keepsPixels))
                if let x { across = x.density }
                if let y { down = y.density }
                isExact = x != nil && y != nil
                if let x, let y {
                    let (a, b) = (best.1, 1 - best.1), signs = (Double(best.2) * Double(x.steps), (isUpward ? -1 : 1) * Double(y.steps))
                    fixed = ({ Double(face.uv(at: $0)[a]) * signs.0 }, { Double(face.uv(at: $0)[b]) * signs.1 })
                }
            }
        } else if let side = Self.squareSide(points, closestTo: axes.right, normal) {
            right = side
        }
        let up = cross(normal, right)
        // A picture that leans gets new pixels in any case, but no fewer than it had.
        if keepsPixels, !isPlain, let rows, rows.isLeaning { (across, down) = (max(density, rows.pixels(along: right)), max(density, rows.pixels(along: up))) }
        outline = (0..<count).map { corner in
            if let fixed { return SIMD2(fixed.x(corner), fixed.y(corner)) }
            let way = points[corner] - points[0]
            return SIMD2(Double(dot(way, right) * across), Double(-dot(way, up) * down))
        }
        isAligned = (0..<count).contains { corner in
            let side = outline[(corner + 1) % count] - outline[corner]
            return simd_length(side) > 1 && min(abs(side.x), abs(side.y)) < 0.035 * simd_length(side)
        }
    }

    /// In pixels.
    var area: Double {
        abs(outline.indices.reduce(0) { sum, index in
            let a = outline[index], b = outline[(index + 1) % outline.count]
            return sum + a.x * b.y - a.y * b.x
        }) / 2
    }

    /// Whether it would look the same at some place on a texture.
    func canLie(at place: [SIMD2<Double>]) -> Bool {
        guard place.count == outline.count else { return false }
        let shift = (place.reduce(.zero, +) - outline.reduce(.zero, +)) / Double(place.count)
        // Without a picture, the corners go to whole pixels.
        guard zip(outline, place).allSatisfy({ simd_distance($0 + shift, $1) < (isExact ? 0.05 : 0.75) }) else { return false }
        return !isExact || simd_reduce_max(simd_abs(shift - shift.rounded(.toNearestOrAwayFromZero))) < 0.05
    }

    /// How large a whole number of pixels for each one of a picture is, if that is close enough to the right size.
    private static func wholeSteps(_ own: Float, _ density: Float, _ keepsPixels: Bool) -> (density: Float, steps: Int)? {
        guard own > 0, own.isFinite else { return nil }
        if keepsPixels, own > density { return (own, 1) }
        let steps = (1...16).min { abs(log2(own * Float($0) / density)) < abs(log2(own * Float($1) / density)) - 1e-3 }!, share = own * Float(steps) / density
        return share >= least && share <= most ? (own * Float(steps), steps) : nil
    }

    /// The direction of the side that is closest to another one, for faces with right angles.
    private static func squareSide(_ points: [SIMD3<Float>], closestTo right: SIMD3<Float>, _ normal: SIMD3<Float>) -> SIMD3<Float>? {
        for corner in points.indices {
            let next = (points[(corner + 1) % points.count] - points[corner]).normalizedOrZero, last = (points[(corner + points.count - 1) % points.count] - points[corner]).normalizedOrZero
            guard next != .zero, last != .zero, abs(dot(next, last)) < 0.03 else { continue }
            let side = (next - normal * dot(next, normal)).normalizedOrZero, other = cross(normal, side)
            return [side, -side, other, -other].max { dot($0, right) < dot($1, right) }
        }
        return nil
    }
}

/// Which way the pixels of a sheet run on a face, and how large they are there. Nil for a face that shows no more than a line.
private nonisolated struct Rows {
    /// One pixel to the right and one down on the sheet, in space.
    var right: SIMD3<Float>
    var down: SIMD3<Float>
    /// Whether the pixels are no rectangles, or not the same ones everywhere.
    var isLeaning = false

    init?(_ face: Face, _ points: [SIMD3<Float>]) {
        let count = face.count
        // How much a corner tells. When three of them are in a line, such as beside a cut, the one in the middle says nothing at all.
        let shares = (0..<count).map { corner in
            let next = (corner + 1) % count, last = (corner + count - 1) % count, a = face.uv(at: next) - face.uv(at: corner), b = face.uv(at: last) - face.uv(at: corner)
            return abs(a.x * b.y - a.y * b.x) * simd_length(cross(points[next] - points[corner], points[last] - points[corner]))
        }
        let most = shares.max() ?? 0, start = shares.firstIndex { $0 >= most / 2 } ?? 0, next = (start + 1) % count, last = (start + count - 1) % count
        let a = face.uv(at: next) - face.uv(at: start), b = face.uv(at: last) - face.uv(at: start), size = a.x * b.y - a.y * b.x
        let (across, along) = (points[next] - points[start], points[last] - points[start])
        guard abs(size) > 1e-3 else { return nil }
        (right, down) = ((across * b.y - along * a.y) / size, (along * a.x - across * b.x) / size)
        let lengths = simd_length(right) * simd_length(down)
        guard lengths > 1e-12 else { return nil }
        isLeaning = abs(dot(right, down)) > 0.05 * lengths
        if count == 4 {
            let other = (start + 2) % 4, way = face.uv(at: other) - face.uv(at: start), place = points[start] + right * way.x + down * way.y
            if simd_distance(place, points[other]) > 0.03 * simd_distance(points[start], points[other]) { isLeaning = true }
        }
    }

    /// How many pixels there are along a unit in some direction.
    func pixels(along way: SIMD3<Float>) -> Float {
        let (a, b, c) = (dot(right, right), dot(right, down), dot(down, down)), size = a * c - b * b
        guard size > 1e-18 else { return 0 }
        let (x, y) = (dot(way, right), dot(way, down))
        return simd_length(SIMD2(x * c - y * b, y * a - x * b)) / size
    }

    /// Whether they follow one of the sides.
    func run(along points: [SIMD3<Float>]) -> Bool {
        let way = normalize(right)
        return points.indices.contains { corner in
            let side = (points[(corner + 1) % points.count] - points[corner]).normalizedOrZero, share = abs(dot(side, way))
            return side != .zero && (share > 0.999 || share < 0.035)
        }
    }
}

/// Faces that lie side by side on a texture, because they do so on the model.
nonisolated struct TexturePiece {
    /// Their numbers in the mesh.
    var faces: [Int] = []
    /// Where the corners of each one are, in pixels from the upper left corner of the piece.
    var outlines: [[SIMD2<Double>]] = []
    /// In pixels, rounded up.
    var size = SIMD2(0, 0)
}

/// Divides faces into pieces that lie flat without being bent, stretched or turned on their side.
///
/// Everything flat comes together first. Such a side is never cut, unless it is longer than the texture is wide. A piece begins with the side at
/// the front and goes from one to the next, for as long as everything in it still stands upright. Where a picture can go on around a corner of the
/// model, it does. A box folds open like one of paper then, and something round falls into upright stripes.
nonisolated struct TexturePieces {
    private(set) var pieces: [TexturePiece] = []

    private let mesh: Mesh
    private let flat: [Int: FlatFace]
    private let longest: Double
    /// About as large as a face, so that not many of them are in one cell.
    private let cell: Double
    private var ways: [Int: [Way]] = [:]
    /// Everything flat, and which of these sides a face belongs to.
    private var sides: [Layout] = []
    private var homes: [Int: Int] = [:]

    /// How far things may be turned that have no side along the pixels, such as the triangles of a rock. The others have to be exact.
    private static let widestTurn = 35 * Double.pi / 180, smallestTurn = 3 * Double.pi / 180

    /// No piece gets longer than `longest`, so that all of them fit on a texture that is about as wide as it is high.
    init(_ flat: [Int: FlatFace], of mesh: Mesh, longest: Double) {
        (self.mesh, self.flat, self.longest) = (mesh, flat, longest)
        cell = max((flat.values.reduce(0) { $0 + $1.area } / Double(max(flat.count, 1))).squareRoot() * 1.5, 8)
        let table = EdgeTable(mesh)
        for face in flat.keys { ways[face] = ways(from: face, table) }
        for (_, face) in flat.keys.map({ (rank: rank(of: $0), face: $0) }).sorted(by: { $0.rank < $1.rank }) where homes[face] == nil {
            let side = side(around: face)
            for face in side.order { homes[face] = sides.count }
            sides.append(side)
        }
        putLargeOnesLast()
        var rest = Set(sides.indices)
        for side in sides.indices where rest.contains(side) {
            let piece = grow(from: side, in: &rest)
            pieces.append(piece)
        }
    }

    /// What people see first comes first: the front, and its upper left corner.
    private func rank(of face: Int) -> (Float, Float, Float, Float, Int) {
        let normal = flat[face]!.normal, center = mesh.center(of: face)
        return (abs(normal.y) < 0.7 ? 0 : 1, -(normal.z * 100).rounded(), -(center.y * 100).rounded(), (center.x * 100).rounded(), face)
    }

    /// An edge that leads from a face that lies there to its neighbor.
    private struct Way {
        var from: Int
        var corner: Int
        var to: Int
        var other: Int
        /// Flat parts come first, then gentle bends, then the walls around a corner, and at last what is above and below them.
        var rank: Int
    }

    private func ways(from face: Int, _ table: EdgeTable) -> [Way] {
        let own = flat[face]!
        return mesh.faces[face].edges.enumerated().flatMap { corner, edge in
            table.uses(of: edge).compactMap { use in
                guard use.face != face, let other = flat[use.face], case let bend = dot(own.normal, other.normal) else { return nil }
                let rank = bend > 0.999 ? 0 : bend > 0.76 || own.isSmooth && other.isSmooth ? 1 : abs(own.normal.y) < 0.7 && abs(other.normal.y) < 0.7 ? 2 : 3
                return Way(from: face, corner: corner, to: use.face, other: use.corner, rank: rank)
            }
        }
    }

    /// A large side that has only little in common with a small one would take the room of everything else around that. The wall beside some stairs
    /// has to wait until all of the steps are there.
    private mutating func putLargeOnesLast() {
        struct Pair: Hashable {
            var from: Int
            var to: Int
        }
        func edge(_ way: Way) -> SIMD2<Double> {
            let outline = sides[homes[way.to]!].places[way.to]!.outline
            return outline[(way.other + 1) % outline.count] - outline[way.other]
        }
        var common: [Pair: Double] = [:]
        for way in ways.values.joined() where homes[way.from] != homes[way.to] { common[Pair(from: homes[way.from]!, to: homes[way.to]!), default: 0] += simd_length(edge(way)) }
        for face in ways.keys {
            for (index, way) in ways[face]!.enumerated() where homes[way.from] != homes[way.to] {
                let edge = edge(way), length = simd_length(edge), side = sides[homes[way.to]!], size = side.high - side.low
                guard length > 1e-6 else { continue }
                // How long the side is in the direction of the edge.
                if common[Pair(from: homes[way.from]!, to: homes[way.to]!)]! < 0.5 * dot(simd_abs(edge) / length, size) { ways[face]![index].rank = 4 }
            }
        }
    }

    private struct Placed {
        var outline: [SIMD2<Double>]
        var turn: Double
    }

    /// Faces beside each other, and the room that they take up together.
    private struct Layout {
        private(set) var order: [Int] = []
        private(set) var places: [Int: Placed] = [:]
        private(set) var low = SIMD2<Double>(repeating: .infinity), high = SIMD2<Double>(repeating: -.infinity)
        private var ground: OutlineGrid

        init(cell: Double) { ground = OutlineGrid(cell: cell, slack: 0.1) }

        mutating func add(_ face: Int, _ place: Placed) {
            places[face] = place
            order.append(face)
            ground.add(place.outline, number: face)
            for corner in place.outline { (low, high) = (simd_min(low, corner), simd_max(high, corner)) }
        }

        /// Whether one more face has room there.
        func fits(_ outline: [SIMD2<Double>], longest: Double) -> Bool {
            let reach = outline.reduce((low, high)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
            return simd_reduce_max(reach.1 - reach.0) <= longest && !ground.isTaken(outline)
        }
    }

    /// Everything around a face that is as flat as itself.
    private func side(around first: Int) -> Layout {
        var side = Layout(cell: cell), next = 0
        side.add(first, Placed(outline: flat[first]!.outline, turn: 0))
        while next < side.order.count {
            for way in ways[side.order[next]]! where way.rank == 0 && homes[way.to] == nil && side.places[way.to] == nil {
                if let place = lay(along: way, beside: side.places[way.from]!), side.fits(place.outline, longest: longest) { side.add(way.to, place) }
            }
            next += 1
        }
        return side
    }

    private func grow(from first: Int, in rest: inout Set<Int>) -> TexturePiece {
        struct Try: Hashable {
            var side: Int
            var shift: SIMD2<Int>
        }
        var piece = Layout(cell: cell), waiting = [[Way]](repeating: [], count: 5), next = [Int](repeating: 0, count: 5), tries: Set<Try> = []
        func add(_ side: Int, _ faces: [(face: Int, place: Placed)]) {
            rest.remove(side)
            for (face, place) in faces {
                piece.add(face, place)
                for way in ways[face]! where rest.contains(homes[way.to]!) { waiting[way.rank].append(way) }
            }
        }
        add(first, sides[first].order.map { ($0, sides[first].places[$0]!) })
        while let rank = waiting.indices.first(where: { next[$0] < waiting[$0].count }) {
            let way = waiting[rank][next[rank]], side = homes[way.to]!
            next[rank] += 1
            guard rest.contains(side), let start = lay(along: way, beside: piece.places[way.from]!) else { continue }
            // All edges along a straight line lead to the same place.
            let shift = ((start.outline[0] - sides[side].places[way.to]!.outline[0]) * 4).rounded(.toNearestOrAwayFromZero)
            guard tries.insert(Try(side: side, shift: SIMD2<Int>(shift))).inserted, let faces = lay(side, from: way.to, start, beside: piece) else { continue }
            add(side, faces)
        }
        return finished(piece.order, piece.places)
    }

    /// Lays a whole side, beginning with a face that has found its place. Nil when some of it has no room, because then it needs a piece of its own.
    private func lay(_ number: Int, from first: Int, _ start: Placed, beside piece: Layout) -> [(face: Int, place: Placed)]? {
        let side = sides[number], old = side.places[first]!
        if abs(start.turn - old.turn) < 1e-9 {
            // It only moves, so this is how far it is going to reach.
            let shift = start.outline[0] - old.outline[0]
            guard simd_reduce_max(simd_max(piece.high, side.high + shift) - simd_min(piece.low, side.low + shift)) <= longest + 1 else { return nil }
        }
        var faces = [(face: first, place: start)], places = [first: start], next = 0, low = piece.low, high = piece.high
        while next < faces.count {
            let (face, place) = faces[next]
            next += 1
            for corner in place.outline { (low, high) = (simd_min(low, corner), simd_max(high, corner)) }
            guard simd_reduce_max(high - low) <= longest, piece.fits(place.outline, longest: longest) else { return nil }
            for way in ways[face]! where way.rank == 0 && homes[way.to] == number && places[way.to] == nil {
                guard let other = lay(along: way, beside: place) else { continue }
                places[way.to] = other
                faces.append((way.to, other))
            }
        }
        return faces.count == side.order.count ? faces : nil
    }

    /// Moves a face until the common edge is at the same place, with the face on the other side of it. Nil when it would be turned too far, or when
    /// the edge has another length there.
    private func lay(along way: Way, beside from: Placed) -> Placed? {
        let own = flat[way.from]!, next = flat[way.to]!, count = next.outline.count
        let start = from.outline[way.corner], side = from.outline[(way.corner + 1) % from.outline.count] - start
        var (a, b) = (way.other, (way.other + 1) % count)
        if mesh.faces[way.to][a] != mesh.faces[way.from][way.corner] { swap(&a, &b) }
        let edge = next.outline[b] - next.outline[a], length = simd_length(edge), wanted = simd_length(side)
        guard length > 1e-6, wanted > 1e-6 else { return nil }
        // A picture that is exact moves as a whole, and by nothing else.
        let slack = own.isExact || next.isExact ? 0.05 : min(0.6, max(length, wanted) * 0.12)
        guard abs(length - wanted) <= slack else { return nil }
        var turn = atan2(edge.x * side.y - edge.y * side.x, dot(edge, side))
        let isStrict = own.isAligned || next.isAligned || own.isExact || next.isExact
        guard abs(turn) <= (isStrict ? Self.smallestTurn : Self.widestTurn) else { return nil }
        if isStrict {
            if next.isExact {
                // Moved by a part of a pixel, the picture would begin and end somewhere else.
                let shift = start - next.outline[a], rest = simd_abs(shift - shift.rounded(.toNearestOrAwayFromZero))
                guard simd_distance(edge, side) < 0.1, simd_reduce_max(rest) < 0.05 else { return nil }
            }
            turn = 0
        }
        let (sine, cosine) = (sin(turn), cos(turn))
        var outline = next.outline.map { point in
            let offset = point - next.outline[a]
            return start + SIMD2(offset.x * cosine - offset.y * sine, offset.x * sine + offset.y * cosine)
        }
        // Both faces have to be on their own side of the edge.
        func beside(_ outline: [SIMD2<Double>]) -> Double {
            let middle = outline.reduce(.zero, +) / Double(outline.count) - start
            return side.x * middle.y - side.y * middle.x
        }
        guard beside(outline) * beside(from.outline) < 0 else { return nil }
        if !next.isExact { (outline[a], outline[b]) = (start, start + side) }
        return Placed(outline: outline, turn: turn)
    }

    // MARK: Whole pixels

    /// Lets the corners go to whole pixels, wherever no picture is in the way.
    private func finished(_ order: [Int], _ placed: [Int: Placed]) -> TexturePiece {
        // Corners that lie on each other move together.
        struct Key: Hashable {
            var point: Int
            var place: SIMD2<Int>
        }
        var nodes: [Key: Int] = [:], places: [SIMD2<Double>] = [], corners: [[Int]] = []
        for face in order {
            corners.append(placed[face]!.outline.enumerated().map { corner, place in
                let point = mesh.faces[face][corner], near = SIMD2<Int>((place * 2).rounded(.toNearestOrAwayFromZero))
                for y in -1...1 { for x in -1...1 { if let known = nodes[Key(point: point, place: near &+ SIMD2(x, y))], simd_distance(places[known], place) < 0.3 { return known } } }
                nodes[Key(point: point, place: near)] = places.count
                places.append(place)
                return places.count - 1
            })
        }
        let isFree = !order.contains { flat[$0]!.isExact }
        var best = places.map { place in
            // Only takes away what counting has left behind.
            let whole = place.rounded(.toNearestOrAwayFromZero), fine = (place * 256).rounded(.toNearestOrAwayFromZero) / 256
            return fine.replacing(with: whole, where: simd_abs(whole - place) .< 0.03)
        }
        if isFree {
            let start = places[corners[0].min { (places[$0].x + places[$0].y) < (places[$1].x + places[$1].y) }!]
            let choices = [places.map { ($0 - start).rounded(.toNearestOrAwayFromZero) }, Self.stepped(places)].filter { isSound($0, places, corners) }
            if let choice = choices.min(by: { strain($0, places, corners) < strain($1, places, corners) - 1e-6 }) { best = choice }
        }
        let low = best.reduce(best[0], simd_min).rounded(.down), high = best.reduce(best[0], simd_max)
        return TexturePiece(faces: order, outlines: corners.map { $0.map { best[$0] - low } }, size: SIMD2<Int>((high - low - 1e-3).rounded(.up)))
    }

    /// Goes from one row and column of corners to the next in whole steps. All sides of a column get the same width that way, instead of some with a
    /// pixel more.
    private static func stepped(_ places: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var result = places
        for axis in 0..<2 {
            let order = places.indices.sorted { places[$0][axis] < places[$1][axis] }
            var last = places[order[0]][axis], place = 0.0
            for index in order {
                let step = places[index][axis] - last
                // Rows that are this close are the same one.
                if step > 0.2 {
                    place += max(step.rounded(.toNearestOrAwayFromZero), 1)
                    last = places[index][axis]
                }
                result[index][axis] = place
            }
        }
        return result
    }

    private static func area(_ corners: [Int], _ places: [SIMD2<Double>]) -> Double {
        corners.indices.reduce(0) { sum, index in
            let a = places[corners[index]], b = places[corners[(index + 1) % corners.count]]
            return sum + a.x * b.y - a.y * b.x
        } / 2
    }

    /// Whether every face still shows about as much as before, and none has turned over.
    private func isSound(_ places: [SIMD2<Double>], _ old: [SIMD2<Double>], _ corners: [[Int]]) -> Bool {
        corners.allSatisfy { corners in
            let before = Self.area(corners, old), now = Self.area(corners, places)
            return abs(before) < 1e-6 || now / before > 0.4 && (now / before < 2.5 || abs(now) < 2)
        }
    }

    /// How many pixels the longest or shortest side is off.
    private func strain(_ places: [SIMD2<Double>], _ old: [SIMD2<Double>], _ corners: [[Int]]) -> Double {
        corners.reduce(0) { most, corners in
            corners.indices.reduce(most) { most, index in
                let next = (index + 1) % corners.count
                return max(most, abs(simd_distance(places[corners[index]], places[corners[next]]) - simd_distance(old[corners[index]], old[corners[next]])))
            }
        }
    }
}

/// Outlines on a texture, with a quick way to find those that cover the same place.
nonisolated struct OutlineGrid {
    private var outlines: [(number: Int, outline: [SIMD2<Double>])] = []
    private var cells: [SIMD2<Int>: [Int]] = [:]
    private let cell: Double
    /// How many pixels two of them may have in common.
    private let slack: Double

    init(cell: Double, slack: Double = 1.25) { (self.cell, self.slack) = (cell, slack) }

    private func keys(_ outline: [SIMD2<Double>]) -> [SIMD2<Int>] {
        let low = SIMD2<Int>((outline.reduce(outline[0], simd_min) / cell).rounded(.down)), high = SIMD2<Int>((outline.reduce(outline[0], simd_max) / cell).rounded(.down))
        return (low.y...high.y).flatMap { y in (low.x...high.x).map { SIMD2($0, y) } }
    }

    mutating func add(_ outline: [SIMD2<Double>], number: Int) {
        for key in keys(outline) { cells[key, default: []].append(outlines.count) }
        outlines.append((number, outline))
    }

    /// Whether something is there already. Pixels at the edge of two faces belong to both of them, so these do not count.
    func isTaken(_ outline: [SIMD2<Double>]) -> Bool {
        var seen: Set<Int> = []
        for key in keys(outline) {
            for index in cells[key] ?? [] where seen.insert(index).inserted && Self.overlap(outlines[index].outline, outline, slack: slack) { return true }
        }
        return false
    }

    /// Whether two convex outlines have more in common than the pixels at their edges.
    static func overlap(_ a: [SIMD2<Double>], _ b: [SIMD2<Double>], slack: Double) -> Bool {
        for (one, other) in [(a, b), (b, a)] {
            for index in one.indices {
                let side = one[(index + 1) % one.count] - one[index], length = simd_length(side)
                guard length > 1e-6 else { continue }
                let axis = SIMD2(-side.y, side.x) / length
                func span(_ outline: [SIMD2<Double>]) -> (low: Double, high: Double) {
                    outline.reduce((.infinity, -.infinity)) { (min($0.0, dot($1, axis)), max($0.1, dot($1, axis))) }
                }
                let first = span(one), second = span(other)
                // Something narrow is covered as soon as a good part of it is.
                let slack = min(slack, 0.35 * min(first.high - first.low, second.high - second.low))
                if first.high <= second.low + slack || second.high <= first.low + slack { return false }
            }
        }
        return true
    }
}
