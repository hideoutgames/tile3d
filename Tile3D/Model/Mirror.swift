import Foundation
import simd

/// Where somebody has put the lines of the mirror on a flat sheet.
nonisolated struct MirrorLines: Codable, Equatable, Sendable {
    /// In half pixels from the top left: how far to the right the upright line is, and how far down the other one. Nil for a line that goes through
    /// the middle of the tile that is being drawn on, and comes along to the next one.
    private var column: Int?
    private var row: Int?
    /// The tile that such a line went through after the last move, and the one before that. Undo goes back to it.
    var tile: PixelPoint?
    var tileBefore: PixelPoint?

    /// 0 for left and right, 1 for up and down.
    subscript(axis: Int) -> Int? {
        get { axis == 0 ? column : row }
        set { if axis == 0 { column = newValue } else { row = newValue } }
    }
}

/// Where a model is the same on both sides: a plane across one direction, or up to three planes that cross.
nonisolated struct Mirror: Equatable, Codable, Sendable {
    /// The directions that turn around: 0 for left and right, 1 for up and down, 2 for front and back.
    let axes: [Int]
    /// A point that every plane goes through.
    let place: SIMD3<Float>
    /// Every way from one side to another, the simplest ones first. Two planes make three more of everything, and three make seven.
    let reflections: [Reflection]

    private enum CodingKeys: String, CodingKey { case axes, place }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(axes: try container.decode([Int].self, forKey: .axes).filter((0..<3).contains), place: try container.decode(SIMD3<Float>.self, forKey: .place))
    }

    /// Whatever is closer than this lies on the mirror.
    static let reach = Mesh.weldDistance * 2

    init(axes: [Int], place: SIMD3<Float>) {
        (self.axes, self.place) = (axes, place)
        let ways = axes.reduce([[Int]()]) { ways, axis in ways + ways.map { $0 + [axis] } }.dropFirst()
        reflections = ways.enumerated().sorted { ($0.element.count, $0.offset) < ($1.element.count, $1.offset) }.map { Reflection(across: $0.element, at: place) }
    }

    /// Where a point may go. What lies on the mirror stays there, and nothing gets to the other side.
    func held(_ point: SIMD3<Float>, from old: SIMD3<Float>) -> SIMD3<Float> {
        var result = point
        for axis in axes {
            let side = old[axis] - place[axis]
            if abs(side) < Self.reach {
                result[axis] = old[axis]
            } else if (point[axis] - place[axis]) * side < 0 {
                result[axis] = place[axis]
            }
        }
        return result
    }

    /// How much of a way points can go until the first of them meets the mirror, from 0 to 1.
    func share(of way: SIMD3<Float>, from points: some Sequence<SIMD3<Float>>) -> Float {
        var share: Float = 1
        for point in points {
            for axis in axes {
                let side = point[axis] - place[axis]
                if abs(side) > Self.reach, (side + way[axis]) * side < 0 { share = min(share, side / -way[axis]) }
            }
        }
        return share
    }

    /// Tells apart what is on the same side, but not a thing and its twin. Whoever has to choose something between equals
    /// goes by this and comes to the same result on every side.
    func rank(_ point: SIMD3<Float>) -> SIMD3<Float> {
        var result = point
        for axis in axes { result[axis] = abs(point[axis] - place[axis]) }
        return (result * 512).rounded(.toNearestOrAwayFromZero)
    }

    static func precedes(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { (a.y, a.x, a.z) < (b.y, b.x, b.z) }

    /// The other places of a box, each with the simplest way there. A box in the middle has fewer of them or none.
    func others(of origin: SIMD3<Float>, size: SIMD3<Float>) -> [(reflection: Reflection, origin: SIMD3<Float>)] {
        var known = [origin]
        return reflections.compactMap { reflection in
            let other = simd_min(reflection(origin), reflection(origin + size))
            guard !known.contains(where: { simd_distance($0, other) < Self.reach }) else { return nil }
            known.append(other)
            return (reflection, other)
        }
    }

    /// Whether the first of two twins shows the way when both are selected.
    func leads(_ first: SIMD3<Float>, _ second: SIMD3<Float>) -> Bool {
        for axis in axes where abs(first[axis] - second[axis]) > Self.reach { return first[axis] > second[axis] }
        return false
    }
}

/// One way from a side of a mirror to another.
nonisolated struct Reflection: Equatable, Sendable {
    let axes: [Int]
    private let place: SIMD3<Float>
    private let turned: SIMDMask<SIMD3<Int32>>

    init(across axes: [Int], at place: SIMD3<Float>) {
        var turned = SIMDMask<SIMD3<Int32>>(repeating: false)
        for axis in axes { turned[axis] = true }
        (self.axes, self.place, self.turned) = (axes, place, turned)
    }

    /// Corners run the other way around afterwards. Across two planes, things only turn.
    var reverses: Bool { axes.count % 2 == 1 }

    func callAsFunction(_ point: SIMD3<Float>) -> SIMD3<Float> { point.replacing(with: 2 * place - point, where: turned) }
    func direction(_ direction: SIMD3<Float>) -> SIMD3<Float> { direction.replacing(with: -direction, where: turned) }

    /// What the side of a box shows, taken from the box that it mirrors.
    func pattern(
        _ side: BlockSide, _ cell: SIMD2<Int>, in count: SIMD3<Int>, from original: (BlockSide, SIMD2<Int>) -> [SIMD2<Float>]
    ) -> [SIMD2<Float>] {
        // On level sides, up on the picture is away from the viewer.
        let isLevel = side.axis == 1, flipsUp = axes.contains(1) != (axes.contains(2) && isLevel), flipsAcross = axes.contains(0) != (axes.contains(2) && !isLevel)
        let columns = side.axis == 0 ? count.z : count.x, rows = isLevel ? count.z : count.y
        let place = SIMD2(flipsAcross ? columns - 1 - cell.x : cell.x, flipsUp ? rows - 1 - cell.y : cell.y)
        let shown = original(BlockSide(facing: direction(side.direction)), place)
        let order = flipsUp ? (flipsAcross ? [2, 3, 0, 1] : [3, 2, 1, 0]) : flipsAcross ? [1, 0, 3, 2] : [0, 1, 2, 3]
        return order.map { shown[$0] }
    }
}

/// Finds what belongs together on the sides of a mirror.
nonisolated struct Twins: Sendable {
    let mirror: Mirror
    private let mesh: Mesh
    private let places: MeshBuilder
    /// A tile for every point that is not alone at its place.
    private let owners: [Int: Int]

    init(_ mesh: Mesh, _ mirror: Mirror) {
        let builder = MeshBuilder(mesh), first = mesh.vertices.map { builder.vertex(at: $0.position)! }
        let shared = Set(first.indices.filter { first[$0] != $0 }.map { first[$0] })
        (self.mesh, self.mirror) = (mesh, mirror)
        guard !shared.isEmpty else {
            (places, owners) = (builder, [:])
            return
        }
        // Where parts touch, one point stands for all of them, or their tiles would not be found.
        var faces = mesh.faces, owners: [Int: Int] = [:]
        for index in faces.indices {
            for corner in 0..<faces[index].count {
                let point = faces[index][corner]
                if shared.contains(first[point]) { owners[point] = index }
                faces[index][corner] = first[point]
            }
        }
        (places, self.owners) = (MeshBuilder(Mesh(vertices: mesh.vertices, faces: faces)), owners)
    }

    func point(_ point: Int, _ reflection: Reflection) -> Int? {
        let place = reflection(mesh.position(point))
        guard let owner = owners[point], let twin = face(owner, reflection) else { return places.vertex(at: place) }
        return mesh.faces[twin].indices.first { simd_distance(mesh.position($0), place) < Mirror.reach }
    }
    func face(_ face: Int, _ reflection: Reflection) -> Int? { places.face(at: mesh.positions(of: face).map { reflection($0) }) }

    func edge(_ edge: Edge, _ reflection: Reflection) -> Edge? {
        guard let a = point(edge.a, reflection), let b = point(edge.b, reflection), a != b else { return nil }
        return Edge(a, b)
    }

    /// The twins of some things that are not among them.
    func others<Part: Hashable>(of parts: Set<Part>, _ twin: (Part, Reflection) -> Part?) -> Set<Part> {
        Set(mirror.reflections.flatMap { reflection in parts.compactMap { twin($0, reflection) } }).subtracting(parts)
    }

    /// Leaves out what only follows something else that is selected too.
    func leading<Part: Hashable>(_ parts: Set<Part>, _ twin: (Part, Reflection) -> Part?, _ place: (Part) -> SIMD3<Float>) -> Set<Part> {
        parts.filter { part in
            !mirror.reflections.contains { reflection in
                guard let other = twin(part, reflection), other != part, parts.contains(other) else { return false }
                return mirror.leads(place(other), place(part))
            }
        }
    }
}

nonisolated extension SceneObject {
    /// Where a mirror across one direction belongs: where the object is the same on both sides, or else through its origin.
    /// Objects stand on their origin, so that one says nothing about the middle between top and bottom.
    func middle(along axis: Int, step: Float) -> Float {
        let points = layers.flatMap { $0.mesh.vertices.map(\.position) }
        // The first tile that is placed on the floor gets its twin right on top.
        guard let first = points.first else { return axis == 1 ? origin.y + step * 2 : origin[axis] }
        let low = points.reduce(first[axis]) { min($0, $1[axis]) }, high = points.reduce(first[axis]) { max($0, $1[axis]) }

        // Points in one line vote for the place halfway between them.
        var rows: [SIMD2<Int32>: Set<Float>] = [:]
        for point in points {
            rows[SIMD2<Int32>((SIMD2(point[(axis + 1) % 3], point[(axis + 2) % 3]) * 256).rounded(.toNearestOrAwayFromZero)), default: []].insert(point[axis])
        }
        let fine: Float = 2048
        var votes: [Int32: Int] = [:]
        for row in rows.values.prefix(4000) {
            let row = row.sorted()
            // The outer ones are enough, also when something sticks out on one side only.
            for place in row.prefix(6) {
                for other in row.suffix(6) where other >= place { votes[Int32(((place + other) / 2 * fine).rounded()), default: 0] += 1 }
            }
        }
        let popular = votes.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(3).map { Float($0.key) / fine }

        // Tiles tell more than points: most points of half a model have others across from them by accident.
        let mesh = layers.reduce(into: Mesh()) { $0.append($1.mesh) }
        let sample = stride(from: 0, to: mesh.faces.count, by: max(mesh.faces.count / 3000, 1)).map { $0 }, places = MeshBuilder(mesh)
        var best = (place: Float(0), share: Float(0))
        for place in [(low + high) / 2] + (axis == 1 ? [] : [origin[axis], 0]) + popular {
            let reflection = Reflection(across: [axis], at: SIMD3(repeating: place))
            let share = Float(sample.count { places.face(at: mesh.positions(of: $0).map { reflection($0) }) != nil }) / Float(sample.count)
            if share > best.share + 0.01 { best = (place, share) }
        }
        if best.share > 0.7 { return best.place }
        if axis != 1, origin[axis] >= low - Mirror.reach, origin[axis] <= high + Mirror.reach { return origin[axis] }
        return ((low + high) / 2 / step).rounded() * step
    }
}
