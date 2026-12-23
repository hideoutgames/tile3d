import Foundation
import simd

/// The lines on a map that tell what cannot be seen from above: steps, doors, windows and ramps, drawn like a floor plan.
///
/// They are kept in the same pieces as the grid, so that a stroke only draws those again that it goes through.
nonisolated struct LevelContour {
    private struct Settings: Equatable {
        var place: simd_float4x4
        var isDark: Bool
        /// Whatever moves all cells of a layer at once.
        var layers: [SIMD2<Int>]
    }

    private struct Piece {
        var signature: [Revision?]
        var overlay: SceneOverlay
    }

    private var settings: Settings?
    private var pieces: [SIMD2<Int>: Piece] = [:]

    /// One for each piece of the grid that has any lines.
    mutating func overlays(of stack: LevelStack, _ colors: CanvasColors) -> [SceneOverlay] {
        let next = Settings(place: stack.maps[0].placement.matrix, isDark: colors.label.x > 0.5, layers: stack.maps.map { SIMD2($0.elevation ?? .min, $0.step) })
        if settings != next { (settings, pieces) = (next, [:]) }
        var known: [SIMD2<Int>: Piece] = [:], result: [SceneOverlay] = []
        for key in stack.keys {
            var signature: [Revision?] = []
            for z in -1...1 { for x in -1...1 { for map in stack.maps { signature.append(map.chunks[key &+ SIMD2(x, z)]?.revision) } } }
            let piece = pieces[key].flatMap { $0.signature == signature ? $0 : nil } ?? Piece(signature: signature, overlay: LevelContourLines(stack, key, colors).overlay)
            known[key] = piece
            if !piece.overlay.lines.isEmpty { result.append(piece.overlay) }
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
    private let origin: SIMD2<Int>

    // The piece with one cell more on every side.
    private static let size = LevelMap.Chunk.size, width = size + 2
    private var bases = [LevelStack.Base?](repeating: nil, count: width * width)
    private var solid = [UInt64](repeating: 0, count: width * width)
    private var openings: [(place: SIMD2<Int>, isDoor: Bool, steps: UInt64)] = []

    /// Pieces of a line that can be drawn in one go.
    private struct Row: Hashable {
        var side: LevelSide
        /// How far it is from the edge of the piece, along the side.
        var place: Int
        var height: Int
        var style: Style
    }

    /// The step at a door is only hinted at, like the gap in a floor plan.
    private enum Style { case step, end, gap }

    private static func index(_ place: SIMD2<Int>) -> Int { (place.y + 1) * width + place.x + 1 }

    init(_ stack: LevelStack, _ key: SIMD2<Int>, _ colors: CanvasColors) {
        (matrix, color, origin) = (stack.fromGrid, colors.label.opacity(0.75), key &* Self.size)
        for z in -1...Self.size {
            for x in -1...Self.size {
                let place = SIMD2(x, z), cells = stack.maps.map { $0[origin &+ place] }
                guard cells.contains(where: \.exists) else { continue }
                var column = LevelStack.Column()
                for (map, cell) in zip(stack.maps, cells) {
                    let base = column.add(cell, elevation: map.elevation), gap = LevelCell.steps(cell.height) & ~cell.solid
                    guard cell.solid != 0, gap != 0, x >= 0, z >= 0, x < Self.size, z < Self.size else { continue }
                    openings.append((place, gap & 1 != 0, LevelStack.bits(gap, from: base.height)))
                }
                (bases[Self.index(place)], solid[Self.index(place)]) = (column.base, column.solid)
            }
        }
        drawSteps()
        for opening in openings { draw(opening.place, isDoor: opening.isDoor, opening.steps, background: colors.background) }
        drawRamps()
    }

    /// Whether somebody could look into an opening from this side.
    private func isOpen(_ steps: UInt64, _ place: SIMD2<Int>, _ side: LevelSide) -> Bool { solid[Self.index(place &+ side.way)] & steps == 0 }

    private func point(_ place: SIMD2<Float>, _ height: Float) -> SIMD3<Float> { matrix.transform(point: SIMD3(place.x + Float(origin.x), height, place.y + Float(origin.y))) }

    private mutating func drawSteps() {
        var rows: [Row: [Int]] = [:]
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let place = SIMD2(x, z)
                guard let base = bases[Self.index(place)] else { continue }
                for side in LevelSide.allCases {
                    // The higher one of two cells has the line. A slope that ends there is no step.
                    let other = bases[Self.index(place &+ side.way)] ?? .init(), next = other.height
                    guard base.height > next || base.height == next && base.slope != nil && other.slope == nil && base.slope?.side == side.opposite else { continue }
                    if let slope = other.slope, slope.side == side.opposite, next + (slope.part + 1 == slope.count ? 1 : 0) == base.height { continue }
                    if base.slope?.side == side, base.height == next { continue }
                    var style: Style = base.height > next ? .step : .end
                    if openings.contains(where: { $0.place == place && $0.isDoor && isOpen($0.steps, place, side) }) { style = .gap }
                    let isAcross = side.way.x == 0
                    rows[Row(side: side, place: isAcross ? z : x, height: base.height, style: style), default: []].append(isAcross ? x : z)
                }
            }
        }
        for (row, places) in rows {
            let isAcross = row.side.way.x == 0, edge = Float(row.place) + 0.5 + Float(isAcross ? row.side.way.y : row.side.way.x) / 2, height = Float(row.height) + 0.02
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

    /// The wall above an opening hides it from above.
    private mutating func draw(_ place: SIMD2<Int>, isDoor: Bool, _ steps: UInt64, background: SIMD4<Float>) {
        guard let way = LevelSide.allCases.first(where: { isOpen(steps, place, $0) }), let base = bases[Self.index(place)] else { return }
        let height = Float(base.height) + 0.02, middle = SIMD2<Float>(place) + 0.5, across = SIMD2<Float>(way.right.way) / 2, along = SIMD2<Float>(way.way) / 2
        if isDoor {
            // The way through, with the wall ending on both sides of it.
            overlay.fill([middle - across + along, middle + across + along, middle + across - along, middle - across - along].map { point($0, height) }, background.opacity(0.45))
            for (side, end) in [(way.right, across), (way.right.opposite, -across)] where !isOpen(steps, place, side) {
                overlay.line(point(middle + end - along, height), point(middle + end + along, height), color, width: 2)
            }
        } else {
            for shift in [-0.24, 0.24] as [Float] { overlay.line(point(middle - across + along * shift, height), point(middle + across + along * shift, height), color, width: 1.5) }
        }
    }

    /// An arrow tells which way a ramp leads up.
    private mutating func drawRamps() {
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                guard let base = bases[Self.index(SIMD2(x, z))], let slope = base.slope else { continue }
                let middle = SIMD2(Float(x), Float(z)) + 0.5, way = SIMD2<Float>(slope.side.way), across = SIMD2(-way.y, way.x), height = Float(base.height) + slope.high + 0.05
                let tip = middle + way * 0.28
                for (start, end) in [(middle - way * 0.28, tip), (tip - way * 0.22 + across * 0.2, tip), (tip - way * 0.22 - across * 0.2, tip)] {
                    overlay.line(point(start, height), point(end, height), color, width: 2)
                }
            }
        }
    }
}
