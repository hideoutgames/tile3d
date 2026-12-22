import Foundation
import simd

nonisolated extension Mesh {
    /// Adds the six sides of a block. Sides that touch another block cancel out, so nothing is hidden inside.
    mutating func addBlock(at corner: SIMD3<Float>, size: Float, uv: (BlockSide) -> [SIMD2<Float>], sheet: UUID) {
        addBlocks(at: corner, count: .one, size: size, uv: { side, _ in uv(side) }, sheet: sheet)
    }

    /// Fills a box with blocks and leaves only the skin. Space that is already filled stays as it is, apart from the
    /// texture of sides that can be seen.
    mutating func addBlocks(at corner: SIMD3<Float>, count: SIMD3<Int>, size: Float,
                            uv: (BlockSide, SIMD2<Int>) -> [SIMD2<Float>], sheet: UUID) {
        let filled = filledCells(at: corner, count: count, size: size)
        var builder = MeshBuilder(self)
        for z in 0..<count.z {
            for y in 0..<count.y {
                for x in 0..<count.x {
                    let cell = SIMD3(x, y, z)
                    for side in BlockSide.allCases {
                        let next = cell &+ side.step
                        let isInside = all(next .>= 0) && all(next .< count)
                        // Neighbors look at the same place, so one of the two is enough.
                        if isInside, side.step.x + side.step.y + side.step.z < 0 { continue }
                        if isInside, filled == nil { continue }
                        let base = SIMD3<Float>(Float(x), Float(y), Float(z))
                        let points = side.corners.map { corner + (base + $0) * size }
                        let known = builder.face(at: points)
                        if isInside {
                            if let known { builder.drop(known) }
                        } else if known != nil || filled?[(z * count.y + y) * count.x + x] != true {
                            builder.add(points, uv: uv(side, side.place(of: cell, in: count)), sheet: sheet, meeting: .join)
                        }
                    }
                }
            }
        }
        self = builder.mesh
    }

    /// Which cells of a box are inside the model. A cell is inside when it is enclosed along every axis, so that single
    /// tiles do not count as walls of something. Nil when the model does not reach into the box.
    private func filledCells(at corner: SIMD3<Float>, count: SIMD3<Int>, size: Float) -> [Bool]? {
        let far = corner + SIMD3<Float>(Float(count.x), Float(count.y), Float(count.z)) * size
        guard let bounds, all(bounds.min .< far - size * 0.25), all(bounds.max .> corner + size * 0.25) else { return nil }
        var result = [Bool](repeating: true, count: count.x * count.y * count.z)

        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            var direction = SIMD3<Float>.zero
            direction[axis] = 1
            // Where the model crosses the middle line of each column of cells, and whether it closes there.
            var crossings = [[(place: Float, closes: Bool)]](repeating: [], count: count[u] * count[v])
            for (index, face) in faces.enumerated() {
                let points = positions(of: index)
                let low = points.dropFirst().reduce(points[0], simd_min), high = points.dropFirst().reduce(points[0], simd_max)
                func cells(_ side: Int) -> ClosedRange<Int>? {
                    let first = max(Int(((low[side] - corner[side]) / size - 0.5).rounded(.up)), 0)
                    let last = min(Int(((high[side] - corner[side]) / size - 0.5).rounded(.down)), count[side] - 1)
                    return first <= last ? first...last : nil
                }
                guard let us = cells(u), let vs = cells(v) else { continue }
                let slope = normal(of: index)[axis]
                guard abs(slope) > 1e-4 else { continue }
                for vCell in vs {
                    for uCell in us {
                        var origin = SIMD3<Float>.zero
                        origin[u] = corner[u] + (Float(uCell) + 0.5) * size
                        origin[v] = corner[v] + (Float(vCell) + 0.5) * size
                        origin[axis] = low[axis] - size
                        let ray = Ray(origin: origin, direction: direction)
                        var distance = ray.distance(toTriangle: points[0], points[1], points[2])
                        if distance == nil, face.count == 4 { distance = ray.distance(toTriangle: points[0], points[2], points[3]) }
                        if let distance { crossings[vCell * count[u] + uCell].append((origin[axis] + distance, slope > 0)) }
                    }
                }
            }
            for vCell in 0..<count[v] {
                for uCell in 0..<count[u] {
                    let column = crossings[vCell * count[u] + uCell]
                    for step in 0..<count[axis] {
                        let middle = corner[axis] + (Float(step) + 0.5) * size
                        var ahead = 0, behind = 0
                        for crossing in column {
                            if crossing.place > middle { ahead += crossing.closes ? 1 : -1 } else { behind += crossing.closes ? -1 : 1 }
                        }
                        if ahead > 0, behind > 0 { continue }
                        var cell = SIMD3<Int>.zero
                        (cell[u], cell[v], cell[axis]) = (uCell, vCell, step)
                        result[(cell.z * count.y + cell.y) * count.x + cell.x] = false
                    }
                }
            }
        }
        return result
    }
}

nonisolated enum BlockSide: CaseIterable, Sendable {
    case top, bottom, front, back, right, left

    /// Counterclockwise corners of a unit cube side, starting bottom left as seen from outside.
    var corners: [SIMD3<Float>] {
        switch self {
        case .top: [SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        case .bottom: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(0, 0, 1)]
        case .front: [SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)]
        case .back: [SIMD3(1, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)]
        case .right: [SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)]
        case .left: [SIMD3(0, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(0, 1, 0)]
        }
    }

    /// The neighbor that this side looks at.
    var step: SIMD3<Int> {
        switch self {
        case .top: SIMD3(0, 1, 0)
        case .bottom: SIMD3(0, -1, 0)
        case .front: SIMD3(0, 0, 1)
        case .back: SIMD3(0, 0, -1)
        case .right: SIMD3(1, 0, 0)
        case .left: SIMD3(-1, 0, 0)
        }
    }

    /// Where a cell sits on this side of a box, counted from the bottom left as seen from outside.
    func place(of cell: SIMD3<Int>, in size: SIMD3<Int>) -> SIMD2<Int> {
        switch self {
        case .top: SIMD2(cell.x, size.z - 1 - cell.z)
        case .bottom: SIMD2(cell.x, cell.z)
        case .front: SIMD2(cell.x, cell.y)
        case .back: SIMD2(size.x - 1 - cell.x, cell.y)
        case .right: SIMD2(size.z - 1 - cell.z, cell.y)
        case .left: SIMD2(cell.z, cell.y)
        }
    }
}
