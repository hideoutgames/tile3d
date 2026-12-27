import Foundation
import simd

/// What a part of a level shows: one tile of a sheet, or several that repeat along a wall.
nonisolated struct LevelPaint: Hashable, Codable, Sendable {
    var sheet: UUID
    /// The upper left corner on the sheet, in pixels.
    var x: Int
    var y: Int
    /// How many pixels of the sheet fill one cell from side to side.
    var size: Int
    /// In cells, before turning.
    var width = 1
    var height = 1
    /// Quarter turns clockwise, and 4 more when the picture was flipped from left to right before that.
    var turn = 0

    /// In cells, the way it lies in the level.
    var columns: Int { turn % 2 == 0 ? width : height }
    var rows: Int { turn % 2 == 0 ? height : width }

    /// The place on the sheet for a place in the picture. That one counts in cells from the upper left corner.
    func pixel(at place: SIMD2<Float>) -> SIMD2<Float> {
        var place = place, across = Float(columns), down = Float(rows)
        for _ in 0..<turn % 4 {
            place = SIMD2(place.y, across - place.x)
            swap(&across, &down)
        }
        if turn >= 4 { place.x = Float(width) - place.x }
        return SIMD2(Float(x), Float(y)) + place * Float(size)
    }

    /// The corners of the whole picture on the sheet, counterclockwise from the lower left one.
    var corners: [SIMD2<Float>] {
        let across = Float(columns), down = Float(rows)
        return [SIMD2(0, down), SIMD2(across, down), SIMD2(across, 0), .zero].map(pixel)
    }

    init(sheet: UUID, x: Int, y: Int, size: Int, width: Int = 1, height: Int = 1, turn: Int = 0) {
        (self.sheet, self.x, self.y, self.size, self.width, self.height, self.turn) = (sheet, x, y, size, width, height, turn)
    }

    /// Finds out which tile some corners show, and how it is turned. Nil when they do not show a square upright area.
    init?(corners: [SIMD2<Float>], sheet: UUID) {
        guard corners.count == 4 else { return nil }
        let low = corners.dropFirst().reduce(corners[0], simd_min), high = corners.dropFirst().reduce(corners[0], simd_max), length = high - low
        let whole = low.rounded(.toNearestOrAwayFromZero), size = Int(length.x.rounded())
        guard size > 0, simd_distance(low, whole) < 0.05, simd_distance(length, SIMD2(repeating: Float(size))) < 0.05 else { return nil }
        for turn in 0..<8 {
            let paint = LevelPaint(sheet: sheet, x: Int(whole.x), y: Int(whole.y), size: size, turn: turn)
            if zip(paint.corners, corners).allSatisfy({ simd_distance($0, $1) < 0.1 }) {
                self = paint
                return
            }
        }
        return nil
    }

    /// The same picture in smaller cells.
    func refined(by count: Int) -> LevelPaint {
        var next = self
        (next.size, next.width, next.height) = (size / count, width * count, height * count)
        return next
    }

    /// The whole tile that a small cell shows a part of. `count` is how many cells that has from side to side.
    func whole(_ count: Int) -> LevelPaint {
        guard count > 1, width * height == 1 else { return self }
        var next = self
        (next.x, next.y, next.width, next.height) = (x / (size * count) * size * count, y / (size * count) * size * count, count, count)
        return next
    }

    /// Which part of that tile it is, as a column and a row. Nil when it is something else.
    func place(inTileOf count: Int) -> SIMD2<Int>? {
        let whole = whole(count)
        return (0..<count * count).map { SIMD2($0 % count, $0 / count) }.first { whole.part($0.x, $0.y, 1, 1) == self }
    }

    /// A part of the picture as one of its own. Counts in cells from the upper left corner, the way it lies in the level.
    func part(_ column: Int, _ row: Int, _ columns: Int, _ rows: Int) -> LevelPaint {
        let first = pixel(at: SIMD2(Float(column), Float(row))), last = pixel(at: SIMD2(Float(column + columns), Float(row + rows))), low = simd_min(first, last)
        var next = self
        (next.x, next.y) = (Int(low.x.rounded()), Int(low.y.rounded()))
        (next.width, next.height) = turn % 2 == 0 ? (columns, rows) : (rows, columns)
        return next
    }

    /// The same tiles on another sheet, where they may have another size.
    mutating func move(to other: UUID, tileSize: Int, from oldSize: Int) {
        func scaled(_ value: Int) -> Int { value * tileSize / max(oldSize, 1) }
        (sheet, x, y, size) = (other, scaled(x), scaled(y), max(scaled(size), 1))
    }

    /// The pixels that it shows.
    var area: PixelRect { PixelRect(x: x, y: y, width: width * size, height: height * size) }
}

/// The four ways from a cell to its neighbors. North is up on a map, which is away from the viewer.
nonisolated enum LevelSide: Int, CaseIterable, Codable, Sendable {
    case north, east, south, west

    /// To the next cell on this side, along x and z.
    var way: SIMD2<Int> {
        switch self {
        case .north: SIMD2(0, -1)
        case .east: SIMD2(1, 0)
        case .south: SIMD2(0, 1)
        case .west: SIMD2(-1, 0)
        }
    }

    var direction: SIMD3<Float> { SIMD3(Float(way.x), 0, Float(way.y)) }
    var opposite: LevelSide { turned(by: 2) }
    /// The side on the right hand of somebody who looks at this one from outside.
    var right: LevelSide { turned(by: 3) }

    func turned(by quarters: Int) -> LevelSide { LevelSide(rawValue: (rawValue + quarters % 4 + 4) % 4)! }

    /// The side that a direction points to most.
    init(_ direction: SIMD3<Float>) {
        self = abs(direction.x) > abs(direction.z) ? (direction.x > 0 ? .east : .west) : (direction.z > 0 ? .south : .north)
    }
}

/// The upper side of a cell that rises toward one of its sides, by a whole step or by a part of one.
nonisolated struct LevelSlope: Equatable, Sendable {
    /// The most cells of the grid that one step can be spread over. Smaller cells can make more out of that later.
    static let longest = 4

    var side: LevelSide
    /// Which part of the step this cell rises by, and how many cells it takes for all of it.
    var part = 0
    var count = 1
    var isStairs = false

    init(side: LevelSide, part: Int = 0, count: Int = 1, isStairs: Bool = false) {
        (self.side, self.part, self.count, self.isStairs) = (side, part, count, isStairs)
    }

    /// As a number that is saved. 0 stands for no slope. It only has room for up to 4 cells.
    init?(code: UInt8) {
        guard code & 128 != 0 else { return nil }
        (side, part, count, isStairs) = (LevelSide(rawValue: Int(code & 3))!, Int(code >> 2 & 3), Int(code >> 4 & 3) + 1, code & 64 != 0)
        part = min(part, count - 1)
    }

    var code: UInt8 { 128 | UInt8(side.rawValue) | UInt8(min(part, 3)) << 2 | UInt8(min(count, 4) - 1) << 4 | (isStairs ? 64 : 0) }

    /// Where it begins and ends, in steps.
    var low: Float { Float(part) / Float(count) }
    var high: Float { Float(part + 1) / Float(count) }
    /// Every stair is about a quarter of a step high. This is how many of them begin in one cell. In small cells, one stair takes several.
    var stairs: Int { isStairs ? max(4 / count, 1) : 1 }

    /// How high the stairs of this cell are, from the lowest one on.
    func height(ofStair stair: Int) -> Float {
        guard count > 4 else { return low + (high - low) * Float(stair + 1) / Float(stairs) }
        let all: Float = count % 3 == 0 ? 3 : 4
        return min(((Float(part) + 0.5) / Float(count) * all).rounded(.down) + 1, all) / all
    }

    /// How high the stair before the first one of this cell is.
    var heightBefore: Float {
        guard part > 0 else { return 0 }
        guard count > 4 else { return low }
        return LevelSlope(side: side, part: part - 1, count: count, isStairs: true).height(ofStair: 0)
    }

    /// How high it is at a place in the cell, from 0 to 1 along x and z.
    func height(at place: SIMD2<Float>) -> Float {
        let along: Float = switch side {
        case .north: 1 - place.y
        case .east: place.x
        case .south: place.y
        case .west: 1 - place.x
        }
        let share = min(max(along, 0), 1)
        guard isStairs else { return low + (high - low) * share }
        return height(ofStair: min(Int(share * Float(stairs)), stairs - 1))
    }
}

/// What a game makes of a cell, whatever it looks like.
nonisolated enum LevelMark: UInt8, Sendable {
    case automatic, blocked, open
}

/// How a picture stands in its cell.
nonisolated enum LevelStand: UInt8, CaseIterable, Codable, Sendable {
    /// Faces the front or the side, or two of them cross each other.
    case front, side, cross
}

/// One cell of the grid. Nothing in it is a color or a picture, only the numbers of the paints that its level knows. 0 stands for none.
///
/// Levels are saved with exactly these bytes, so nothing may change its place. The second half came later. It is only saved where somebody has
/// used it, and older versions of the app leave it out.
nonisolated struct LevelCell: Equatable, Sendable {
    /// The ground.
    var floor: UInt16 = 0
    /// The upper side of whatever is raised. Without one, that looks like the ground.
    var top: UInt16 = 0
    /// The walls.
    var side: UInt16 = 0
    /// A picture that stands on the cell.
    var picture: UInt16 = 0
    private var slopeCode: UInt8 = 0
    /// How many steps the ground lies lower than usual, and above that the mark.
    private var ground: UInt8 = 0
    private var standCode: UInt8 = 0
    private var spare: UInt8 = 0
    /// One bit for each step above the ground that is solid. Those that are missing below others are openings.
    var solid: UInt32 = 0

    /// How much higher every corner of the upper side lies than usual, which is the ground as long as nothing is raised. In parts of a step, from
    /// the lower left corner on a map on, counterclockwise.
    var rise = SIMD4<Int16>.zero
    /// How much lower the upper side is than its last whole step, in parts of a step. Without anything solid, that is the ground.
    var cut: UInt16 = 0
    /// For slopes with more cells to a step than their number has room for.
    private var slopePart: UInt8 = 0
    private var slopeCount: UInt8 = 0
    private var footCode: UInt8 = 0
    private var free: UInt8 = 0
    /// How much higher everything in the cell begins, such as a wall on ground that slopes up. In parts of a step.
    var lift: Int16 = 0

    static let highest = 32
    static let deepest = 15
    /// A step has as many parts as it takes for tenths, sixteenths and thirds.
    static let parts = 960

    /// Whether there is nothing at all.
    var isEmpty: Bool { self == LevelCell() }
    /// Whether anybody could stand here.
    var exists: Bool { floor != 0 || solid != 0 }

    var slope: LevelSlope? {
        get {
            guard var slope = LevelSlope(code: slopeCode) else { return nil }
            if slopeCount > 0 { (slope.part, slope.count) = (Int(slopePart), Int(slopeCount)) }
            return slope
        }
        set {
            slopeCode = newValue?.code ?? 0
            (slopePart, slopeCount) = newValue.map { $0.count > LevelSlope.longest ? (UInt8(clamping: $0.part), UInt8(clamping: $0.count)) : (0, 0) } ?? (0, 0)
        }
    }

    /// How far behind the front of the cell a picture stands, in halves of a cell. Usually that is in the middle.
    var foot: Int {
        get { footCode == 0 ? 1 : Int(footCode) }
        set { footCode = newValue == 1 ? 0 : UInt8(clamping: newValue) }
    }

    var depth: Int {
        get { Int(ground & 15) }
        set { ground = ground & 0xF0 | UInt8(min(max(newValue, 0), Self.deepest)) }
    }

    var mark: LevelMark {
        get { LevelMark(rawValue: ground >> 4) ?? .automatic }
        set { ground = ground & 15 | newValue.rawValue << 4 }
    }

    var stand: LevelStand {
        get { LevelStand(rawValue: standCode) ?? .front }
        set { standCode = newValue.rawValue }
    }

    /// How high the upper side is, in whole steps. Below 0 when the ground was lowered.
    var height: Int { solid == 0 ? -depth : Self.highest - solid.leadingZeroBitCount }
    /// The same in parts of a step and without what is cut off, but still from where the cell begins, and without the rise.
    var peak: Int { height * Self.parts - Int(cut) }
    /// How high the corners of the upper side are with all of that, in parts of a step. A ramp on top does not count.
    var corners: SIMD4<Int32> { SIMD4<Int32>(truncatingIfNeeded: rise) &+ Int32(peak + Int(lift)) }
    /// The same in steps for all of it. Nil when it slants.
    var level: Float? { rise == SIMD4(repeating: rise.x) && slope == nil ? Float(corners.x) / Float(Self.parts) : nil }
    /// The same for its highest corner.
    var reach: Float { Float(corners.max()) / Float(Self.parts) }
    /// Whether it has nothing but whole steps, like every cell in older files.
    var isWhole: Bool { cut == 0 && rise == .zero && lift == 0 }

    /// The first steps, all of them solid.
    static func steps(_ count: Int) -> UInt32 { count >= highest ? .max : count <= 0 ? 0 : 1 << UInt32(count) - 1 }

    /// Raises or lowers the cell to a height that does not have to be a whole step, in parts of one.
    mutating func setPeak(_ next: Int) {
        let next = min(max(next, -Self.deepest * Self.parts), Self.highest * Self.parts), steps = (next + Self.deepest * Self.parts + Self.parts - 1) / Self.parts - Self.deepest
        setHeight(steps)
        cut = UInt16(steps * Self.parts - next)
    }

    /// Raises or lowers the cell. Openings stay where they are, unless nothing is left above them.
    mutating func setHeight(_ next: Int) {
        cut = 0
        let next = min(max(next, -Self.deepest), Self.highest), old = max(height, 0)
        guard next > 0 else { return (solid, depth) = (0, -next) }
        depth = 0
        solid = next > old ? solid | Self.steps(next) & ~Self.steps(old) : solid & Self.steps(next)
        if solid == 0 { solid = Self.steps(next) }
    }

    /// Raises or lowers the upper side by as much, with walls below it. On ground that was raised before, those begin there.
    mutating func raise(by way: Int) {
        if solid == 0 { (lift, rise) = (rise.min(), rise &- rise.min()) }
        setPeak(peak + way)
        if solid == 0 { (lift, rise) = (0, rise &+ lift) }
    }

    /// What stands on the ground stays there when only its corners have moved, and gets higher or lower instead. Nothing is left of what would be
    /// below the ground.
    mutating func settle() {
        guard solid != 0, rise != .zero else { return }
        let next = corners, low = peak + Int(rise.min())
        if low > 0 {
            setPeak(low)
        } else {
            if top != 0 { floor = top }
            (solid, depth, cut, lift) = (0, 0, 0, 0)
        }
        rise = SIMD4<Int16>(truncatingIfNeeded: next &- Int32(peak + Int(lift)))
    }

    // MARK: Rows of a wall

    /// Walls are made of rows that hang from the upper side, one for each step. This is how many there are at the highest corner.
    var rows: Int { (peak + Int(rise.max()) + Self.parts - 1) / Self.parts }

    /// Where a row begins at one corner, counted from the lowest one on. In parts of a step, from where the cell begins.
    func rowTop(_ row: Int, at corner: Int) -> Int { peak + Int(rise[corner]) - (rows - 1 - row) * Self.parts }

    /// Makes a hole. Returns whether there was anything to take away.
    @discardableResult
    mutating func open(_ steps: Range<Int>) -> Bool {
        let hole = Self.steps(steps.upperBound) & ~Self.steps(steps.lowerBound), hadAny = solid & hole != 0
        solid &= ~hole
        if solid == 0 { slope = nil }
        return hadAny
    }

    /// The solid parts from the ground up, each from its first step to the one after its last.
    var runs: [Range<Int>] {
        var result: [Range<Int>] = [], rest = solid, base = 0
        while rest != 0 {
            let gap = rest.trailingZeroBitCount
            rest >>= UInt32(gap)
            let length = rest == .max ? Self.highest : (~rest).trailingZeroBitCount
            result.append(base + gap..<base + gap + length)
            guard base + gap + length < Self.highest else { break }
            rest >>= UInt32(length)
            base += gap + length
        }
        return result
    }
}

// MARK: Corners

/// How much higher the corners of something square lie than usual, in parts of a step. From the lower left one on a map on, counterclockwise.
nonisolated struct LevelRelief: Equatable, Sendable {
    var corners: SIMD4<Int32>

    init(_ corners: SIMD4<Int32> = .zero) { self.corners = corners }

    /// Where the corners are, along x and z.
    static let places: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
    static let ends: [SIMD2<Int>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]

    var isLevel: Bool { corners == SIMD4(repeating: corners.x) }
    /// Whether all four corners lie in one plane.
    var isFlat: Bool { corners.x &+ corners.z == corners.y &+ corners.w }

    /// Anything else is folded between the two opposite corners that are closer to the same height. So around something that was raised, the
    /// ground falls the same way on all sides. True for the first corner and the third one.
    var foldsThroughFirst: Bool {
        let first = abs(corners.x &- corners.z), second = abs(corners.y &- corners.w)
        return first != second ? first < second : corners.x &+ corners.z >= corners.y &+ corners.w
    }

    /// How much higher a place in it is, still in parts of a step.
    func at(_ place: SIMD2<Float>) -> Float {
        if isLevel { return Float(corners.x) }
        let (a, b, c, d) = (Float(corners.x), Float(corners.y), Float(corners.z), Float(corners.w)), right = place.x, up = 1 - place.y
        if foldsThroughFirst { return right >= up ? a + (b - a) * right + (c - b) * up : a + (d - a) * up + (c - d) * right }
        return right + up <= 1 ? a + (b - a) * right + (d - a) * up : c + (d - c) * (1 - right) + (b - c) * (1 - up)
    }

    /// How it leans, as the change along x and z. Of two halves, the one that a place is in.
    func way(at place: SIMD2<Float>) -> SIMD2<Float> {
        let (a, b, c, d) = (Float(corners.x), Float(corners.y), Float(corners.z), Float(corners.w)), right = place.x, up = 1 - place.y
        if foldsThroughFirst { return right >= up ? SIMD2(b - a, b - c) : SIMD2(c - d, a - d) }
        return right + up <= 1 ? SIMD2(b - a, a - d) : SIMD2(c - d, b - c)
    }

    /// How much higher a corner of a smaller cell is, when this one is divided. Counts from the upper left corner, and from everywhere around it
    /// comes to the same number.
    func at(_ column: Int32, _ row: Int32, of count: Int32) -> Int32 {
        let right = Int(column), up = Int(count - row), all = Int(count), (a, b, c, d) = (Int(corners.x), Int(corners.y), Int(corners.z), Int(corners.w))
        /// From one corner, so far toward the two beside it.
        func sum(_ start: Int, _ first: Int, _ way: Int, _ second: Int, _ other: Int) -> Int { start * all + first * way + second * other }
        let total = foldsThroughFirst
            ? (right >= up ? sum(a, b - a, right, c - b, up) : sum(a, d - a, up, c - d, right)) : (right + up <= all ? sum(a, b - a, right, d - a, up) : sum(c, d - c, all - right, b - c, all - up))
        return Int32((Double(total) / Double(all)).rounded(.toNearestOrAwayFromZero))
    }

    static func + (first: LevelRelief, second: LevelRelief) -> LevelRelief { LevelRelief(first.corners &+ second.corners) }

    /// The two ends of a side.
    subscript(ends: (left: Int, right: Int)) -> SIMD2<Int32> { SIMD2(corners[ends.left], corners[ends.right]) }
}

/// How high things are in a cell that lies on something, by its corners.
nonisolated extension LevelCell {
    /// Where its steps are counted from.
    func start(on base: LevelStack.Base) -> LevelRelief { LevelRelief(base.shift.corners &+ Int32(base.height * Self.parts + Int(lift))) }
    /// Its upper side, which is the ground as long as nothing is raised. A ramp on top does not count.
    func top(on base: LevelStack.Base) -> LevelRelief { LevelRelief(base.shift.corners &+ Int32(base.height * Self.parts) &+ corners) }

    /// Where everything that stands in it begins. Below that, there is only ground.
    func foot(on base: LevelStack.Base) -> LevelRelief {
        let top = top(on: base)
        if solid == 0, slope == nil { return top }
        let ground = start(on: base).corners &- Int32(depth * Self.parts)
        return LevelRelief(solid == 0 ? pointwiseMin(ground, top.corners) : ground)
    }
}

nonisolated extension LevelSlope {
    /// The corners of the whole cell, as if it had no stairs.
    var relief: LevelRelief {
        let parts = Float(LevelCell.parts), (low, high) = (Int32((low * parts).rounded()), Int32((high * parts).rounded()))
        return switch side {
        case .north: LevelRelief(SIMD4(low, low, high, high))
        case .east: LevelRelief(SIMD4(low, high, high, low))
        case .south: LevelRelief(SIMD4(high, high, low, low))
        case .west: LevelRelief(SIMD4(high, low, low, high))
        }
    }
}

nonisolated extension LevelSide {
    /// The corners at its ends, seen from outside: the one at the left, and then the one at the right.
    var corners: (left: Int, right: Int) {
        let first = switch self {
        case .south: 0
        case .east: 1
        case .north: 2
        case .west: 3
        }
        return (first, (first + 1) % 4)
    }
}

// MARK: Storage

nonisolated extension LevelCell {
    private static let half = 16

    /// The first half of every cell, and the second one when there is anything in it.
    static func pack(_ cells: [LevelCell]) -> (first: Data, second: Data?) {
        assert(MemoryLayout<LevelCell>.stride == 2 * half && MemoryLayout<LevelCell>.size == 2 * half)
        func halves(from start: Int) -> Data {
            var data = Data(count: cells.count * half)
            cells.withUnsafeBytes { source in
                data.withUnsafeMutableBytes { target in
                    for index in cells.indices { target.baseAddress!.advanced(by: index * half).copyMemory(from: source.baseAddress!.advanced(by: index * 2 * half + start), byteCount: half) }
                }
            }
            return data
        }
        let second = halves(from: half)
        return (halves(from: 0), second.allSatisfy { $0 == 0 } ? nil : second)
    }

    /// Nil when there are more or fewer than there have to be.
    static func unpack(_ first: Data, _ second: Data?, count: Int) -> [LevelCell]? {
        guard first.count == count * half, second?.count ?? first.count == first.count else { return nil }
        var cells = [LevelCell](repeating: LevelCell(), count: count)
        cells.withUnsafeMutableBytes { target in
            for (start, data) in [(0, first), (half, second)] {
                data?.withUnsafeBytes { source in
                    for index in 0..<count { target.baseAddress!.advanced(by: index * 2 * half + start).copyMemory(from: source.baseAddress!.advanced(by: index * half), byteCount: half) }
                }
            }
        }
        return cells
    }
}
