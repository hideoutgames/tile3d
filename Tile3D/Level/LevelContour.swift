import Foundation
import simd

/// What tells on a map how high things are: lines for steps, doors, windows and ramps like in a floor plan, light on ground that leans, and
/// numbers.
///
/// They are kept in the same pieces as the grid, so that a stroke only draws those again that it goes through.
nonisolated struct LevelContour {
    private struct Settings: Equatable {
        var place: simd_float4x4
        var isDark: Bool
        /// Whatever moves all cells of a layer at once.
        var layers: [SIMD2<Int>]
        var hidden: Set<Int>
    }

    private struct Piece {
        var signature: [Revision?]
        var overlay: SceneOverlay
    }

    private var settings: Settings?
    private var pieces: [SIMD2<Int>: Piece] = [:]

    /// One for each piece of the grid that has anything to tell. Numbers are only there where somebody can see them, because there may be thousands.
    mutating func overlays(of stack: LevelStack, _ colors: CanvasColors, numbersIn isSeen: (SIMD2<Int>) -> Bool = { _ in true }) -> [SceneOverlay] {
        let next = Settings(
            place: stack.maps[0].placement.matrix, isDark: colors.label.x > 0.5, layers: stack.maps.map { SIMD2($0.elevation ?? .min, $0.step) }, hidden: stack.hidden)
        if settings != next { (settings, pieces) = (next, [:]) }
        // A tile can have many small cells, and its number depends on all of them.
        let reach = max((stack.tileCells + LevelMap.Chunk.size - 2) / LevelMap.Chunk.size, 1)
        var known: [SIMD2<Int>: Piece] = [:], result: [SceneOverlay] = []
        for key in stack.keys {
            var signature: [Revision?] = []
            for z in -reach...reach { for x in -reach...reach { for map in stack.maps { signature.append(map.chunks[key &+ SIMD2(x, z)]?.revision) } } }
            let piece = pieces[key].flatMap { $0.signature == signature ? $0 : nil } ?? Piece(signature: signature, overlay: LevelContourLines(stack, key, colors).overlay)
            known[key] = piece
            var overlay = piece.overlay
            if !overlay.digits.isEmpty, !isSeen(key) { overlay.digits = [] }
            guard !overlay.lines.isEmpty || !overlay.solids.isEmpty || !overlay.digits.isEmpty else { continue }
            overlay.isPart = !result.isEmpty
            result.append(overlay)
        }
        pieces = known
        return result
    }
}

/// Draws the lines of one piece of the grid.
private nonisolated struct LevelContourLines {
    private(set) var overlay = SceneOverlay()
    private let matrix: simd_float4x4
    private let color: SIMD4<Float>
    private let digitColor: SIMD4<Float>
    private let origin: SIMD2<Int>
    private let tileCells: Int

    // The piece with one cell more on every side.
    private static let size = LevelMap.Chunk.size, width = size + 2
    private var bases = [LevelStack.Base?](repeating: nil, count: width * width)
    private var solid = [UInt64](repeating: 0, count: width * width)
    private var openings: [SIMD2<Int>: Opening] = [:]

    private struct Opening: Equatable {
        var isDoor: Bool
        var steps: UInt64
    }

    /// Pieces of a line that can be drawn in one go.
    private struct Row: Hashable {
        var side: LevelSide
        /// How far it is from the edge of the piece, along the side.
        var place: Int
        /// In parts of a step.
        var height: Int32
        var style: Style
    }

    /// The step at a door is only hinted at, like the gap in a floor plan.
    private enum Style { case step, end, gap }

    private static func index(_ place: SIMD2<Int>) -> Int { (place.y + 1) * width + place.x + 1 }

    init(_ stack: LevelStack, _ key: SIMD2<Int>, _ colors: CanvasColors) {
        (matrix, color, digitColor, origin, tileCells) = (stack.fromGrid, colors.label.opacity(0.75), colors.label.opacity(0.9), key &* Self.size, stack.tileCells)
        for z in -1...Self.size {
            for x in -1...Self.size {
                let place = SIMD2(x, z), cells = stack.maps.map { $0[origin &+ place] }
                guard cells.contains(where: \.exists) else { continue }
                var column = LevelStack.Column()
                for (layer, cell) in cells.enumerated() {
                    let base = column.add(cell, elevation: stack.maps[layer].elevation), gap = LevelCell.steps(cell.height) & ~cell.solid
                    // Others lie on a hidden layer, but nobody can see where it ends itself.
                    guard cell.exists, !stack.hidden.contains(layer) else { continue }
                    (bases[Self.index(place)], solid[Self.index(place)]) = (column.base, column.solid)
                    guard cell.solid != 0, gap != 0, x >= 0, z >= 0, x < Self.size, z < Self.size else { continue }
                    openings[place] = Opening(isDoor: gap & 1 != 0, steps: LevelStack.bits(gap, from: base.height))
                }
            }
        }
        drawLight(stack.stepLength / stack.cellLength)
        drawSteps()
        drawOpenings(colors.background)
        drawRamps()
        drawHeights(stack)
    }

    /// Whether somebody could look into an opening from this side.
    private func isOpen(_ steps: UInt64, _ place: SIMD2<Int>, _ side: LevelSide) -> Bool { solid[Self.index(place &+ side.way)] & steps == 0 }

    private func point(_ place: SIMD2<Float>, _ height: Float) -> SIMD3<Float> { matrix.transform(point: SIMD3(place.x + Float(origin.x), height, place.y + Float(origin.y))) }

    /// Ground that leans is brighter or darker, as if the light came from the upper left. The steeper it is the more, or a cliff would look level.
    private mutating func drawLight(_ steepness: Float) {
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                guard let base = bases[Self.index(SIMD2(x, z))], case let relief = LevelRelief(base.rise), !relief.isLevel else { continue }
                let corners = (0..<4).map { point(SIMD2(Float(x), Float(z)) + LevelRelief.places[$0], (Float(relief.corners[$0]) + Float(base.peak)) / Float(LevelCell.parts) + 0.01) }
                for half in relief.isFlat ? [[0, 1, 2, 3]] : relief.foldsThroughFirst ? [[0, 1, 2], [0, 2, 3]] : [[0, 1, 3], [1, 2, 3]] {
                    let middle = half.reduce(SIMD2<Float>.zero) { $0 + LevelRelief.places[$1] } / Float(half.count), way = relief.way(at: middle) / Float(LevelCell.parts) * steepness
                    let length = simd_length(way)
                    guard length > 1e-3 else { continue }
                    // Uphill to the lower right means that it faces the light.
                    let slant = length / (1 + length * length).squareRoot(), light = ((way.x + way.y) / length * 0.707 - 0.15) * slant
                    overlay.fill(half.map { corners[$0] }, light > 0 ? SIMD4(1, 1, 1, light * 0.5) : SIMD4(0, 0, 0, -light * 0.42))
                }
            }
        }
    }

    private mutating func drawSteps() {
        var rows: [Row: [Int]] = [:]
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let place = SIMD2(x, z)
                guard let base = bases[Self.index(place)] else { continue }
                for side in LevelSide.allCases {
                    // The higher one of two cells has the line. Where a ramp ends at the same height, there is no step, and where it begins only a hint.
                    let other = bases[Self.index(place &+ side.way)] ?? .init(), ends = side.opposite.corners
                    let own = base.corners[side.corners], next = other.corners[(ends.right, ends.left)], isHigher = own.x > next.x || own.y > next.y
                    guard isHigher || own == next && base.slope != nil && other.slope == nil && base.slope?.side == side.opposite else { continue }
                    var style: Style = isHigher ? .step : .end
                    if let opening = openings[place], opening.isDoor, isOpen(opening.steps, place, side) { style = .gap }
                    // The line stays above everything in the cell, or stairs would come through.
                    let isAcross = side.way.x == 0, height = base.slope == nil ? max(own.x, own.y) : base.corners.corners.max()
                    rows[Row(side: side, place: isAcross ? z : x, height: height, style: style), default: []].append(isAcross ? x : z)
                }
            }
        }
        for (row, places) in rows {
            let isAcross = row.side.way.x == 0, edge = Float(row.place) + 0.5 + Float(isAcross ? row.side.way.y : row.side.way.x) / 2, height = Float(row.height) / Float(LevelCell.parts) + 0.02
            func add(_ from: Int, _ to: Int) {
                let ends = [Float(from), Float(to + 1)].map { point(isAcross ? SIMD2($0, edge) : SIMD2(edge, $0), height) }
                overlay.line(ends[0], ends[1], row.style == .gap ? color.opacity(0.3) : color, width: row.style == .step ? 2 : 1)
            }
            var start: Int?, last = 0
            for place in places.sorted() {
                if let first = start, place > last + 1 { add(first, last) }
                if start == nil || place > last + 1 { start = place }
                last = place
            }
            if let start { add(start, last) }
        }
    }

    /// The wall above an opening hides it from above. On a fine grid, one of them has many cells.
    private mutating func drawOpenings(_ background: SIMD4<Float>) {
        var rest = openings
        for first in openings.keys.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            guard let opening = rest[first], let base = bases[Self.index(first)] else { continue }
            var size = SIMD2(1, 1)
            while rest[first &+ SIMD2(size.x, 0)] == opening { size.x += 1 }
            while (0..<size.x).allSatisfy({ rest[first &+ SIMD2($0, size.y)] == opening }) { size.y += 1 }
            let cells = (0..<size.x * size.y).map { first &+ SIMD2($0 % size.x, $0 / size.x) }
            for cell in cells { rest[cell] = nil }
            /// Whether somebody could look through all of it on one side.
            func isOpen(_ side: LevelSide) -> Bool {
                cells.allSatisfy { cell in
                    let next = cell &+ side.way &- first
                    return all(next .>= 0) && all(next .< size) || self.isOpen(opening.steps, cell, side)
                }
            }
            guard let way = LevelSide.allCases.first(where: isOpen) else { continue }
            let height = base.height(at: SIMD2(0.5, 0.5)) + 0.02, half = SIMD2<Float>(size) / 2, middle = SIMD2<Float>(first) + half
            let across = SIMD2<Float>(way.right.way) * half, along = SIMD2<Float>(way.way) * half
            if opening.isDoor {
                // The way through, with the wall ending on both sides of it.
                overlay.fill([middle - across + along, middle + across + along, middle + across - along, middle - across - along].map { point($0, height) }, background.opacity(0.45))
                for (side, end) in [(way.right, across), (way.right.opposite, -across)] where !isOpen(side) {
                    overlay.line(point(middle + end - along, height), point(middle + end + along, height), color, width: 2)
                }
            } else {
                let shift = SIMD2<Float>(way.way) * min(simd_length(along), Float(tileCells) / 2) * 0.24
                for shift in [-shift, shift] { overlay.line(point(middle - across + shift, height), point(middle + across + shift, height), color, width: 1.5) }
            }
        }
    }

    /// A small number in the corner of every tile that lies higher or lower than the ground.
    private mutating func drawHeights(_ stack: LevelStack) {
        // Levels can be turned. The numbers stay upright, or as close to that as they get.
        let ways = LevelSide.allCases.map { ($0.way, matrix.transform(direction: $0.direction)) }
        let right = ways.max { $0.1.x < $1.1.x }!.0, down = ways.filter { $0.0.x * right.x + $0.0.y * right.y == 0 }.max { $0.1.z < $1.1.z }!.0, way = right &+ down
        func length(_ way: SIMD2<Int>, _ size: SIMD2<Int>) -> SIMD3<Float> { matrix.transform(direction: SIMD3(Float(way.x * size.x), 0, Float(way.y * size.y))) }
        let openings = openings, bases = bases, origin = origin, count = tileCells, corner = stack.shownTileCorners()
        /// Nil where a number would make no sense.
        func height(_ place: SIMD2<Int>) -> Int32? {
            let own = place &- origin, isNear = all(own .>= -1) && all(own .<= Self.size)
            guard openings[own] == nil, let base = isNear ? bases[Self.index(own)] : stack.shownTop(at: place), base.level != nil else { return nil }
            return base.peak &+ base.rise.x
        }
        var lines: [Int32: CanvasDigits.Line] = [:], tiles: Set<SIMD2<Int>> = []
        for index in 0..<Self.size * Self.size {
            let place = origin &+ SIMD2(index % Self.size, index / Self.size)
            guard let own = height(place), own != 0, case let tile = corner(place), tiles.insert(tile).inserted else { continue }
            for mark in LevelHeightMark.marks(ofTileAt: tile, cells: count, height: { corner($0) == tile ? height($0) : nil }) {
                // The piece where it begins has it, or it would be there twice.
                let first = mark.place &- origin, size = SIMD2<Float>(mark.size)
                guard all(first .>= 0), all(first .< Self.size) else { continue }
                let line = lines[mark.height] ?? CanvasDigits.shared.line(Fraction.write(Double(mark.height) / Double(LevelCell.parts)))
                lines[mark.height] = line
                // In the middle of a large area, they only repeat what those along its edge say.
                let isInside = mark.size.x == count && mark.size.y == count && mark.border.allSatisfy { height($0) == mark.height }
                let place = SIMD2<Float>(first) + SIMD2(way.x > 0 ? 0 : size.x, way.y > 0 ? 0 : size.y), share = size / Float(count)
                overlay.number(
                    line, in: point(place, Float(mark.height) / Float(LevelCell.parts) + 0.02), right: length(right, mark.size), down: length(down, mark.size),
                    least: Self.leastTile * (right.x != 0 ? share : SIMD2(share.y, share.x)), digitColor.opacity(isInside ? 0.45 : 1))
            }
        }
    }

    /// Tiles that are smaller than this on the screen have no room for a number beside everything else, in points.
    private static let leastTile: Float = 26

    /// An arrow tells which way a ramp leads up, however long and wide that is.
    private mutating func drawRamps() {
        var seen: Set<SIMD2<Int>> = []
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let first = SIMD2(x, z)
                guard let slope = bases[Self.index(first)]?.slope, seen.insert(first).inserted else { continue }
                // Everything beside each other that is the same ramp.
                var low = first, high = first, top = Int32.min, next = [first]
                while let place = next.popLast() {
                    (low, high, top) = (pointwiseMin(low, place), pointwiseMax(high, place), max(top, bases[Self.index(place)]!.corners.corners.max()))
                    for side in LevelSide.allCases {
                        let other = place &+ side.way
                        guard all(other .>= 0), all(other .< Self.size), let its = bases[Self.index(other)]?.slope, its.side == slope.side, its.count == slope.count, its.isStairs == slope.isStairs, seen.insert(other).inserted else { continue }
                        next.append(other)
                    }
                }
                let size = SIMD2<Float>(high &- low &+ 1), middle = SIMD2<Float>(low) + size / 2, way = SIMD2<Float>(slope.side.way), across = SIMD2(-way.y, way.x)
                let length = abs(dot(size, way)), head = min(length, abs(dot(size, across)), Float(tileCells)) * 0.22, reach = max(length / 2 - head, length * 0.28)
                let height = Float(top) / Float(LevelCell.parts) + 0.05, tip = middle + way * reach
                for (start, end) in [(middle - way * reach, tip), (tip - (way - across * 0.9) * head, tip), (tip - (way + across * 0.9) * head, tip)] {
                    overlay.line(point(start, height), point(end, height), color, width: 2)
                }
                guard slope.isStairs else { continue }
                // Stairs have lines across, one for each of them. There are four to a tile at most.
                let count = Int(length) * 4 / tileCells, half = across * abs(dot(size, across)) / 2
                for stair in 1..<max(count, 1) {
                    let place = middle + way * (Float(stair) / Float(count) - 0.5) * length
                    overlay.line(point(place - half, height), point(place + half, height), color.opacity(0.45), width: 1)
                }
            }
        }
    }
}
