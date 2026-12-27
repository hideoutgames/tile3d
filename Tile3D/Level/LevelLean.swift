import Foundation
import simd

/// Raising cells without making walls. The ground stays in one piece, so whatever was as high at a corner slopes up to it. Walls that are there
/// already get higher or lower.
nonisolated extension LevelMap {
    enum Lean {
        /// Level at a height, from where the cells begin.
        case level(Int)
        /// Higher or lower than now by as much.
        case higher(Int)
    }

    /// A corner of the grid at a height.
    private struct Corner: Hashable {
        var place: SIMD2<Int>
        var height: Int32
    }

    /// Everything is counted in parts of a step. `base` is where a cell begins, when there are layers below.
    mutating func lean(_ places: some Sequence<SIMD2<Int>>, to goal: Lean, side: UInt16, on base: (SIMD2<Int>) -> LevelStack.Base) {
        let ends = LevelRelief.ends, chosen = Set(places.filter { self[$0].exists }), limit = Int32(LevelCell.highest * LevelCell.parts)
        /// How high the corners of a cell are that people see from above.
        func top(_ cell: LevelCell, _ base: LevelStack.Base) -> SIMD4<Int32> {
            var column = LevelStack.Column(base: base)
            _ = column.add(cell, elevation: nil)
            return column.base.corners.corners
        }
        func rise(_ cell: inout LevelCell, _ corner: Int, by way: Int32) { cell.rise[corner] = Int16(min(max(Int32(cell.rise[corner]) + way, -limit), limit)) }
        var moves: [Corner: Int32] = [:]
        update(chosen) { place, cell in
            let start = base(place), old = top(cell, start)
            switch goal {
            case .level(let height):
                cell.slope = nil
                cell.rise = SIMD4(repeating: Int16(min(max(Int32(height - cell.peak - Int(cell.lift)), -limit), limit)))
            case .higher(let way): for corner in 0..<4 { rise(&cell, corner, by: Int32(way)) }
            }
            cell.settle()
            if cell.side == 0 { cell.side = side }
            let new = top(cell, start)
            for corner in 0..<4 where new[corner] != old[corner] { moves[Corner(place: place &+ ends[corner], height: old[corner])] = new[corner] &- old[corner] }
        }
        // Whatever touches one of these corners, no matter from which side.
        var beside: Set<SIMD2<Int>> = []
        for corner in moves.keys { for end in ends { beside.insert(corner.place &- end) } }
        update(beside.subtracting(chosen)) { place, cell in
            guard cell.exists else { return }
            let old = top(cell, base(place))
            for corner in 0..<4 { if let way = moves[Corner(place: place &+ ends[corner], height: old[corner])] { rise(&cell, corner, by: way) } }
            cell.settle()
        }
    }
}
