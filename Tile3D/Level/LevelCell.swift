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
    /// The most cells that one step can be spread over.
    static let longest = 4

    var side: LevelSide
    /// Which part of the step this cell rises by, and how many cells it takes for all of it.
    var part = 0
    var count = 1
    var isStairs = false

    init(side: LevelSide, part: Int = 0, count: Int = 1, isStairs: Bool = false) {
        (self.side, self.part, self.count, self.isStairs) = (side, part, count, isStairs)
    }

    /// As a number that is saved. 0 stands for no slope.
    init?(code: UInt8) {
        guard code & 128 != 0 else { return nil }
        (side, part, count, isStairs) = (LevelSide(rawValue: Int(code & 3))!, Int(code >> 2 & 3), Int(code >> 4 & 3) + 1, code & 64 != 0)
        part = min(part, count - 1)
    }

    var code: UInt8 { 128 | UInt8(side.rawValue) | UInt8(part) << 2 | UInt8(count - 1) << 4 | (isStairs ? 64 : 0) }

    /// Where it begins and ends, in steps.
    var low: Float { Float(part) / Float(count) }
    var high: Float { Float(part + 1) / Float(count) }
    /// Every stair is about a quarter of a step high.
    var stairs: Int { isStairs ? max(4 / count, 1) : 1 }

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
        return low + (high - low) * min((share * Float(stairs)).rounded(.down) + 1, Float(stairs)) / Float(stairs)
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
/// Levels are saved with exactly these bytes, so nothing may change its place.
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

    static let highest = 32
    static let deepest = 15

    /// Whether there is nothing at all.
    var isEmpty: Bool { self == LevelCell() }
    /// Whether anybody could stand here.
    var exists: Bool { floor != 0 || solid != 0 }

    var slope: LevelSlope? {
        get { LevelSlope(code: slopeCode) }
        set { slopeCode = newValue?.code ?? 0 }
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

    /// How high the upper side is, in steps. Below 0 when the ground was lowered.
    var height: Int { solid == 0 ? -depth : Self.highest - solid.leadingZeroBitCount }

    /// The first steps, all of them solid.
    static func steps(_ count: Int) -> UInt32 { count >= highest ? .max : count <= 0 ? 0 : 1 << UInt32(count) - 1 }

    /// Raises or lowers the cell. Openings stay where they are, unless nothing is left above them.
    mutating func setHeight(_ next: Int) {
        let next = min(max(next, -Self.deepest), Self.highest), old = max(height, 0)
        guard next > 0 else { return (solid, depth) = (0, -next) }
        depth = 0
        solid = next > old ? solid | Self.steps(next) & ~Self.steps(old) : solid & Self.steps(next)
        if solid == 0 { solid = Self.steps(next) }
    }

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
