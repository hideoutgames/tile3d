import Foundation
import simd
@testable import Tile3D

/// A place on the tile set, in tiles, and how far into the tile to start, in pixels.
struct Skin {
    var column: Int
    var row: Int
    var dx = 0
    var dy = 0

    init(_ column: Int, _ row: Int, _ dx: Int = 0, _ dy: Int = 0) { (self.column, self.row, self.dx, self.dy) = (column, row, dx, dy) }
}

/// Builds models out of tiles. All positions are whole sheet pixels, so everything ends up on the pixel grid.
struct Sculptor {
    typealias Point = SIMD3<Float>
    var mesh = Mesh()
    var sheet = Sheet.tileSet.id
    static let pixel: Float = 1 / 16

    // MARK: Flat pieces

    /// A piece with corners from the bottom left, counterclockwise as seen from outside, showing an area of the sheet.
    mutating func quad(_ corners: [Point], x: Int, y: Int, width: Int, height: Int, isMirrored: Bool = false) {
        var (left, right) = (Float(x), Float(x + width))
        if isMirrored { swap(&left, &right) }
        let top = Float(y), bottom = Float(y + height)
        let uv = [SIMD2(left, bottom), SIMD2(right, bottom), SIMD2(right, top), SIMD2(left, top)]
        guard corners.count == 4 else { return add(corners, Array(uv.prefix(corners.count))) }
        add(corners, uv)
    }

    mutating func add(_ corners: [Point], _ uv: [SIMD2<Float>]) {
        mesh.setFace(corners.map { $0 * Self.pixel }, uv: uv, sheet: sheet)
    }

    /// A flat rectangle that is cut along the borders of the tiles it shows. `origin` is its bottom left corner.
    mutating func panel(_ origin: Point, right: Point, up: Point, width: Int, height: Int, isMirrored: Bool = false, skin: (_ column: Int, _ row: Int) -> Skin?) {
        var row = 0, top = height
        while top > 0 {
            var column = 0, left = 0, tall = 16
            while left < width {
                var wide = 16
                if let skin = skin(column, row) {
                    wide = min(16 - skin.dx, width - left)
                    tall = min(16 - skin.dy, top)
                    let low = origin + right * Float(left) + up * Float(top - tall)
                    quad([low, low + right * Float(wide), low + right * Float(wide) + up * Float(tall), low + up * Float(tall)],
                         x: skin.column * 16 + skin.dx, y: skin.row * 16 + skin.dy, width: wide, height: tall, isMirrored: isMirrored)
                }
                left += wide
                column += 1
            }
            top -= tall
            row += 1
        }
    }

    /// Any convex shape on a flat surface, cut into the cells of one tile that repeats. Points are measured from `origin`.
    mutating func shape(_ points: [SIMD2<Float>], origin: Point, right: Point, up: Point, skin: Skin) {
        func clip(_ points: [SIMD2<Float>], axis: Int, at limit: Float, keepsAbove: Bool) -> [SIMD2<Float>] {
            points.indices.flatMap { index -> [SIMD2<Float>] in
                let a = points[index], b = points[(index + 1) % points.count]
                func isInside(_ p: SIMD2<Float>) -> Bool { keepsAbove ? p[axis] >= limit : p[axis] <= limit }
                var out = isInside(a) ? [a] : []
                if isInside(a) != isInside(b), a[axis] != limit, b[axis] != limit { out.append(simd_mix(a, b, SIMD2(repeating: (limit - a[axis]) / (b[axis] - a[axis])))) }
                return out
            }
        }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max)
        for row in Int((low.y / 16).rounded(.down))..<Int((high.y / 16).rounded(.up)) {
            for column in Int((low.x / 16).rounded(.down))..<Int((high.x / 16).rounded(.up)) {
                let base = SIMD2(Float(column), Float(row)) * 16
                var part = clip(points, axis: 0, at: base.x, keepsAbove: true)
                for (axis, limit, above) in [(0, base.x + 16, false), (1, base.y, true), (1, base.y + 16, false)] where part.count > 2 {
                    part = clip(part, axis: axis, at: limit, keepsAbove: above)
                }
                guard part.count > 2 else { continue }
                func place(_ p: SIMD2<Float>) -> (Point, SIMD2<Float>) {
                    let inside = p - base
                    return (origin + right * p.x + up * p.y, SIMD2(Float(skin.column * 16) + inside.x, Float(skin.row * 16 + 16) - inside.y))
                }
                var index = 1
                while index < part.count - 1 {
                    let picked = index + 2 < part.count ? [part[0], part[index], part[index + 1], part[index + 2]] : [part[0], part[index], part[index + 1]]
                    let placed = picked.map(place)
                    add(placed.map(\.0), placed.map(\.1))
                    index += picked.count - 2
                }
            }
        }
    }

    // MARK: Solid pieces

    static func axes(_ side: BlockSide) -> (right: Point, up: Point) {
        let c = side.corners
        return (c[1] - c[0], c[3] - c[0])
    }

    /// A box that shows tiles in their real size. Sides without a skin stay open.
    mutating func box(_ corner: Point, _ size: Point, skins: (BlockSide) -> Skin?) {
        for side in BlockSide.allCases {
            guard let skin = skins(side) else { continue }
            let (right, up) = Self.axes(side)
            panel(corner + side.corners[0] * size, right: right, up: up,
                  width: Int(dot(simd_abs(right), size)), height: Int(dot(simd_abs(up), size))) { column, row in
                Skin(skin.column, skin.row, column == 0 ? skin.dx : 0, row == 0 ? skin.dy : 0)
            }
        }
    }

    mutating func box(_ corner: Point, _ size: Point, _ skin: Skin, without open: Set<BlockSide> = []) {
        box(corner, size) { open.contains($0) ? nil : skin }
    }

    /// A box whose top is smaller or larger than its bottom. The sides show a strip in the middle of a tile.
    mutating func taper(_ center: Point, bottom: SIMD2<Float>, top: SIMD2<Float>, height: Float, lean: SIMD2<Float> = .zero, skin: Skin, cap: Skin? = nil, base: Skin? = nil) {
        func corner(_ unit: Point) -> Point {
            let size = unit.y > 0.5 ? top : bottom, shift = unit.y > 0.5 ? lean : .zero
            return center + Point((unit.x - 0.5) * size.x + shift.x, unit.y * height, (unit.z - 0.5) * size.y + shift.y)
        }
        for side in BlockSide.allCases {
            let skin = side == .top ? cap : side == .bottom ? base : skin
            if let skin { face(side.corners.map(corner), skin) }
        }
    }

    /// A flat frame that lies on top of walls, showing one line of pixels.
    mutating func rim(from low: SIMD2<Float>, to high: SIMD2<Float>, y: Float, inset: Float, x: Int, line: Int) {
        let outer = [Point(low.x, y, high.y), Point(high.x, y, high.y), Point(high.x, y, low.y), Point(low.x, y, low.y)]
        let inner = [Point(low.x + inset, y, high.y - inset), Point(high.x - inset, y, high.y - inset), Point(high.x - inset, y, low.y + inset), Point(low.x + inset, y, low.y + inset)]
        for side in 0..<4 {
            let next = (side + 1) % 4
            // Every side reads from outside, so the picture turns with it.
            face([outer[side], outer[next], inner[next], inner[side]], Skin(x / 16, line / 16, x % 16, line % 16), along: outer[next] - outer[side])
        }
    }

    /// A piece that finds the texture for every corner on its own.
    mutating func map(_ corners: [Point], uv: (Point) -> SIMD2<Float>) { add(corners, corners.map(uv)) }

    /// A level piece that shows the part of a picture right below it.
    mutating func level(_ corners: [Point], tile: Skin, scale: Float = 1) {
        map(corners) { SIMD2(Float(tile.column * 16) + 8 + $0.x * scale, Float(tile.row * 16) + 8 + $0.z * scale) }
    }

    /// Two crossed pieces with a cut out picture, for plants.
    mutating func plant(_ foot: Point, _ skin: Skin, turned: Bool = false) {
        let angle: Float = turned ? 0.35 : .pi / 4, a = Point(cos(angle), 0, sin(angle)) * 8, b = Point(-a.z, 0, a.x)
        for side in [a, b] {
            quad([foot - side, foot + side, foot + side + Point(0, 16, 0), foot - side + Point(0, 16, 0)],
                 x: skin.column * 16, y: skin.row * 16, width: 16, height: 16)
        }
    }

    // MARK: Whole tiles

    /// The outside of a pile of blocks. Hidden sides are left out.
    mutating func blocks(_ cells: Set<SIMD3<Int>>, at origin: Point = .zero, skin: (SIMD3<Int>, BlockSide) -> Skin?) {
        func key(_ cell: SIMD3<Int>) -> [Int] { [cell.y, cell.z, cell.x] }
        for cell in cells.sorted(by: { key($0).lexicographicallyPrecedes(key($1)) }) {
            for side in BlockSide.allCases {
                let (right, up) = Self.axes(side)
                let outward = cross(right, up)
                guard !cells.contains(cell &+ SIMD3(Int(outward.x), Int(outward.y), Int(outward.z))), let skin = skin(cell, side) else { continue }
                let corner = origin + Point(Float(cell.x), Float(cell.y), Float(cell.z)) * 16
                quad(side.corners.map { corner + $0 * 16 }, x: skin.column * 16, y: skin.row * 16, width: 16, height: 16)
            }
        }
    }

    /// Cuts off everything below the ground and closes the shape there.
    mutating func flattenFoot() {
        shift { SIMD3($0.x, max($0.y, 0), $0.z) }
        dropCollapsedTiles()
    }

    /// Removes tiles that lost their surface because their corners ended up in one place or on one line.
    mutating func dropCollapsedTiles() {
        mesh.weld()
        mesh.removeFaces(Set(mesh.faces.indices.filter { mesh.normal(of: $0) == .zero }))
    }

    /// Moves shared corners by whole pixels.
    mutating func shift(_ change: (Point) -> Point) {
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            vertex.position = (change(vertex.position / Self.pixel)).rounded(.toNearestOrAwayFromZero) * Self.pixel
        }
    }

    /// Adds another piece at a place, turned around the vertical axis by quarters.
    mutating func add(_ other: Sculptor, at place: Point = .zero, quarters: Int = 0) {
        var copy = other.mesh
        copy.updateVertices(copy.vertices.indices) { _, vertex in vertex.position = Self.turned(vertex.position, by: quarters) + place * Self.pixel }
        mesh.append(copy)
    }

    func moved(_ way: Point) -> Sculptor {
        var copy = Sculptor()
        copy.add(self, at: way)
        return copy
    }

    /// Any angle around the vertical axis, counterclockwise as seen from above.
    func rotated(_ angle: Float) -> Sculptor {
        var copy = self
        let turn = simd_quatf(angle: angle, axis: Point(0, 1, 0))
        copy.mesh.updateVertices(copy.mesh.vertices.indices) { _, vertex in vertex.position = turn.act(vertex.position) }
        return copy
    }

    static func turned(_ point: Point, by quarters: Int) -> Point {
        (0..<(quarters % 4 + 4) % 4).reduce(point) { p, _ in Point(p.z, p.y, -p.x) }
    }
}

extension UUID {
    /// The same name always gives the same id, so files only change when a model does.
    init(named name: String) {
        var dice = Dice(name.utf8.reduce(5381) { $0 &* 33 &+ UInt64($1) })
        let bytes = (0..<16).map { _ in UInt8(dice.roll(0...255)) }
        self = NSUUID(uuidBytes: bytes) as UUID
    }
}

/// Numbers that look random and are the same every time.
struct Dice {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }

    mutating func roll(_ range: ClosedRange<Int>) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return range.lowerBound + Int(state % UInt64(range.count))
    }

    /// Depends on the place only, so corners at the same spot move together.
    static func at(_ p: SIMD3<Float>, _ range: ClosedRange<Int>, salt: UInt64 = 0) -> Float {
        var dice = Dice(UInt64(bitPattern: Int64(p.x * 73 + p.y * 9151 + p.z * 130_003)) &+ salt &* 7919 &+ 12345)
        _ = dice.roll(0...9)
        return Float(dice.roll(range))
    }
}
