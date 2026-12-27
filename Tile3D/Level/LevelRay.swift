import Foundation
import simd

/// Where a finger meets a level.
nonisolated struct LevelHit: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        /// The ground, or the empty grid where nothing is yet.
        case ground
        /// The upper side of something raised.
        case top
        /// One step of a wall, counted from where its cell begins.
        case side(LevelSide, Int)
        /// The underside of an opening.
        case under
        /// Something that stands on the cell, such as a tree. It may be much larger.
        case picture
    }

    var cell: SIMD2<Int>
    var part: Part
    /// The topmost layer with something at this place, or nil on the empty grid.
    var layer: Int?
    /// In cells and steps.
    var point: SIMD3<Float>
    /// As a multiple of the length of the ray.
    var distance: Float

    /// The cell in front of a wall, or the one that was touched.
    var front: SIMD2<Int> { if case .side(let side, _) = part { cell &+ side.way } else { cell } }
}

nonisolated extension LevelStack {
    /// Into the grid, where cells and steps are 1.
    var toGrid: simd_float4x4 {
        simd_float4x4(scale: SIMD3(1 / cellLength, 1 / stepLength, 1 / cellLength)) * maps[0].placement.matrix.inverse
    }

    var fromGrid: simd_float4x4 { maps[0].placement.matrix * simd_float4x4(scale: SIMD3(cellLength, stepLength, cellLength)) }

    /// The cell below a finger at a height, whatever is in between.
    func cell(_ ray: Ray, at height: Float) -> SIMD2<Int>? {
        let matrix = toGrid, start = matrix.transform(point: ray.origin), way = matrix.transform(direction: ray.direction)
        guard abs(way.y) > 1e-6, case let distance = (height - start.y) / way.y, distance > 0 else { return nil }
        let point = start + way * distance
        guard abs(point.x) < Float(LevelMap.limit), abs(point.z) < Float(LevelMap.limit) else { return nil }
        return SIMD2(Int(point.x.rounded(.down)), Int(point.z.rounded(.down)))
    }

    /// The first thing that a ray in the scene meets. Where the level has nothing, that is the grid at a height in steps.
    func hit(_ ray: Ray, grid: Int = 0) -> LevelHit? {
        let matrix = toGrid
        let start = matrix.transform(point: ray.origin), way = matrix.transform(direction: ray.direction)
        let bounds = maps.indices.filter { !hidden.contains($0) }.compactMap { maps[$0].roughBounds }
        var low = SIMD2<Int>(repeating: .max), high = SIMD2<Int>(repeating: .min)
        for bound in bounds { (low, high) = (pointwiseMin(low, bound.low), pointwiseMax(high, bound.high)) }
        var result: LevelHit?
        if !bounds.isEmpty, let hit = trace(start, way, low: low, high: high &+ 1) { result = hit }
        // The empty grid.
        if abs(way.y) > 1e-6 {
            let distance = (Float(grid) - start.y) / way.y
            if distance > 0, distance < result?.distance ?? .infinity {
                let point = start + way * distance, cell = SIMD2<Int>(SIMD2(point.x, point.z).rounded(.down))
                if abs(point.x) < Float(LevelMap.limit), abs(point.z) < Float(LevelMap.limit), top(at: cell) == nil {
                    result = LevelHit(cell: cell, part: .ground, layer: nil, point: point, distance: distance)
                }
            }
        }
        return result
    }

    /// Goes from cell to cell along the ray.
    private func trace(_ start: SIMD3<Float>, _ way: SIMD3<Float>, low: SIMD2<Int>, high: SIMD2<Int>) -> LevelHit? {
        let origin = SIMD2(start.x, start.z), step = SIMD2(way.x, way.z)
        // Only the part of the ray that is over the level.
        var near: Float = 0, far = Float.infinity, entered: LevelSide?
        for axis in 0..<2 {
            if abs(step[axis]) < 1e-7 {
                guard origin[axis] >= Float(low[axis]), origin[axis] < Float(high[axis]) else { return nil }
            } else {
                let a = (Float(low[axis]) - origin[axis]) / step[axis], b = (Float(high[axis]) - origin[axis]) / step[axis]
                if min(a, b) > near { (near, entered) = (min(a, b), axis == 0 ? (step.x > 0 ? .west : .east) : (step.y > 0 ? .north : .south)) }
                far = min(far, max(a, b))
            }
        }
        guard near < far else { return nil }
        if !far.isFinite { far = near + 1e6 }
        let entry = origin + step * (near + 1e-5 * max(1, abs(near)))
        var cell = SIMD2<Int>(entry.rounded(.down)), time = near
        cell = pointwiseMin(pointwiseMax(cell, low), high &- 1)
        for _ in 0..<4 * LevelMap.limit {
            // Where the ray leaves this cell.
            var next = far, side: LevelSide?
            for axis in 0..<2 where abs(step[axis]) > 1e-7 {
                let border = Float(cell[axis] + (step[axis] > 0 ? 1 : 0)), at = (border - origin[axis]) / step[axis]
                if at < next { (next, side) = (at, axis == 0 ? (step.x > 0 ? .east : .west) : (step.y > 0 ? .south : .north)) }
            }
            if let hit = hit(in: cell, start, way, from: time, to: max(next, time), entered: entered) { return hit }
            guard let side, next < far else { return nil }
            cell = cell &+ side.way
            guard cell.x >= low.x, cell.y >= low.y, cell.x < high.x, cell.y < high.y else { return nil }
            (time, entered) = (next, side.opposite)
        }
        return nil
    }

    /// What a ray meets while it is over one cell.
    private func hit(in cell: SIMD2<Int>, _ start: SIMD3<Float>, _ way: SIMD3<Float>, from: Float, to: Float, entered: LevelSide?) -> LevelHit? {
        let parts = Float(LevelCell.parts), corner = SIMD2(start.x - Float(cell.x), start.z - Float(cell.y)), across = SIMD2(way.x, way.z)
        var column = Column(), best: LevelHit?
        func offer(_ part: LevelHit.Part, _ layer: Int, _ distance: Float) {
            guard distance >= from - 1e-4, distance <= to + 1e-4 else { return }
            // Of two that lie on each other, the upper layer is the one that can be seen.
            guard distance <= (best?.distance ?? .infinity) + 1e-4 else { return }
            best = LevelHit(cell: cell, part: part, layer: layer, point: start + way * distance, distance: distance)
        }
        /// How high the ray is, in parts of a step like everything here.
        func height(_ time: Float) -> Float { (start.y + way.y * time) * parts }
        /// Where the ray goes through something with these corners, from above or from below.
        func crossing(_ corners: LevelRelief, fromAbove isAbove: Bool) -> Float? {
            if corners.isLevel { return abs(way.y) > 1e-7 && (way.y < 0) == isAbove ? (Float(corners.corners.x) / parts - start.y) / way.y : nil }
            // Bent ones are flat on both sides of their fold.
            let isFirst = corners.foldsThroughFirst, slant = isFirst ? across.x + across.y : across.x - across.y, gap = isFirst ? 1 - corner.x - corner.y : corner.y - corner.x
            func over(_ time: Float) -> Float { height(time) - corners.at(corner + across * time) }
            var last = (time: from, over: over(from))
            for time in [abs(slant) < 1e-7 ? from : min(max(gap / slant, from), to), to] {
                let next = (time: time, over: over(time)), fall = last.over - next.over
                if isAbove ? last.over >= -1 && next.over <= 0 : last.over < 0 && next.over >= 0 {
                    return abs(fall) < 1e-6 ? last.time : last.time + (next.time - last.time) * min(max(last.over / fall, 0), 1)
                }
                last = next
            }
            return nil
        }
        let entry = corner + across * from, first = height(from)
        for (layer, map) in maps.enumerated() {
            let own = map[cell], base = column.add(own, elevation: map.elevation)
            guard own.exists, !hidden.contains(layer) else { continue }
            let start = own.start(on: base), top = own.top(on: base)
            /// Everything but the upper side.
            func corners(_ height: Int) -> LevelRelief { LevelRelief(start.corners &+ Int32(height * LevelCell.parts)) }
            var ground = own.foot(on: base)
            if own.height == 0, own.slope == nil, let slope = base.slope { ground = ground + slope.relief }
            // The wall between lower ground and this cell belongs to this one.
            if let entered, way.y < 0, first < ground.at(entry) - 1, let below = edge(of: layer, at: cell &+ entered.way, entry - SIMD2<Float>(entered.way), on: base.corners.at(entry)), first > below - 1 { offer(.ground, layer, from) }
            if own.floor != 0, own.solid & 1 == 0, own.solid != 0 || own.slope == nil, let distance = crossing(ground, fromAbove: true) ?? crossing(ground, fromAbove: false) { offer(.ground, layer, distance) }
            for run in own.runs {
                let isTop = run.upperBound == own.height, low = corners(run.lowerBound), high = isTop ? top : corners(run.upperBound)
                // A wall that the ray comes to from the cell before. Its rows hang from the upper side, or from where that would be without a slope.
                if let entered, first >= low.at(entry), first < high.at(entry) {
                    let row = isTop ? own.rows - 1 - Int(((top.at(entry) - first) / parts).rounded(.down)) : Int(((first - corners(0).at(entry) + Float(own.cut)) / parts).rounded(.down))
                    offer(.side(entered, max(row, 0)), layer, from)
                }
                if !isTop || own.slope == nil, let distance = crossing(high, fromAbove: true) { offer(.top, layer, distance) }
                if run.lowerBound > 0, let distance = crossing(low, fromAbove: false) { offer(.under, layer, distance) }
            }
            // Stairs count as a ramp here, because nobody can tell the difference with a finger.
            if let slope = own.slope {
                let ramp = top + slope.relief, foot = own.solid == 0 ? ground : top, part = own.solid == 0 ? LevelHit.Part.ground : .top
                // Coming from the side below the slope means that the ray meets its wall.
                if first <= ramp.at(entry), first > foot.at(entry) { offer(part, layer, from) } else if let distance = crossing(ramp, fromAbove: true) { offer(part, layer, distance) }
            }
        }
        return best
    }

    /// How high the ground of a cell is where a ray leaves it, in parts of a step. Nil where the layer has nothing, and where the one below it has
    /// another height, because then that one has the wall.
    private func edge(of layer: Int, at cell: SIMD2<Int>, _ place: SIMD2<Float>, on height: Float) -> Float? {
        let base = base(of: layer, at: cell), own = maps[layer][cell]
        return own.exists && abs(base.corners.at(place) - height) < 1 ? own.foot(on: base).at(place) : nil
    }
}
