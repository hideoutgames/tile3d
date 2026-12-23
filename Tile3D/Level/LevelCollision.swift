import Foundation
import simd

/// Turns levels into shapes that a game bumps into: as few boxes as possible for floors and walls, and one wedge for a whole ramp or stairs.
nonisolated struct LevelCollision {
    private let stack: LevelStack
    private let low: SIMD2<Int>
    private let size: SIMD2<Int>
    /// Solid steps by cell, and the levels that need a floor of their own, both as in `LevelStack.bits`.
    private var solid: [UInt64]
    private var floors: [UInt64]
    private var slopes: [Slope] = []

    private struct Slope {
        var place: SIMD2<Int>
        /// The step that it begins on.
        var level: Int
        var slope: LevelSlope
    }

    /// The largest level that is looked at as a whole, in cells.
    private static let largest = 4_000_000

    init?(_ stack: LevelStack) {
        var solidStack = stack
        solidStack.maps = stack.maps.filter(\.isSolid)
        guard !solidStack.maps.isEmpty else { return nil }
        let bounds = solidStack.maps.compactMap(\.bounds)
        guard let first = bounds.first else { return nil }
        let low = bounds.reduce(first.low) { pointwiseMin($0, $1.low) }, high = bounds.reduce(first.high) { pointwiseMax($0, $1.high) }
        size = high &- low &+ 1
        guard size.x * size.y <= Self.largest else { return nil }
        (self.stack, self.low) = (stack, low)
        solid = [UInt64](repeating: 0, count: size.x * size.y)
        floors = solid
        for key in solidStack.keys {
            let chunks = stack.maps.map { $0.chunks[key] }
            for index in 0..<LevelMap.Chunk.size * LevelMap.Chunk.size {
                let place = key &* LevelMap.Chunk.size &+ SIMD2(index % LevelMap.Chunk.size, index / LevelMap.Chunk.size)
                add(chunks.map { $0?.cells[index] ?? LevelCell() }, at: place)
            }
        }
        fillAroundPits()
    }

    private func index(_ place: SIMD2<Int>) -> Int? {
        let local = place &- low
        return local.x >= 0 && local.y >= 0 && local.x < size.x && local.y < size.y ? local.y * size.x + local.x : nil
    }

    private mutating func add(_ cells: [LevelCell], at place: SIMD2<Int>) {
        guard let index = index(place) else { return }
        var column = LevelStack.Column(), walls: UInt64 = 0, levels: UInt64 = 0, mark = LevelMark.automatic, slope: Slope?
        for (layer, cell) in cells.enumerated() {
            let map = stack.maps[layer], start = column.add(cell, elevation: map.elevation)
            guard map.isSolid else { continue }
            if cell.mark != .automatic { mark = cell.mark }
            guard cell.exists else { continue }
            if cell.floor != 0 || cell.solid & 1 != 0 { levels |= LevelStack.bits(start.height - cell.depth..<start.height - cell.depth + 1) }
            walls |= LevelStack.bits(cell.solid, from: start.height)
            if let own = cell.slope { slope = Slope(place: place, level: start.height + cell.height, slope: own) }
        }
        if mark == .open { (walls, slope) = (0, nil) }
        if mark == .blocked {
            // Where nothing is, that makes a wall that nobody sees, such as around the edge of a level.
            let height = column.base.height, count = max(Int((Float(2 * stack.cell) / Float(stack.step)).rounded(.up)), 1)
            walls |= LevelStack.bits(height..<height + count)
            slope = nil
        }
        // A floor that lies right on something solid needs no shape of its own.
        (solid[index], floors[index]) = (walls, levels & ~(walls << 1))
        if let slope { slopes.append(slope) }
    }

    /// Whoever falls into a pit must not get below the ground around it.
    private mutating func fillAroundPits() {
        let ground = floors.map { $0 == 0 ? nil : $0.trailingZeroBitCount as Int? }
        for y in 0..<size.y {
            for x in 0..<size.x {
                let index = y * size.x + x
                guard let own = ground[index] else { continue }
                for side in LevelSide.allCases {
                    let next = SIMD2(x, y) &+ side.way
                    guard next.x >= 0, next.y >= 0, next.x < size.x, next.y < size.y, let other = ground[next.y * size.x + next.x], other < own else { continue }
                    solid[index] |= LevelStack.bits(other - LevelStack.bitShift..<own - LevelStack.bitShift)
                }
                floors[index] &= ~(solid[index] << 1)
            }
        }
    }

    // MARK: Shapes

    /// A box counted in cells and steps. Those without a height are floors.
    struct Box: Equatable {
        var low: SIMD3<Int>
        var high: SIMD3<Int>
    }

    /// As few boxes as it takes to fill everything that is solid. What is below a ramp belongs to that.
    var boxes: [Box] {
        var rest = solid, result: [Box] = []
        for wedge in wedges {
            for y in wedge.low.y..<wedge.high.y {
                for x in wedge.low.x..<wedge.high.x {
                    guard let index = index(SIMD2(x, y)), let slope = slopes.first(where: { $0.place == SIMD2(x, y) }), slope.level > wedge.level else { continue }
                    rest[index] &= ~LevelStack.bits(wedge.level..<slope.level)
                }
            }
        }
        for index in rest.indices {
            while rest[index] != 0 {
                let start = rest[index].trailingZeroBitCount, length = (~(rest[index] >> UInt64(start))).trailingZeroBitCount
                let run: UInt64 = (length >= 64 ? .max : 1 << UInt64(length) - 1) << UInt64(start)
                let place = SIMD2(index % size.x, index / size.x), area = largestArea(from: place) { rest[$0] & run == run }
                for y in place.y..<place.y + area.y { for x in place.x..<place.x + area.x { rest[y * size.x + x] &= ~run } }
                let corner = low &+ place
                result.append(Box(
                    low: SIMD3(corner.x, start - LevelStack.bitShift, corner.y), high: SIMD3(corner.x + area.x, start + length - LevelStack.bitShift, corner.y + area.y)))
            }
        }
        return result
    }

    /// The same for floors.
    var floorBoxes: [Box] {
        // What is below a wall or a ramp belongs to the floor around it, which makes that one piece.
        var rest = floors, result: [Box] = []
        let hidden = solid.map { $0 | $0 << 1 }
        for index in rest.indices {
            while rest[index] != 0 {
                let level = rest[index].trailingZeroBitCount, bit: UInt64 = 1 << UInt64(level)
                let place = SIMD2(index % size.x, index / size.x), area = largestArea(from: place) { rest[$0] & bit != 0 || hidden[$0] & bit != 0 }
                for y in place.y..<place.y + area.y { for x in place.x..<place.x + area.x { rest[y * size.x + x] &= ~bit } }
                let corner = low &+ place, height = level - LevelStack.bitShift
                result.append(Box(low: SIMD3(corner.x, height, corner.y), high: SIMD3(corner.x + area.x, height, corner.y + area.y)))
            }
        }
        return result
    }

    /// Grows from one cell to a rectangle, first in one direction and then in the other. The better one of both ways wins.
    private func largestArea(from place: SIMD2<Int>, _ belongs: (Int) -> Bool) -> SIMD2<Int> {
        func isFree(_ x: Int, _ y: Int) -> Bool { x < size.x && y < size.y && belongs(y * size.x + x) }
        var wide = SIMD2(1, 1)
        while isFree(place.x + wide.x, place.y) { wide.x += 1 }
        while (0..<wide.x).allSatisfy({ isFree(place.x + $0, place.y + wide.y) }) { wide.y += 1 }
        var deep = SIMD2(1, 1)
        while isFree(place.x, place.y + deep.y) { deep.y += 1 }
        while (0..<deep.y).allSatisfy({ isFree(place.x + deep.x, place.y + $0) }) { deep.x += 1 }
        return wide.x * wide.y >= deep.x * deep.y ? wide : deep
    }

    /// Something that rises evenly from one side to the other.
    struct Wedge: Equatable {
        var low: SIMD2<Int>
        var high: SIMD2<Int>
        var side: LevelSide
        /// In steps: the ground below it, and where it begins and ends.
        var level: Int
        var start: Float
        var end: Float
    }

    /// Whole ramps instead of single cells.
    var wedges: [Wedge] {
        struct Key: Hashable { var place: SIMD2<Int>, level: Int, side: LevelSide, count: Int, part: Int }
        func key(_ slope: Slope) -> Key { Key(place: slope.place, level: slope.level, side: slope.slope.side, count: slope.slope.count, part: slope.slope.part) }
        func next(_ key: Key, _ way: Int) -> Key {
            var next = key
            next.place = key.place &+ key.side.way &* way
            next.part += way
            if next.part >= key.count { (next.part, next.level) = (0, key.level + 1) }
            if next.part < 0 { (next.part, next.level) = (key.count - 1, key.level - 1) }
            return next
        }
        let all = Set(slopes.map(key))
        var result: [Wedge] = []
        for first in all.filter({ !all.contains(next($0, -1)) }).sorted(by: { ($0.place.y, $0.place.x) < ($1.place.y, $1.place.x) }) {
            var last = first, length = 1
            while all.contains(next(last, 1)) { (last, length) = (next(last, 1), length + 1) }
            let start = Float(first.level) + Float(first.part) / Float(first.count), low = pointwiseMin(first.place, last.place), high = pointwiseMax(first.place, last.place) &+ 1
            let wedge = Wedge(low: low, high: high, side: first.side, level: first.level, start: start, end: start + Float(length) / Float(first.count))
            // The same one right beside it makes it wider.
            let across = SIMD2(abs(first.side.way.y), abs(first.side.way.x))
            if let twin = result.firstIndex(where: { other in
                other.side == wedge.side && other.level == wedge.level && other.start == wedge.start && other.end == wedge.end
                    && other.low &+ across &* (other.high &- other.low) == wedge.low && other.high &* (1 &- across) == wedge.high &* (1 &- across)
            }) {
                result[twin].high = wedge.high
            } else {
                result.append(wedge)
            }
        }
        return result
    }

    /// Every shape as a part of its own.
    func mesh(sheet: UUID) -> Mesh {
        var vertices: [Vertex] = [], faces: [Face] = []
        let scale = SIMD3(stack.cellLength, stack.stepLength, stack.cellLength)
        /// The lower corners counterclockwise seen from above, and the upper ones over them.
        func add(_ below: [SIMD3<Float>], _ above: [SIMD3<Float>]) {
            let first = Int32(vertices.count)
            vertices += (below + above).map { Vertex(position: $0) }
            var sides: [SIMD4<Int32>] = [SIMD4(3, 2, 1, 0), SIMD4(4, 5, 6, 7)]
            for corner in 0..<4 { sides.append(SIMD4(Int32(corner), Int32((corner + 1) % 4), Int32((corner + 1) % 4 + 4), Int32(corner + 4))) }
            for side in sides {
                // A wedge has no height at one end.
                var corners: [Int32] = []
                for corner in 0..<4 {
                    let number = side[corner], place = (below + above)[Int(number)]
                    let same = Int32((below + above).firstIndex { simd_distance_squared($0, place) < 1e-10 }!)
                    if !corners.contains(same) { corners.append(same) }
                }
                guard corners.count >= 3 else { continue }
                faces.append(Face(corners: SIMD4(corners[0], corners[1], corners[2], corners.count > 3 ? corners[3] : -1) &+ SIMD4(first, first, first, corners.count > 3 ? first : 0), uv: .zero, sheet: sheet))
            }
        }
        func corners(_ low: SIMD2<Int>, _ high: SIMD2<Int>, _ height: (SIMD2<Float>) -> Float) -> [SIMD3<Float>] {
            [SIMD2(low.x, high.y), SIMD2(high.x, high.y), SIMD2(high.x, low.y), SIMD2(low.x, low.y)].map { corner in
                let place = SIMD2<Float>(corner)
                return SIMD3(place.x * scale.x, height(place), place.y * scale.z)
            }
        }
        // Games fall through a floor without any body.
        let thickness = scale.x / 2
        for box in floorBoxes {
            let top = Float(box.high.y) * scale.y
            add(corners(SIMD2(box.low.x, box.low.z), SIMD2(box.high.x, box.high.z)) { _ in top - thickness }, corners(SIMD2(box.low.x, box.low.z), SIMD2(box.high.x, box.high.z)) { _ in top })
        }
        for box in boxes {
            add(corners(SIMD2(box.low.x, box.low.z), SIMD2(box.high.x, box.high.z)) { _ in Float(box.low.y) * scale.y },
                corners(SIMD2(box.low.x, box.low.z), SIMD2(box.high.x, box.high.z)) { _ in Float(box.high.y) * scale.y })
        }
        for wedge in wedges {
            let way = SIMD2<Float>(wedge.side.way), middle = (SIMD2<Float>(wedge.low) + SIMD2<Float>(wedge.high)) / 2
            add(corners(wedge.low, wedge.high) { _ in Float(wedge.level) * scale.y }, corners(wedge.low, wedge.high) { place in
                (dot(place - middle, way) > 0 ? wedge.end : wedge.start) * scale.y
            })
        }
        var mesh = Mesh(vertices: vertices, faces: faces)
        mesh.removeUnusedVertices()
        if stack.maps[0].placement.matrix != .identity { mesh.transform(by: stack.maps[0].placement.matrix) }
        return mesh
    }
}
