import Foundation
import simd

/// Ready made shapes that are drawn as a footprint and then pulled up.
nonisolated enum SolidKind: String, CaseIterable, Sendable {
    case box, ramp, stairs, roof, pyramid, cylinder, cone, sphere, arch

    /// How finely round shapes and stairs can be divided. Nil when there is nothing to divide.
    var detail: ClosedRange<Int>? {
        switch self {
        case .cylinder, .cone: 3...32
        case .arch: 2...16
        case .sphere: 1...6
        case .stairs: 1...8
        case .box, .ramp, .roof, .pyramid: nil
        }
    }

    var standardDetail: Int {
        switch self {
        case .arch: 6
        case .sphere, .stairs: 2
        default: 8
        }
    }

    /// Whether turning the shape changes anything.
    var hasDirection: Bool { [.ramp, .stairs, .roof, .arch].contains(self) }
}

/// A shape with its size in tiles, ready to become a mesh.
nonisolated struct Solid: Sendable, Equatable {
    var kind: SolidKind
    /// The corner with the lowest coordinates, in space.
    var origin: SIMD3<Float>
    /// Width, height and depth in tiles.
    var size: SIMD3<Float>
    /// Sides of a cylinder or cone, segments of an arch, steps per tile of height, or cuts along a quarter of a sphere.
    var detail: Int
    /// Quarter turns counterclockwise as seen from above.
    var turns = 0

    /// The number that people count: sides, segments or steps.
    var count: Int {
        switch kind {
        case .stairs: max(Int((size.y * Float(detail)).rounded()), 1)
        case .sphere: detail * 4
        default: detail
        }
    }

    func mesh(brush: TileBrush, sheet: Sheet, tileLength: Float) -> Mesh {
        // Shapes are built facing the front and then turned, so width and depth may trade places.
        let local = turns % 2 == 0 ? size : SIMD3(size.z, size.y, size.x)
        var builder = SolidBuilder(brush: brush, sheet: sheet.id, tileSize: sheet.tileSize)
        switch kind {
        case .box: builder.addBox(local)
        case .ramp: builder.addRamp(local)
        case .stairs: builder.addStairs(local, count: count)
        case .roof: builder.addRoof(local)
        case .pyramid: builder.addPyramid(local)
        case .cylinder: builder.addCylinder(local, sides: detail)
        case .cone: builder.addCone(local, sides: detail)
        case .sphere: builder.addSphere(local, cuts: detail)
        case .arch: builder.addArch(local, segments: detail)
        }
        var mesh = builder.finished
        // Quarter turns by hand keep every coordinate exact.
        let turns = (turns % 4 + 4) % 4, size = size, origin = origin
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            let p = vertex.position
            let turned = switch turns {
            case 1: SIMD3(p.z, p.y, size.z - p.x)
            case 2: SIMD3(size.x - p.x, p.y, size.z - p.z)
            case 3: SIMD3(size.x - p.z, p.y, p.x)
            default: p
            }
            vertex.position = origin + turned * tileLength
        }
        return mesh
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

        func callAsFunction(_ point: SIMD2<Float>) -> SIMD3<Float> { origin + right * point.x + up * point.y }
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

    /// Adds a convex counterclockwise outline.
    mutating func add(_ outline: [SIMD2<Float>], on patch: Patch) {
        let low = outline.dropFirst().reduce(outline[0], simd_min) + 1e-3, high = outline.dropFirst().reduce(outline[0], simd_max) - 1e-3
        for y in Int(low.y.rounded(.down))...Int(max(low.y, high.y).rounded(.down)) {
            for x in Int(low.x.rounded(.down))...Int(max(low.x, high.x).rounded(.down)) {
                let base = SIMD2(Float(x), Float(y))
                var piece = Self.clip(outline, axis: 0, limit: base.x, keepsLess: false)
                piece = Self.clip(piece, axis: 0, limit: base.x + 1, keepsLess: true)
                piece = Self.clip(piece, axis: 1, limit: base.y, keepsLess: false)
                piece = Self.clip(piece, axis: 1, limit: base.y + 1, keepsLess: true)
                let noise = brush.noise(at: patch(base + 0.5))
                var corners: [FaceCorner] = []
                for point in piece {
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

    private mutating func add(_ width: ClosedRange<Float>, _ height: ClosedRange<Float>, on patch: Patch) {
        guard width.upperBound - width.lowerBound > 1e-3, height.upperBound - height.lowerBound > 1e-3 else { return }
        add([SIMD2(width.lowerBound, height.lowerBound), SIMD2(width.upperBound, height.lowerBound),
             SIMD2(width.upperBound, height.upperBound), SIMD2(width.lowerBound, height.upperBound)], on: patch)
    }

    // MARK: Sides of a box

    private func front(_ size: SIMD3<Float>, z: Float? = nil) -> Patch { Patch(origin: SIMD3(0, 0, z ?? size.z), right: .right, up: .up) }
    private func back(_ size: SIMD3<Float>) -> Patch { Patch(origin: SIMD3(size.x, 0, 0), right: -.right, up: .up, side: .back) }
    private func right(_ size: SIMD3<Float>) -> Patch { Patch(origin: SIMD3(size.x, 0, size.z), right: -.forward, up: .up, side: .right) }
    private func left(_ size: SIMD3<Float>) -> Patch { Patch(origin: .zero, right: .forward, up: .up, side: .left) }
    private func top(_ size: SIMD3<Float>, y: Float? = nil) -> Patch { Patch(origin: SIMD3(0, y ?? size.y, size.z), right: .right, up: -.forward, side: .top) }
    private func bottom() -> Patch { Patch(origin: .zero, right: .right, up: .forward, side: .bottom) }

    // MARK: Shapes

    mutating func addBox(_ size: SIMD3<Float>) {
        add(0...size.x, 0...size.y, on: front(size))
        add(0...size.x, 0...size.y, on: back(size))
        add(0...size.z, 0...size.y, on: right(size))
        add(0...size.z, 0...size.y, on: left(size))
        add(0...size.x, 0...size.z, on: top(size))
        add(0...size.x, 0...size.z, on: bottom())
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
        add(0...size.x, 0...size.z, on: bottom())
    }

    mutating func addStairs(_ size: SIMD3<Float>, count: Int) {
        let rise = size.y / Float(count), run = size.z / Float(count)
        for step in 0..<count {
            let low = Float(step), high = low + 1
            add(0...size.x, low * rise...high * rise, on: front(size, z: size.z - low * run))
            add(0...size.x, low * run...high * run, on: top(size, y: high * rise))
            add(low * run...high * run, 0...high * rise, on: right(size))
            add(size.z - high * run...size.z - low * run, 0...high * rise, on: left(size))
        }
        add(0...size.x, 0...size.y, on: back(size))
        add(0...size.x, 0...size.z, on: bottom())
    }

    /// Two slopes that meet in a ridge from left to right.
    mutating func addRoof(_ size: SIMD3<Float>) {
        let rows = Self.rows(height: size.y, run: size.z / 2)
        add(0...size.x, 0...rows, on: Patch(
            origin: SIMD3(0, 0, size.z), right: .right, up: SIMD3(0, size.y, -size.z / 2) / rows, side: .top))
        add(0...size.x, 0...rows, on: Patch(
            origin: SIMD3(size.x, 0, 0), right: -.right, up: SIMD3(0, size.y, size.z / 2) / rows, side: .top))
        for side in [right(size), left(size)] {
            // A seam below the ridge keeps both halves mirror images of each other.
            add([SIMD2(0, 0), SIMD2(size.z / 2, 0), SIMD2(size.z / 2, size.y)], on: side)
            add([SIMD2(size.z / 2, 0), SIMD2(size.z, 0), SIMD2(size.z / 2, size.y)], on: side)
        }
        add(0...size.x, 0...size.z, on: bottom())
    }

    mutating func addPyramid(_ size: SIMD3<Float>) {
        let tip = SIMD3(size.x / 2, size.y, size.z / 2)
        let rows = max(simd_length(SIMD2(size.y, min(size.x, size.z) / 2)).rounded(), 1)
        for (patch, width) in [(front(size), size.x), (back(size), size.x), (right(size), size.z), (left(size), size.z)] {
            let up = (tip - patch.origin - patch.right * width / 2) / rows
            add([SIMD2(0, 0), SIMD2(width, 0), SIMD2(width / 2, rows)], on: Patch(origin: patch.origin, right: patch.right, up: up, side: patch.side))
        }
        add(0...size.x, 0...size.z, on: bottom())
    }

    /// Points around an ellipse that touches the footprint, counterclockwise from above, with a flat side at the front.
    private static func ring(_ size: SIMD3<Float>, sides: Int) -> [SIMD3<Float>] {
        let points = (0..<sides).map { side in
            let angle = (Float(side) - 0.5) / Float(sides) * 2 * .pi
            return SIMD3(sin(angle), 0, cos(angle))
        }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max)
        return points.map { ($0 - low) / simd_max(high - low, SIMD3(1e-5, 1, 1e-5)) * SIMD3(size.x, 0, size.z) }
    }

    /// How many tiles go around a shape, so that they meet without a seam and pixels stay close to square.
    private static func tiles(around length: Float, sides: Int) -> Int {
        let shares = (1...sides).filter { sides % $0 == 0 } + (2...max(Int(length) + 2, 2)).map { $0 * sides }
        return shares.min { abs(log(Float($0) / max(length, 0.1))) < abs(log(Float($1) / max(length, 0.1))) }!
    }

    /// The part of a tile that each side of a round shape shows.
    private static func share(of ring: [SIMD3<Float>]) -> Float {
        let length = ring.indices.reduce(0) { $0 + simd_distance(ring[$1], ring[($1 + 1) % ring.count]) }
        return Float(tiles(around: length, sides: ring.count)) / Float(ring.count)
    }

    mutating func addCylinder(_ size: SIMD3<Float>, sides: Int) {
        let ring = Self.ring(size, sides: sides), share = Self.share(of: ring)
        for side in 0..<sides {
            let a = ring[side], right = (ring[(side + 1) % sides] - a) / share, start = Float(side) * share
            add(start...start + share, 0...size.y, on: Patch(origin: a - right * start, right: right, up: .up))
        }
        add(ring.map { SIMD2($0.x, size.z - $0.z) }, on: top(size))
        add(ring.reversed().map { SIMD2($0.x, $0.z) }, on: bottom())
    }

    mutating func addCone(_ size: SIMD3<Float>, sides: Int) {
        let ring = Self.ring(size, sides: sides), share = Self.share(of: ring), tip = SIMD3(size.x / 2, size.y, size.z / 2)
        let rows = max(simd_length(SIMD2(size.y, min(size.x, size.z) / 2)).rounded(), 1)
        for side in 0..<sides {
            let a = ring[side], b = ring[(side + 1) % sides], start = Float(side) * share
            let right = (b - a) / share, up = (tip - (a + b) / 2) / rows
            add([SIMD2(start, 0), SIMD2(start + share, 0), SIMD2(start + share / 2, rows)], on: Patch(origin: a - right * start, right: right, up: up))
        }
        add(ring.reversed().map { SIMD2($0.x, $0.z) }, on: bottom())
    }

    /// A cube whose sides are cut and pushed out until they are round, so that tiles have about the same size everywhere.
    mutating func addSphere(_ size: SIMD3<Float>, cuts: Int) {
        let cube = SIMD3<Float>(1, 1, 1)
        let tiles = Self.tiles(around: Float.pi / 4 * (size.x + size.y + size.z) / 3, sides: cuts), cells = max(cuts, tiles)
        func round(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let warped = (point * 2 - 1) * .pi / 4
            return simd_normalize(SIMD3(tan(warped.x), tan(warped.y), tan(warped.z)))
        }
        // An odd number of cuts has no corner in the middle of a side, so the shape is stretched to its full size.
        let middle = Float(cuts / 2) / Float(cuts)
        let reach = round(SIMD3(middle, middle, 1)).z
        for patch in [front(cube), back(cube), right(cube), left(cube), top(cube), bottom()] {
            /// Large facets stay flat when they are cut into tiles.
            func place(_ cell: SIMD2<Int>) -> SIMD3<Float> {
                let spot = SIMD2(Float(cell.x), Float(cell.y)) / Float(cells) * Float(cuts)
                let low = simd_min(spot.rounded(.down), SIMD2(repeating: Float(cuts - 1))), share = spot - low
                func corner(_ x: Float, _ y: Float) -> SIMD3<Float> { round(patch((low + SIMD2(x, y)) / Float(cuts))) }
                let lower = simd_mix(corner(0, 0), corner(1, 0), SIMD3(repeating: share.x))
                let upper = simd_mix(corner(0, 1), corner(1, 1), SIMD3(repeating: share.x))
                return (simd_mix(lower, upper, SIMD3(repeating: share.y)) / reach + 1) / 2 * size
            }
            for y in 0..<cells {
                for x in 0..<cells {
                    let base = SIMD2(x * tiles / cells, y * tiles / cells)
                    let noise = brush.noise(at: patch(SIMD2(Float(base.x), Float(base.y)) + 0.5))
                    let corners = [SIMD2(x, y), SIMD2(x + 1, y), SIMD2(x + 1, y + 1), SIMD2(x, y + 1)].map { cell in
                        let shown = SIMD2(Float(cell.x), Float(cell.y)) * Float(tiles) / Float(cells) - SIMD2(Float(base.x), Float(base.y))
                        return FaceCorner(
                            vertex: vertex(place(cell)),
                            uv: brush.pixel(cell: brush.cell(base, on: patch.side), at: shown, tileSize: tileSize, noise: noise), tint: .white)
                    }
                    faces.append(Face(corners, sheet: sheet))
                }
            }
        }
    }

    /// A wall with a round opening from front to back.
    mutating func addArch(_ size: SIMD3<Float>, segments: Int) {
        let post = size.x >= 3 ? 1 : size.x / 4
        let crown = min(post, size.y / 3), radius = size.x / 2 - post
        let rise = min(radius, size.y - crown), spring = size.y - crown - rise
        let arc = (0...segments).map { segment in
            let angle = Float.pi * (1 - Float(segment) / Float(segments))
            return SIMD2(size.x / 2 + radius * cos(angle), spring + rise * sin(angle))
        }
        for (patch, isMirrored) in [(front(size), false), (back(size), true)] {
            func place(_ outline: [SIMD2<Float>]) -> [SIMD2<Float>] {
                isMirrored ? outline.reversed().map { SIMD2(size.x - $0.x, $0.y) } : outline
            }
            add(place([SIMD2(0, 0), SIMD2(post, 0), SIMD2(post, size.y), SIMD2(0, size.y)]), on: patch)
            add(place([SIMD2(size.x - post, 0), SIMD2(size.x, 0), SIMD2(size.x, size.y), SIMD2(size.x - post, size.y)]), on: patch)
            for (a, b) in zip(arc, arc.dropFirst()) { add(place([a, b, SIMD2(b.x, size.y), SIMD2(a.x, size.y)]), on: patch) }
        }

        // The inside shows whole tiles along its way from one foot to the other.
        let path = [SIMD2(post, 0)] + arc + [SIMD2(size.x - post, 0)]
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
        add(0...post, 0...size.z, on: bottom())
        add(size.x - post...size.x, 0...size.z, on: bottom())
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
