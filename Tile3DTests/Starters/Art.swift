import simd
@testable import Tile3D

/// A place on the tile set, in pixels from its top left corner, and how the picture lies on a surface.
struct Art {
    var x: Int
    var y: Int
    /// Quarter turns to the left.
    var turns = 0
    var isMirrored = false

    init(_ x: Int, _ y: Int, turns: Int = 0, isMirrored: Bool = false) { (self.x, self.y, self.turns, self.isMirrored) = (x, y, turns, isMirrored) }

    init(_ skin: Skin) { self.init(skin.column * 16 + skin.dx, skin.row * 16 + skin.dy) }

    /// A place in the rows that were drawn for the room.
    static func room(_ column: Int, _ row: Int, _ dx: Int = 0, _ dy: Int = 0) -> Art { Art(column * 16 + dx, 384 + row * 16 + dy) }

    func moved(_ x: Int, _ y: Int) -> Art { Art(self.x + x, self.y + y, turns: turns, isMirrored: isMirrored) }
    func turned(_ turns: Int = 1) -> Art { Art(x, y, turns: (self.turns + turns) % 4, isMirrored: isMirrored) }
    func mirrored(_ isMirrored: Bool = true) -> Art { Art(x, y, turns: turns, isMirrored: isMirrored) }
}

/// The pictures that were drawn for the room.
extension Art {
    // Fire and light
    static let dish = room(2, 0), brass = room(2, 0, 5), wax = room(2, 0, 11), waxTop = room(2, 0, 13), soot = room(3, 0)
    static let embers = room(2, 3), ash = room(2, 3, 0, 9), logEnd = room(3, 3), bark = room(4, 5), glow = room(0, 6)
    static let lantern = room(7, 3), lanternPlate = room(7, 3, 0, 8), iron = Art(Skin(3, 9, 4, 9)), spark = Art(Skin(6, 18, 10, 9))
    // Stone and clay
    static let lintel = room(2, 4), keystone = room(2, 4, 0, 4), trim = room(2, 4, 0, 10), slabEdge = room(0, 4, 0, 13), edge = room(0, 4)
    static let pot = room(5, 4), potRim = room(5, 4, 0, 6), chimneyPot = room(6, 4), chimneyPotTop = room(6, 4, 0, 5)
    // Cloth
    static let rug = room(6, 0), quilt = room(0, 2), pillow = room(2, 2), pillowSide = room(2, 2, 0, 6), linen = room(2, 6)
    static let curtain = room(3, 2), curtainEnd = room(3, 2, 7), valance = room(3, 2, 0, 11), cushion = room(6, 1, 0, 6), scarf = room(5, 6), runner = room(7, 4), runnerEnd = room(7, 4, 8)
    // Things
    /// Five covers next to each other, 5 pixels wide
    static let spines = room(4, 2), covers = room(4, 2, 0, 8), pages = room(5, 2, 9, 8), openBook = room(5, 6, 5)
    static let landscape = room(6, 2), portrait = room(6, 2, 0, 9), heart = room(3, 3, 9)
    static let jug = room(7, 2), jugTop = room(7, 2, 5), jar = room(7, 2, 10), jarTop = room(7, 2, 10, 5), mug = room(7, 2, 5, 5), mugTop = room(7, 2, 5, 10)
    static let bowl = room(7, 2, 0, 5), bowlTop = room(7, 2, 0, 8)
    // Walls
    static let plasters = [room(5, 5), room(5, 5).mirrored(), room(6, 5), room(6, 5).mirrored(), Art(Tile.plaster(1, 1))], bareBricks = room(0, 7), sunflower = room(2, 7)
    static let brace = room(7, 6), floor = room(4, 0)
}

/// Kinds of wood on the sheet, with a strip for every thickness.
struct Wood {
    let base: Art
    /// Wide boards, one tile large.
    let boards: Art
    let end: Art

    /// Light, for furniture.
    static let warm = Wood(base: .room(0, 1), boards: Art(Tile.planks), end: .room(3, 3, 0, 8))
    /// Dark, for beams.
    static let dark = Wood(base: .room(2, 1), boards: Art(Tile.darkPlanks), end: .room(3, 3, 8, 8))

    func strip(_ thickness: Int) -> Art {
        switch thickness {
        case 1: base.moved(0, 1)
        case 2: base.moved(0, 13)
        case 3: base.moved(0, 10)
        case 4: base.moved(0, 6)
        default: base
        }
    }
}

extension Sculptor {
    // MARK: Pictures

    /// A flat rectangle that shows the sheet pixel by pixel. It is cut where its picture runs on into the next tile.
    mutating func picture(_ origin: Point, right: Point, up: Point, width: Int, height: Int, _ art: Art) {
        guard width > 0, height > 0 else { return }
        if art.turns != 0 {
            // The right side of the picture points up on the surface.
            return picture(origin + right * Float(width), right: up, up: -right, width: height, height: width, Art(art.x, art.y, turns: art.turns - 1, isMirrored: art.isMirrored))
        }
        func pieces(_ start: Int, _ length: Int) -> [Range<Int>] {
            var result: [Range<Int>] = [], at = start
            while at < start + length {
                let end = min((at / 16 + 1) * 16, start + length)
                result.append(at..<end)
                at = end
            }
            return result
        }
        for rows in pieces(art.y, height) {
            for columns in pieces(art.x, width) {
                let left = art.isMirrored ? art.x + width - columns.upperBound : columns.lowerBound - art.x
                let low = origin + right * Float(left) + up * Float(art.y + height - rows.upperBound)
                let wide = right * Float(columns.count), tall = up * Float(rows.count)
                quad([low, low + wide, low + wide + tall, low + tall], x: columns.lowerBound, y: rows.lowerBound, width: columns.count, height: rows.count, isMirrored: art.isMirrored)
            }
        }
    }

    /// A box with a picture of its own on each side. Sides without one stay open.
    mutating func box(_ corner: Point, _ size: Point, art: (BlockSide) -> Art?) {
        for side in BlockSide.allCases {
            guard let art = art(side) else { continue }
            let plane = Plane(side, corner, size)
            picture(plane.origin, right: plane.right, up: plane.up, width: plane.width, height: plane.height, art)
        }
    }

    /// The same picture around all upright sides, and others for the top and the bottom.
    mutating func box(_ corner: Point, _ size: Point, around: Art, top: Art? = nil, bottom: Art? = nil, without open: Set<BlockSide> = []) {
        box(corner, size) { side in
            guard !open.contains(side) else { return nil }
            return side == .top ? top : side == .bottom ? bottom : around
        }
    }

    private struct Plane {
        let origin: Point, right: Point, up: Point
        let width: Int, height: Int

        init(_ side: BlockSide, _ corner: Point, _ size: Point) {
            (right, up) = Sculptor.axes(side)
            origin = corner + side.corners[0] * size
            (width, height) = (Int(dot(simd_abs(right), size)), Int(dot(simd_abs(up), size)))
        }
    }

    // MARK: Wood

    /// A piece of wood with the grain along its longest side. It looks a little different everywhere.
    mutating func beam(_ corner: Point, _ size: Point, _ wood: Wood = .warm, without open: Set<BlockSide> = []) {
        var dice = Dice(UInt64(bitPattern: Int64(corner.x * 71 + corner.y * 913 + corner.z * 5171)) &+ 77)
        let grain = size.max()
        for side in BlockSide.allCases where !open.contains(side) {
            let plane = Plane(side, corner, size), wide = Float(plane.width), tall = Float(plane.height)
            // Rings show where the grain points at the viewer.
            if max(wide, tall) < grain, max(wide, tall) <= 8 {
                picture(plane.origin, right: plane.right, up: plane.up, width: plane.width, height: plane.height, wood.end)
                continue
            }
            let isUpright = tall > wide, long = max(plane.width, plane.height), thick = min(plane.width, plane.height)
            let along = isUpright ? plane.up : plane.right, across = isUpright ? plane.right : plane.up
            if thick > 6 {
                for start in stride(from: 0, to: long, by: 16) {
                    for edge in stride(from: 0, to: thick, by: 16) {
                        let length = min(16, long - start), depth = min(16, thick - edge)
                        picture(plane.origin + along * Float(start) + across * Float(edge), right: plane.right, up: plane.up, width: isUpright ? depth : length, height: isUpright ? length : depth,
                                wood.boards.mirrored(dice.roll(0...1) == 1).turned(isUpright ? 1 : 0))
                    }
                }
                continue
            }
            var done = 0
            while done < long {
                let start = done == 0 ? dice.roll(0...15) : 0, length = min(long - done, 32 - start)
                picture(plane.origin + along * Float(done), right: plane.right, up: plane.up, width: isUpright ? thick : length, height: isUpright ? length : thick,
                        wood.strip(thick).moved(start, 0).mirrored(dice.roll(0...1) == 1).turned(isUpright ? 1 : 0))
                done += length
            }
        }
    }

    /// White cloth on every side of a box.
    mutating func linen(_ corner: Point, _ size: Point, without open: Set<BlockSide>) {
        for side in BlockSide.allCases where !open.contains(side) {
            let plane = Plane(side, corner, size)
            wall(plane.origin, right: plane.right, up: plane.up, width: plane.width, height: plane.height) { column, _ in .linen.mirrored(column % 2 == 1) }
        }
    }

    // MARK: Walls

    /// A wall of tiles with openings, which are measured from the bottom left corner like everything else.
    mutating func wall(_ origin: Point, right: Point, up: Point = .up, width: Int, height: Int, openings: [PixelRect] = [], art: (_ column: Int, _ row: Int) -> Art) {
        for row in 0..<(height + 15) / 16 {
            for column in 0..<(width + 15) / 16 {
                let cell = PixelRect(x: column * 16, y: row * 16, width: min(16, width - column * 16), height: min(16, height - row * 16)), whole = art(column, row)
                for piece in cell.without(openings) {
                    // Rows of the sheet count down, those of the wall count up.
                    let left = piece.x - cell.x, low = piece.y - cell.y
                    picture(origin + right * Float(piece.x) + up * Float(piece.y), right: right, up: up, width: piece.width, height: piece.height,
                            whole.moved(whole.isMirrored ? 16 - left - piece.width : left, 16 - low - piece.height))
                }
            }
        }
    }
}

private extension PixelRect {
    /// What is left of an area around some openings.
    func without(_ openings: [PixelRect]) -> [PixelRect] {
        openings.reduce([self]) { rest, hole in rest.flatMap { $0.without(hole) } }
    }

    private func without(_ hole: PixelRect) -> [PixelRect] {
        let left = max(x, hole.x), right = min(maxX, hole.maxX), low = max(y, hole.y), high = min(maxY, hole.maxY)
        guard left < right, low < high else { return [self] }
        return [
            PixelRect(x: x, y: y, width: width, height: low - y), PixelRect(x: x, y: high, width: width, height: maxY - high),
            PixelRect(x: x, y: low, width: left - x, height: high - low), PixelRect(x: right, y: low, width: maxX - right, height: high - low)
        ].filter { !$0.isEmpty }
    }
}
