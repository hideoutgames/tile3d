import Foundation
import simd

/// Dividing cells into smaller ones, for building on a finer grid. Nothing looks different after that. Only walls with a slope on top may show other
/// rows of their tiles near the ground, because each part counts its own.
nonisolated extension LevelMap {
    /// Whether every cell can be divided this often. Pictures need whole pixels, and a level only reaches so far.
    func canBeRefined(by count: Int) -> Bool {
        guard count > 1 else { return count == 1 }
        guard cell % count == 0, paints.allSatisfy({ $0.size % count == 0 }), paints.count * (count * count + 1) < Int(UInt16.max) else { return false }
        guard chunks.count * count * count <= Self.mostChunks else { return false }
        return roughBounds.map { max(-$0.low.min(), $0.high.max() + 1) * count <= Self.limit } ?? true
    }

    /// More than this would take too much memory and time.
    private static let mostChunks = 1500

    func refined(by count: Int) -> LevelMap {
        guard count > 1 else { return self }
        var map = LevelMap(cell: cell / count, tile: tile, step: step, density: density)
        (map.placement, map.elevation, map.isSolid, map.hasShades) = (placement, elevation, isSolid, hasShades)
        var tiles: [UInt16: [UInt16]] = [:], pictures: [UInt16: UInt16] = [0: 0]
        /// The parts of a single tile, row by row.
        func parts(_ number: UInt16) -> [UInt16]? {
            if let known = tiles[number] { return known }
            guard let paint = paint(number)?.refined(by: count) else { return nil }
            let next = (0..<count * count).map { map.number(of: paint.part($0 % count, $0 / count, 1, 1)) }
            tiles[number] = next
            return next
        }
        func picture(_ number: UInt16) -> UInt16 {
            if let known = pictures[number] { return known }
            let next = paint(number).map { map.number(of: $0.refined(by: count)) } ?? 0
            pictures[number] = next
            return next
        }
        let size = Chunk.size, corners = Int32(count)
        for (key, chunk) in chunks {
            var pieces = [[LevelCell]](repeating: [LevelCell](repeating: LevelCell(), count: size * size), count: count * count)
            for index in chunk.cells.indices where !chunk.cells[index].isEmpty {
                let cell = chunk.cells[index], floor = parts(cell.floor), top = parts(cell.top), side = picture(cell.side), relief = LevelRelief(SIMD4<Int32>(truncatingIfNeeded: cell.rise))
                for row in 0..<count {
                    for column in 0..<count {
                        var next = cell
                        (next.floor, next.top, next.side, next.picture) = (floor?[row * count + column] ?? 0, top?[row * count + column] ?? 0, side, 0)
                        if let slope = cell.slope {
                            let step = switch slope.side {
                            case .north: count - 1 - row
                            case .east: column
                            case .south: row
                            case .west: count - 1 - column
                            }
                            next.slope = LevelSlope(side: slope.side, part: slope.part * count + step, count: slope.count * count, isStairs: slope.isStairs)
                        }
                        if !relief.isLevel {
                            let (x, y) = (Int32(column), Int32(row))
                            next.rise = SIMD4<Int16>(truncatingIfNeeded: SIMD4(relief.at(x, y + 1, of: corners), relief.at(x + 1, y + 1, of: corners), relief.at(x + 1, y, of: corners), relief.at(x, y, of: corners)))
                        }
                        // A picture has its foot in the front row.
                        if cell.picture != 0, column == 0, row == count - 1 { (next.picture, next.foot) = (picture(cell.picture), cell.foot * count) } else { next.foot = 1 }
                        let place = SIMD2(index % size, index / size) &* count &+ SIMD2(column, row)
                        pieces[place.y / size * count + place.x / size][place.y % size * size + place.x % size] = next
                    }
                }
            }
            for (index, cells) in pieces.enumerated() { map.fill(key &* count &+ SIMD2(index % count, index / count), with: cells) }
        }
        forEachPaintedSide { place, side, step, number in
            guard let paint = paint(number)?.refined(by: count) else { return }
            for index in 0..<count {
                // From left to right, seen from outside.
                let spot = switch side {
                case .south: SIMD2(index, count - 1)
                case .east: SIMD2(count - 1, count - 1 - index)
                case .north: SIMD2(count - 1 - index, 0)
                case .west: SIMD2(0, index)
                }
                map[place &* count &+ spot, side, step] = map.number(of: paint.part(index, 0, 1, count))
            }
        }
        return map
    }
}
