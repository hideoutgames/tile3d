import Foundation
import simd

/// Ready made shapes that are drawn as a footprint and then pulled up.
nonisolated enum SolidKind: String, CaseIterable, Sendable, Codable {
    /// The chosen tiles themselves, cut out and with some thickness.
    case sprite
    case plane, wall, cross
    case box, ramp, corner, stairs, roof, pyramid
    case cylinder, tube, cone, dome, sphere, capsule, gem, torus
    case arch, frame

    /// How finely round shapes and stairs can be divided. Nil when there is nothing to divide.
    var detail: ClosedRange<Int>? {
        switch self {
        case .cylinder, .tube, .cone, .gem: 3...32
        case .dome, .capsule: 4...32
        case .torus: 6...32
        case .arch: 2...16
        case .sphere: 1...6
        case .stairs: 1...8
        case .sprite: 1...64
        case .plane, .wall, .cross, .box, .ramp, .corner, .roof, .pyramid, .frame: nil
        }
    }

    var standardDetail: Int {
        switch self {
        case .gem: 4
        case .arch: 6
        case .sphere, .stairs, .sprite: 2
        case .torus: 12
        default: 8
        }
    }

    /// Width, height and depth in tiles of what a first tap places.
    var standardSize: SIMD3<Float> {
        switch self {
        case .plane: SIMD3(1, 0, 1)
        case .wall: SIMD3(1, 1, 0)
        case .sprite: SIMD3(1, 1, 0.125)
        case .roof, .pyramid, .tube: SIMD3(2, 1, 2)
        case .dome: SIMD3(2, 1, 2)
        case .sphere: SIMD3(2, 2, 2)
        case .capsule, .gem: SIMD3(1, 2, 1)
        case .torus: SIMD3(3, 1, 3)
        case .arch, .frame: SIMD3(3, 3, 1)
        case .cross, .box, .ramp, .corner, .stairs, .cylinder, .cone: .one
        }
    }

    /// Whether turning the shape changes anything.
    var hasDirection: Bool { [.sprite, .wall, .ramp, .corner, .stairs, .roof, .arch, .frame].contains(self) }

    /// Openings are drawn so that one can look through them.
    var facesViewer: Bool { [.arch, .frame, .roof].contains(self) }

    /// Shapes that never lie on their side. All others stand on whatever surface they are put on, even on a wall.
    var staysUpright: Bool { hasDirection || self == .cross }

    /// Shapes that go on top of something and cover all of it.
    var isRoof: Bool { [.roof, .pyramid, .cone, .dome].contains(self) }
}

/// A shape with its size in tiles, ready to become a mesh.
nonisolated struct Solid: Codable, Equatable, Sendable {
    var kind: SolidKind
    /// The corner with the lowest coordinates, in space.
    var origin: SIMD3<Float>
    /// The space that the shape takes up along each axis, in tiles.
    var size: SIMD3<Float>
    /// Sides of a round shape, segments of an arch, steps per tile of height, cuts along a quarter of a sphere, or the depth of a sprite in pixels.
    var detail: Int
    /// Quarter turns counterclockwise as seen from above.
    var turns = 0
    /// Where the top of the shape points.
    var facing = BlockSide.top

    /// The number that people count: sides, segments or steps.
    var count: Int {
        switch kind {
        case .stairs: max(Int((facing.standing(size).y * Float(detail)).rounded()), 1)
        case .sphere: detail * 4
        default: detail
        }
    }

    func mesh(brush: TileBrush, sheet: Sheet, tileLength: Float) -> Mesh {
        mesh(brush: brush, sheet: sheet.id, tileSize: sheet.tileSize, tileLength: tileLength) { sheet.body(of: brush, depth: $0) }
    }

    /// The same without the pixels of the sheet, which only matter for a shape that is cut out of them.
    func mesh(brush: TileBrush, sheet: UUID, tileSize: Int, tileLength: Float, body: (Float) -> Mesh = { _ in Mesh() }) -> Mesh {
        // Shapes are built standing, with their front toward the viewer. Then they are turned and put on their side.
        let standing = facing.standing(size)
        let local = turns % 2 == 0 ? standing : SIMD3(standing.z, standing.y, standing.x)
        var builder = SolidBuilder(brush: brush, sheet: sheet, tileSize: tileSize)
        switch kind {
        case .sprite: break
        case .plane: builder.addPlane(local)
        case .wall: builder.addWall(local)
        case .cross: builder.addCross(local)
        case .box: builder.addBox(local)
        case .ramp: builder.addRamp(local)
        case .corner: builder.addCorner(local)
        case .stairs: builder.addStairs(local, count: count)
        case .roof: builder.addRoof(local)
        case .pyramid: builder.addPyramid(local)
        case .cylinder: builder.addTurned([SIMD2(1, 0), SIMD2(1, 1)], local, sides: detail)
        case .tube: builder.addTube(local, sides: detail)
        case .cone: builder.addTurned([SIMD2(1, 0), SIMD2(0, 1)], local, sides: detail)
        case .dome: builder.addTurned(SolidBuilder.bow(detail), local, sides: detail)
        case .capsule: builder.addCapsule(local, sides: detail)
        case .gem: builder.addTurned([SIMD2(0, 0), SIMD2(1, 0.5), SIMD2(0, 1)], local, sides: detail)
        case .sphere: builder.addSphere(local, cuts: detail)
        case .torus: builder.addTorus(local, sides: detail)
        case .arch: builder.addArch(local, segments: detail)
        case .frame: builder.addFrame(local)
        }
        var mesh = kind == .sprite ? body(local.z) : builder.finished
        let turns = (turns % 4 + 4) % 4, size = size, origin = origin, facing = facing
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            // Quarter turns by hand keep every coordinate exact.
            let p = vertex.position
            let turned = switch turns {
            case 1: SIMD3(p.z, p.y, standing.z - p.x)
            case 2: SIMD3(standing.x - p.x, p.y, standing.z - p.z)
            case 3: SIMD3(standing.x - p.z, p.y, p.x)
            default: p
            }
            vertex.position = origin + facing.place(turned, in: size) * tileLength
        }
        return mesh
    }
}

nonisolated extension BlockSide {
    init(facing normal: SIMD3<Float>) {
        let size = simd_abs(normal)
        if size.y >= size.max() - 1e-4 {
            self = normal.y >= 0 ? .top : .bottom
        } else if size.z > size.x {
            self = normal.z >= 0 ? .front : .back
        } else {
            self = normal.x >= 0 ? .right : .left
        }
    }

    var direction: SIMD3<Float> { SIMD3<Float>(step) }
    /// The number of the axis that it looks along.
    var axis: Int { step.x != 0 ? 0 : step.y != 0 ? 1 : 2 }
    var isPositive: Bool { step.x + step.y + step.z > 0 }

    /// The space that a standing shape takes up when its top points to this side.
    func lying(_ size: SIMD3<Float>) -> SIMD3<Float> {
        switch axis {
        case 0: SIMD3(size.y, size.z, size.x)
        case 1: size
        default: SIMD3(size.x, size.z, size.y)
        }
    }

    /// The other way around: width, height and depth of the shape while it stands.
    func standing(_ size: SIMD3<Float>) -> SIMD3<Float> {
        switch axis {
        case 0: SIMD3(size.z, size.x, size.y)
        case 1: size
        default: SIMD3(size.x, size.z, size.y)
        }
    }

    /// Where a point of a standing shape goes when its top points to this side. Pictures on it stay upright.
    func place(_ p: SIMD3<Float>, in size: SIMD3<Float>) -> SIMD3<Float> {
        switch self {
        case .top: p
        case .bottom: SIMD3(p.x, size.y - p.y, size.z - p.z)
        case .front: SIMD3(p.x, size.y - p.z, p.y)
        case .back: SIMD3(size.x - p.x, size.y - p.z, size.z - p.y)
        case .right: SIMD3(p.y, size.y - p.z, size.z - p.x)
        case .left: SIMD3(size.x - p.y, size.y - p.z, p.x)
        }
    }
}

/// Lays flat outlines into space and cuts them where tiles meet. One unit is one tile here.
private nonisolated struct SolidBuilder {
    /// A flat patch. A step to the right and a step up on it are one tile each.
    struct Patch {
        var origin: SIMD3<Float>
        var right: SIMD3<Float>
        var up: SIMD3<Float>
        /// Which part of a brush for blocks it shows.
        var side = BlockSide.front
        /// How much of the first tile is missing. Without that, the tiles of two sides would not meet when a shape is half a tile longer than whole
        /// ones.
        var start = SIMD2<Float>.zero

        func callAsFunction(_ point: SIMD2<Float>) -> SIMD3<Float> { origin + right * (point.x - start.x) + up * (point.y - start.y) }
    }

    let brush: TileBrush
    let sheet: UUID
    let tileSize: Int
    private var vertices: [Vertex] = []
    private var points = PointIndex()
    private var faces: [Face] = []

    init(brush: TileBrush, sheet: UUID, tileSize: Int) { (self.brush, self.sheet, self.tileSize) = (brush, sheet, tileSize) }

    private mutating func vertex(_ position: SIMD3<Float>) -> Int {
        if let known = points.find(position) { return known }
        vertices.append(Vertex(position: position))
        points.insert(vertices.count - 1, at: position)
        return vertices.count - 1
    }

    // MARK: Flat patches

    /// Adds a counterclockwise outline.
    private mutating func add(_ outline: [SIMD2<Float>], on patch: Patch) {
        let outline = outline.map { $0 + patch.start }
        let low = outline.dropFirst().reduce(outline[0], simd_min) + 1e-3, high = outline.dropFirst().reduce(outline[0], simd_max) - 1e-3
        for y in Int(low.y.rounded(.down))...Int(max(low.y, high.y).rounded(.down)) {
            for x in Int(low.x.rounded(.down))...Int(max(low.x, high.x).rounded(.down)) {
                let base = SIMD2(Float(x), Float(y))
                var piece = Self.clip(outline, axis: 0, limit: base.x, keepsLess: false)
                piece = Self.clip(piece, axis: 0, limit: base.x + 1, keepsLess: true)
                piece = Self.clip(piece, axis: 1, limit: base.y, keepsLess: false)
                piece = Self.clip(piece, axis: 1, limit: base.y + 1, keepsLess: true)
                let noise = brush.noise(at: patch(base + 0.5))
                for part in Self.parts(of: piece) {
                    var corners: [FaceCorner] = []
                    for point in part {
                        let index = vertex(patch(point))
                        guard corners.last?.vertex != index, corners.first?.vertex != index else { continue }
                        let place = simd_clamp(point - base, .zero, .one)
                        let uv = brush.pixel(cell: brush.cell(SIMD2(x, y), on: patch.side), at: place, tileSize: tileSize, noise: noise)
                        corners.append(FaceCorner(vertex: index, uv: uv, tint: .white))
                    }
                    faces += Mesh.pieces(of: corners, sheet: sheet) { vertices[$0].position }
                }
            }
        }
    }

    private static func clip(_ outline: [SIMD2<Float>], axis: Int, limit: Float, keepsLess: Bool) -> [SIMD2<Float>] {
        func depth(_ point: SIMD2<Float>) -> Float { keepsLess ? limit - point[axis] : point[axis] - limit }
        var result: [SIMD2<Float>] = []
        for index in outline.indices {
            let a = outline[index], b = outline[(index + 1) % outline.count]
            let da = depth(a), db = depth(b)
            if da >= -1e-4 { result.append(a) }
            if (da > 1e-4 && db < -1e-4) || (da < -1e-4 && db > 1e-4) {
                var middle = a + (b - a) * (da / (da - db))
                middle[axis] = limit
                result.append(middle)
            }
        }
        return result
    }

    /// Takes an outline apart where it touches itself, which happens when the rim of a tile cuts it into several pieces.
    private static func parts(of outline: [SIMD2<Float>]) -> [[SIMD2<Float>]] {
        var outline = outline
        // Ways out along the rim and straight back enclose nothing.
        while outline.count > 2, let spike = outline.indices.first(where: { index in
            let here = outline[index], before = outline[(index + outline.count - 1) % outline.count] - here
            let after = outline[(index + 1) % outline.count] - here
            return simd_length(before) < 1e-4 || abs(cross(before, after).z) < 1e-6 && dot(before, after) > 0
        }) { outline.remove(at: spike) }
        let count = outline.count
        guard count > 2 else { return [] }
        for index in 0..<count {
            for start in 0..<count where start != index && (start + 1) % count != index {
                let a = outline[start], way = outline[(start + 1) % count] - a, offset = outline[index] - a
                let share = dot(offset, way) / dot(way, way)
                guard share >= -1e-4, share <= 1 + 1e-4, simd_distance(offset, way * share) < 1e-4 else { continue }
                func run(from first: Int, to last: Int) -> [SIMD2<Float>] {
                    (0...(last - first + count) % count).map { outline[(first + $0) % count] }
                }
                return parts(of: run(from: index, to: start)) + parts(of: run(from: (start + 1) % count, to: index))
            }
        }
        return [outline]
    }

    private mutating func add(_ width: ClosedRange<Float>, _ height: ClosedRange<Float>, on patch: Patch) {
        guard width.upperBound - width.lowerBound > 1e-3, height.upperBound - height.lowerBound > 1e-3 else { return }
        add([SIMD2(width.lowerBound, height.lowerBound), SIMD2(width.upperBound, height.lowerBound),
             SIMD2(width.upperBound, height.upperBound), SIMD2(width.lowerBound, height.upperBound)], on: patch)
    }

    // MARK: Curved patches

    /// Adds facets between points that `corner` finds by column and row. `tiles` go across all of them in each direction,
    /// and large facets are cut where tiles meet, without getting rounder.
    private mutating func addFacets(_ count: SIMD2<Int>, tiles: SIMD2<Int>, side: BlockSide = .front, corner: (SIMD2<Int>) -> SIMD3<Float>) {
        let cuts = SIMD2(max(tiles.x / count.x, 1), max(tiles.y / count.y, 1)), cells = count &* cuts
        func place(_ cell: SIMD2<Int>) -> SIMD3<Float> {
            let facet = pointwiseMin(cell / cuts, count &- 1)
            let share = SIMD2<Float>(cell &- facet &* cuts) / SIMD2<Float>(cuts)
            let lower = simd_mix(corner(facet), corner(facet &+ SIMD2(1, 0)), SIMD3(repeating: share.x))
            let upper = simd_mix(corner(facet &+ SIMD2(0, 1)), corner(facet &+ 1), SIMD3(repeating: share.x))
            return simd_mix(lower, upper, SIMD3(repeating: share.y))
        }
        for y in 0..<cells.y {
            for x in 0..<cells.x {
                let base = SIMD2(x, y) &* tiles / cells
                let noise = brush.noise(at: place(SIMD2(x, y)))
                let corners = [SIMD2(x, y), SIMD2(x + 1, y), SIMD2(x + 1, y + 1), SIMD2(x, y + 1)].map { cell in
                    let shown = SIMD2<Float>(cell) * SIMD2<Float>(tiles) / SIMD2<Float>(cells) - SIMD2<Float>(base)
                    return FaceCorner(
                        vertex: vertex(place(cell)),
                        uv: brush.pixel(cell: brush.cell(base, on: side), at: shown, tileSize: tileSize, noise: noise), tint: .white)
                }
                faces.append(Face(corners, sheet: sheet))
            }
        }
    }

    /// How many tiles go around a shape, so that they meet without a seam and pixels stay close to square.
    private static func tiles(around length: Float, sides: Int) -> Int {
        let shares = (1...sides).filter { sides % $0 == 0 } + (2...max(Int(length) + 2, 2)).map { $0 * sides }
        return shares.min { abs(log(Float($0) / max(length, 0.1))) < abs(log(Float($1) / max(length, 0.1))) }!
    }

    // MARK: Sides of a box

    // Tiles begin at the front on the left, on all sides.

    /// How much is missing to a whole number of tiles.
    private func rest(_ length: Float) -> Float { max((length - 1e-3).rounded(.up) - length, 0) }

    private func front(_ size: SIMD3<Float>, z: Float? = nil) -> Patch { Patch(origin: SIMD3(0, 0, z ?? size.z), right: .right, up: .up) }
    private func back(_ size: SIMD3<Float>) -> Patch { Patch(origin: SIMD3(size.x, 0, 0), right: -.right, up: .up, side: .back, start: SIMD2(rest(size.x), 0)) }
    private func right(_ size: SIMD3<Float>) -> Patch { Patch(origin: SIMD3(size.x, 0, size.z), right: -.forward, up: .up, side: .right) }
    private func left(_ size: SIMD3<Float>) -> Patch { Patch(origin: .zero, right: .forward, up: .up, side: .left, start: SIMD2(rest(size.z), 0)) }
    private func top(_ size: SIMD3<Float>, y: Float? = nil) -> Patch { Patch(origin: SIMD3(0, y ?? size.y, size.z), right: .right, up: -.forward, side: .top) }
    private func bottom(_ size: SIMD3<Float>) -> Patch { Patch(origin: .zero, right: .right, up: .forward, side: .bottom, start: SIMD2(0, rest(size.z))) }

    // MARK: Flat shapes

    mutating func addPlane(_ size: SIMD3<Float>) { add(0...size.x, 0...size.z, on: top(size, y: 0)) }
    mutating func addWall(_ size: SIMD3<Float>) { add(0...size.x, 0...size.y, on: front(size)) }

    /// Two walls from corner to corner, the way plants are often made.
    mutating func addCross(_ size: SIMD3<Float>) {
        let length = max(simd_length(SIMD2(size.x, size.z)).rounded(.down), 1)
        add(0...length, 0...size.y, on: Patch(origin: SIMD3(0, 0, size.z), right: SIMD3(size.x, 0, -size.z) / length, up: .up))
        add(0...length, 0...size.y, on: Patch(origin: .zero, right: SIMD3(size.x, 0, size.z) / length, up: .up))
    }

    // MARK: Straight shapes

    mutating func addBox(_ size: SIMD3<Float>) {
        add(0...size.x, 0...size.y, on: front(size))
        add(0...size.x, 0...size.y, on: back(size))
        add(0...size.z, 0...size.y, on: right(size))
        add(0...size.z, 0...size.y, on: left(size))
        add(0...size.x, 0...size.z, on: top(size))
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    /// Rows of tiles on a slope. The longer of its two directions decides, so that they line up with the walls beside it.
    private static func rows(height: Float, run: Float) -> Float { max(max(height, run).rounded(), 1) }

    /// Rises from the front to the back.
    mutating func addRamp(_ size: SIMD3<Float>) {
        let rows = Self.rows(height: size.y, run: size.z)
        add(0...size.x, 0...rows, on: Patch(origin: SIMD3(0, 0, size.z), right: .right, up: SIMD3(0, size.y, -size.z) / rows, side: .top))
        add([SIMD2(0, 0), SIMD2(size.z, 0), SIMD2(size.z, size.y)], on: right(size))
        add([SIMD2(0, 0), SIMD2(size.z, 0), SIMD2(0, size.y)], on: left(size))
        add(0...size.x, 0...size.y, on: back(size))
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    /// Where two ramps meet around a hill. The highest point is at the back on the left.
    mutating func addCorner(_ size: SIMD3<Float>) {
        let front = Self.rows(height: size.y, run: size.z), side = Self.rows(height: size.y, run: size.x)
        add([SIMD2(0, 0), SIMD2(size.x, 0), SIMD2(0, front)], on: Patch(
            origin: SIMD3(0, 0, size.z), right: .right, up: SIMD3(0, size.y, -size.z) / front, side: .top))
        add([SIMD2(0, 0), SIMD2(size.z, 0), SIMD2(size.z, side)], on: Patch(
            origin: SIMD3(size.x, 0, size.z), right: -.forward, up: SIMD3(-size.x, size.y, 0) / side, side: .top))
        add([SIMD2(0, 0), SIMD2(size.z, 0), SIMD2(0, size.y)], on: left(size))
        add([SIMD2(0, 0), SIMD2(size.x, 0), SIMD2(size.x, size.y)], on: back(size))
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    mutating func addStairs(_ size: SIMD3<Float>, count: Int) {
        let rise = size.y / Float(count), run = size.z / Float(count)
        var steps: [SIMD2<Float>] = []
        for step in 0..<count {
            let low = Float(step), high = low + 1
            add(0...size.x, low * rise...high * rise, on: front(size, z: size.z - low * run))
            add(0...size.x, low * run...high * run, on: top(size, y: high * rise))
            steps += [SIMD2(low * run, low * rise), SIMD2(low * run, high * rise)]
        }
        // Each side in one go, from the back corner down to the ground and up again step by step.
        add([SIMD2(size.z, 0), SIMD2(size.z, size.y)] + steps.reversed(), on: right(size))
        add([SIMD2(0, size.y), SIMD2(0, 0)] + steps.map { SIMD2(size.z - $0.x, $0.y) }, on: left(size))
        add(0...size.x, 0...size.y, on: back(size))
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    /// Two slopes that meet in a ridge from left to right.
    mutating func addRoof(_ size: SIMD3<Float>) {
        let rows = Self.rows(height: size.y, run: size.z / 2)
        add(0...size.x, 0...rows, on: Patch(
            origin: SIMD3(0, 0, size.z), right: .right, up: SIMD3(0, size.y, -size.z / 2) / rows, side: .top))
        add(0...size.x, 0...rows, on: Patch(
            origin: SIMD3(size.x, 0, 0), right: -.right, up: SIMD3(0, size.y, size.z / 2) / rows, side: .top))
        for side in [right(size), left(size)] { add([SIMD2(0, 0), SIMD2(size.z, 0), SIMD2(size.z / 2, size.y)], on: side) }
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    mutating func addPyramid(_ size: SIMD3<Float>) {
        let tip = SIMD3(size.x / 2, size.y, size.z / 2)
        let rows = max(simd_length(SIMD2(size.y, min(size.x, size.z) / 2)).rounded(), 1)
        for (patch, width) in [(front(size), size.x), (back(size), size.x), (right(size), size.z), (left(size), size.z)] {
            let up = (tip - patch.origin - patch.right * width / 2) / rows
            add([SIMD2(0, 0), SIMD2(width, 0), SIMD2(width / 2, rows)], on: Patch(origin: patch.origin, right: patch.right, up: up, side: patch.side))
        }
        add(0...size.x, 0...size.z, on: bottom(size))
    }

    // MARK: Openings

    /// A wall with an opening from front to back. `outline` runs along the opening from one post over to the other.
    private mutating func addGate(_ size: SIMD3<Float>, outline: [SIMD2<Float>]) {
        let post = outline[0].x, path = [SIMD2(post, 0)] + outline + [SIMD2(size.x - post, 0)]
        for patch in [front(size), back(size)] {
            add(path + [SIMD2(size.x, 0), SIMD2(size.x, size.y), SIMD2(0, size.y), SIMD2(0, 0)], on: patch)
        }
        // The inside shows whole tiles along its way from one foot to the other.
        let lengths = zip(path, path.dropFirst()).map { simd_distance($0, $1) }
        let total = lengths.reduce(0, +), stretch = max(total.rounded(), 1) / total
        var start: Float = 0
        for (index, length) in lengths.enumerated() where length > 1e-3 {
            let step = (path[index + 1] - path[index]) / (length * stretch)
            let up = SIMD3(step.x, step.y, 0)
            add(0...size.z, start...start + length * stretch, on: Patch(
                origin: SIMD3(path[index].x, path[index].y, size.z) - up * start, right: -.forward, up: up))
            start += length * stretch
        }
        add(0...size.z, 0...size.y, on: right(size))
        add(0...size.z, 0...size.y, on: left(size))
        add(0...size.x, 0...size.z, on: top(size))
        add(0...post, 0...size.z, on: bottom(size))
        add(size.x - post...size.x, 0...size.z, on: bottom(size))
    }

    private static func post(_ size: SIMD3<Float>) -> Float { size.x >= 3 ? 1 : size.x / 4 }

    mutating func addArch(_ size: SIMD3<Float>, segments: Int) {
        let post = Self.post(size), crown = min(post, size.y / 3), radius = size.x / 2 - post
        let rise = min(radius, size.y - crown), spring = size.y - crown - rise
        addGate(size, outline: (0...segments).map { segment in
            let angle = Float.pi * (1 - Float(segment) / Float(segments))
            return SIMD2(size.x / 2 + radius * cos(angle), spring + rise * sin(angle))
        })
    }

    mutating func addFrame(_ size: SIMD3<Float>) {
        let post = Self.post(size), height = size.y - min(post, size.y / 3)
        addGate(size, outline: [SIMD2(post, height), SIMD2(size.x - post, height)])
    }

    // MARK: Round shapes

    /// Points around an ellipse that touches the footprint, counterclockwise from above, with a flat side at the front.
    private static func ring(_ size: SIMD3<Float>, sides: Int) -> [SIMD3<Float>] {
        let points = (0..<sides).map { side in
            let angle = (Float(side) - 0.5) / Float(sides) * 2 * .pi
            return SIMD3(sin(angle), 0, cos(angle))
        }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max)
        return points.map { ($0 - low) / simd_max(high - low, SIMD3(1e-5, 1, 1e-5)) * SIMD3(size.x, 0, size.z) }
    }

    /// The part of a tile that each side of a round shape shows.
    private static func share(of ring: [SIMD3<Float>]) -> Float {
        let length = ring.indices.reduce(0) { $0 + simd_distance(ring[$1], ring[($1 + 1) % ring.count]) }
        return Float(tiles(around: length, sides: ring.count)) / Float(ring.count)
    }

    /// A quarter of a circle from the rim up to the middle.
    static func bow(_ sides: Int) -> [SIMD2<Float>] {
        let cuts = max(Int((Float(sides) / 4).rounded()), 2)
        return (0...cuts).map { cut in
            let angle = Float(cut) / Float(cuts) * .pi / 2
            return cut == cuts ? SIMD2(0, 1) : SIMD2(cos(angle), sin(angle))
        }
    }

    /// Turns a profile around the middle. Its points are shares of the radius and of the height, from bottom to top.
    mutating func addTurned(_ profile: [SIMD2<Float>], _ size: SIMD3<Float>, sides: Int, hasEnds: Bool = true) {
        let ring = Self.ring(size, sides: sides), share = Self.share(of: ring), radius = min(size.x, size.z) / 2
        let middle = SIMD3(size.x / 2, 0, size.z / 2)
        func point(_ side: Int, _ place: SIMD2<Float>) -> SIMD3<Float> {
            middle + (ring[side % sides] - middle) * place.x + .up * (place.y * size.y)
        }
        let lengths = zip(profile, profile.dropFirst()).map { simd_length(($1 - $0) * SIMD2(radius, size.y)) }
        let total = lengths.reduce(0, +)
        // Straight walls keep their pixels, and everything else shows whole tiles from end to end.
        let isStraight = profile.allSatisfy { $0.x == profile[0].x }
        let stretch = isStraight ? 1 : max(total.rounded(), 1) / total
        var start: Float = 0
        for (index, length) in lengths.enumerated() where length > 1e-3 {
            let (low, high) = (profile[index], profile[index + 1]), end = start + length * stretch
            for side in 0..<sides {
                let center = (Float(side) + 0.5) * share
                let right = low.x > 0 ? (point(side + 1, low) - point(side, low)) / (share * low.x) : (point(side + 1, high) - point(side, high)) / (share * high.x)
                let bottom = (point(side, low) + point(side + 1, low)) / 2, up = ((point(side, high) + point(side + 1, high)) / 2 - bottom) / (end - start)
                var outline: [SIMD2<Float>] = []
                outline += low.x > 0 ? [SIMD2(center - share * low.x / 2, start), SIMD2(center + share * low.x / 2, start)] : [SIMD2(center, start)]
                outline += high.x > 0 ? [SIMD2(center + share * high.x / 2, end), SIMD2(center - share * high.x / 2, end)] : [SIMD2(center, end)]
                add(outline, on: Patch(origin: bottom - right * center - up * start, right: right, up: up))
            }
            start = end
        }
        guard hasEnds else { return }
        if let last = profile.last, last.x > 0 { add((0..<sides).map { point($0, last) }.map { SIMD2($0.x, size.z - $0.z) }, on: top(size)) }
        if let first = profile.first, first.x > 0 { add((0..<sides).reversed().map { point($0, first) }.map { SIMD2($0.x, $0.z) }, on: bottom(size)) }
    }

    mutating func addCapsule(_ size: SIMD3<Float>, sides: Int) {
        let cap = min(min(size.x, size.z) / 2, size.y / 2) / size.y, bow = Self.bow(sides)
        var profile = bow.reversed().map { SIMD2($0.x, cap * (1 - $0.y)) } + bow.map { SIMD2($0.x, 1 - cap + cap * $0.y) }
        // Without a straight part in between, both ends meet in one ring.
        if cap > 0.499 { profile.remove(at: bow.count) }
        addTurned(profile, size, sides: sides)
    }

    /// A round wall that is open inside.
    mutating func addTube(_ size: SIMD3<Float>, sides: Int) {
        let width = min(size.x, size.z), inside = 1 - min(1, width / 4) / (width / 2)
        let middle = SIMD3(size.x / 2, 0, size.z / 2)
        let outer = Self.ring(size, sides: sides), inner = outer.map { middle + ($0 - middle) * inside }
        addTurned([SIMD2(1, 0), SIMD2(1, 1)], size, sides: sides, hasEnds: false)
        let share = Self.share(of: inner)
        for side in 0..<sides {
            let next = (side + 1) % sides, start = Float(sides - 1 - side) * share
            let right = (inner[side] - inner[next]) / share
            add(start...start + share, 0...size.y, on: Patch(origin: inner[next] - right * start, right: right, up: .up))
            let rim = [outer[side], outer[next], inner[next], inner[side]]
            add(rim.map { SIMD2($0.x, size.z - $0.z) }, on: top(size))
            add(rim.reversed().map { SIMD2($0.x, $0.z) }, on: bottom(size))
        }
    }

    /// A cube whose sides are cut and pushed out until they are round, so that tiles have about the same size everywhere.
    mutating func addSphere(_ size: SIMD3<Float>, cuts: Int) {
        let cube = SIMD3<Float>(1, 1, 1), tiles = Self.tiles(around: Float.pi / 4 * (size.x + size.y + size.z) / 3, sides: cuts)
        func round(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let warped = (point * 2 - 1) * .pi / 4
            return simd_normalize(SIMD3(tan(warped.x), tan(warped.y), tan(warped.z)))
        }
        // An odd number of cuts has no corner in the middle of a side, so the shape is stretched to its full size.
        let middle = Float(cuts / 2) / Float(cuts), reach = round(SIMD3(middle, middle, 1)).z
        for patch in [front(cube), back(cube), right(cube), left(cube), top(cube), bottom(cube)] {
            addFacets(SIMD2(cuts, cuts), tiles: SIMD2(tiles, tiles), side: patch.side) { corner in
                (round(patch(SIMD2<Float>(corner) / Float(cuts))) / reach + 1) / 2 * size
            }
        }
    }

    mutating func addTorus(_ size: SIMD3<Float>, sides: Int) {
        let ring = Self.ring(size, sides: sides), middle = SIMD3(size.x / 2, 0, size.z / 2)
        // The hole in the middle never closes.
        let radius = min(size.x, size.z) / 2, thickness = min(size.y / 2, radius * 0.4)
        let around = min(max(sides / 4 * 2, 4), 12)
        let angles = (0...around).map { Float($0 % around) / Float(around) * 2 * .pi }, highest = angles.map { sin($0) }.max()!
        let tiles = SIMD2(
            Self.tiles(around: 2 * .pi * (radius - thickness), sides: sides),
            Self.tiles(around: .pi * (thickness + size.y / 2), sides: around))
        addFacets(SIMD2(sides, around), tiles: tiles) { corner in
            let inward = 1 - thickness / radius * (1 - cos(angles[corner.y]))
            return middle + (ring[corner.x % sides] - middle) * inward + .up * (size.y / 2 * (1 + sin(angles[corner.y]) / highest))
        }
    }

    // MARK: Closing seams

    /// The mesh, with corners added wherever one patch ends in the middle of another one's side.
    var finished: Mesh {
        var mesh = Mesh(vertices: vertices, faces: faces)
        for _ in 0..<16 {
            let borders = EdgeTable(mesh).borders
            let ends = Set(borders.flatMap { [$0.a, $0.b] }).sorted()
            var cut = Mesh.Cut()
            for edge in borders {
                let a = mesh.position(edge.a), way = mesh.position(edge.b) - a
                let places = ends.compactMap { vertex -> Float? in
                    guard vertex != edge.a, vertex != edge.b else { return nil }
                    let offset = mesh.position(vertex) - a, place = dot(offset, way) / dot(way, way)
                    let isBetween = place > 1e-3 && place < 1 - 1e-3 && simd_distance(offset, way * place) < Mesh.weldDistance / 2
                    return isBetween ? place : nil
                }
                if let place = places.min(by: { abs($0 - 0.5) < abs($1 - 0.5) }) { cut.places[edge] = place }
            }
            guard !cut.places.isEmpty else { break }
            mesh.apply(cut)
            mesh.weld()
        }
        return mesh
    }
}
