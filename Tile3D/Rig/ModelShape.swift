import Foundation
import simd

/// A model as solid cells, turned so that it faces positive z and stands on y = 0 with its middle at x = 0. Skeletons are fitted to this.
nonisolated struct ModelShape: Sendable {
    struct Box: Sendable, Equatable {
        var min: SIMD3<Float>
        var max: SIMD3<Float>

        var size: SIMD3<Float> { max - min }
        var center: SIMD3<Float> { (min + max) / 2 }

        init?(_ points: some Sequence<SIMD3<Float>>) {
            var low = SIMD3<Float>(repeating: .infinity), high = -low
            for point in points { (low, high) = (simd_min(low, point), simd_max(high, point)) }
            guard low.x <= high.x else { return nil }
            (min, max) = (low, high)
        }
    }

    let facing: Facing
    let grid: SolidGrid
    let box: Box
    /// How much of the model has a counterpart on the other side, from 0 to 1.
    let symmetry: Float
    /// The place in the model that is the origin here.
    private let origin: SIMD3<Float>

    /// Returns nil when there is nothing to look at.
    init?(_ meshes: [Mesh], facing: Facing) {
        self.init(SolidGrid(meshes, turnedBy: facing.turn.inverse, isLinked: false), .zero, facing)
    }

    /// `place` is where the origin of the grid lies in the model, once that has been turned.
    private init?(_ grid: SolidGrid, _ place: SIMD3<Float>, _ facing: Facing) {
        guard let box = grid.box, box.size.max() > 1e-3 else { return nil }
        let middle = Self.middle(of: grid, box, scene: -place.x), start = SIMD3(middle.x, box.min.y, box.center.z)
        self.facing = facing
        symmetry = middle.symmetry
        self.grid = grid.moved(by: -start)
        self.box = Box([box.min - start, box.max - start])!
        origin = facing.turn.act(place + start)
    }

    /// The same model seen from the next side.
    var next: ModelShape? { ModelShape(grid.turned, facing.next.turn.inverse.act(origin), facing.next) }

    /// Finds the plane between left and right. Things that are only on one side, such as a sword, do not move it. `scene` is where the middle of
    /// the scene is, because many people build around that.
    private static func middle(of grid: SolidGrid, _ box: Box, scene: Float) -> (x: Float, symmetry: Float) {
        let lines = grid.lines[0], width = grid.count.x, volume = grid.cells.reduce(0) { $0 + $1.volume }
        func center(_ low: Float, _ high: Float) -> Float? {
            let part = grid.cells.lazy.filter { $0.center.y > box.min.y + box.size.y * low && $0.center.y < box.min.y + box.size.y * high }
            return Box(part.flatMap { cell in [cell.center - grid.size(of: cell) / 2, cell.center + grid.size(of: cell) / 2] }).map(\.center.x)
        }
        func symmetry(_ x: Float) -> Float {
            let twins = grid.twins(across: x)
            return grid.cells.reduce(0) { sum, cell in
                let place = Int(cell.place), own = place % width
                return twins[own].map { grid.isSolid(place + $0 - own) } ?? false ? sum + cell.volume : sum
            } / volume
        }
        // Sides tell the exact place, because each one has a counterpart that is as far away.
        var sides = [Float](repeating: 0, count: width + 1)
        for cell in grid.cells {
            let place = Int(cell.place), own = place % width, size = grid.size(of: cell)
            if !grid.isSolid(place - 1) { sides[own] += size.y * size.z }
            if !grid.isSolid(place + 1) { sides[own + 1] += size.y * size.z }
        }
        let all = sides.reduce(0, +)
        func exactness(_ x: Float) -> Float {
            sides.indices.filter { side in sides[side] > 0 && lines.indices.contains { sides[$0] > 0 && abs(lines[$0] + lines[side] - 2 * x) < 2e-3 } }.reduce(0) { $0 + sides[$1] } / all
        }
        // The middle of the feet and the middle of the head are most often the middle of all.
        let places = [box.center.x, scene, center(0, 0.12), center(0, 0.3), center(0.8, 1)].compactMap(\.self).filter { $0 > box.min.x && $0 < box.max.x }
        var best = (x: box.center.x, symmetry: Float.zero), most: Float = 0
        for x in places {
            let value = symmetry(x), score = value + exactness(x) * 0.3 + Float(places.count { abs($0 - x) < box.size.max() * 0.004 }) * 0.03
            if score > most + 0.01 { (best, most) = ((x, value), score) }
        }
        return best
    }

    // MARK: Reading

    /// Where the plane between left and right is, the way a skeleton keeps it.
    var center: Float { dot(origin, facing.side) }

    /// Takes a place found here back to the model.
    func place(_ point: SIMD3<Float>) -> SIMD3<Float> { facing.turn.act(point) + origin }

    /// How much wider a model is than long, above zero when it is wider. Both what somebody sees and how far everything reaches count, but
    /// nothing that is only on one side.
    var breadth: Float {
        let count = grid.count
        var front = [Bool](repeating: false, count: count.x * count.y), side = [Bool](repeating: false, count: count.z * count.y)
        var seen = SIMD2<Float>.zero, reach = SIMD2<Float>.zero, sum = SIMD2<Float>.zero, volume: Float = 0
        let twins = grid.twins(across: 0), own = grid.cells.filter { cell in
            let place = Int(cell.place), x = place % count.x
            return twins[x].map { grid.isSolid(place + $0 - x) } ?? false
        }
        for cell in own {
            let place = Int(cell.place), x = place % count.x, y = place / count.x % count.y, z = place / (count.x * count.y), size = grid.size(of: cell)
            if !front[y * count.x + x] { (front[y * count.x + x], seen.x) = (true, seen.x + size.x * size.y) }
            if !side[y * count.z + z] { (side[y * count.z + z], seen.y) = (true, seen.y + size.z * size.y) }
            (sum, volume) = (sum + SIMD2(cell.center.x, cell.center.z) * cell.volume, volume + cell.volume)
        }
        guard volume > 0 else { return 0 }
        for cell in own { reach += simd_abs(SIMD2(cell.center.x, cell.center.z) - sum / volume) * cell.volume }
        return (log(seen.x / seen.y) + log(max(reach.x, 1e-9) / max(reach.y, 1e-9))) / 2
    }

    /// How much of the lower part holds together across the middle, from 0 to 1. Legs stand side by side.
    fileprivate var closeness: Float {
        let low = box.size.y * 0.3, count = grid.count, lines = grid.lines
        var isClosed = [Bool](repeating: false, count: count.y)
        for cell in grid.cells where cell.center.y < low {
            let place = Int(cell.place), x = place % count.x, y = place / count.x % count.y, end = lines[0][x + 1]
            if lines[0][x] < -1e-3, end > 1e-3 || abs(end) <= 1e-3 && cell.ties & 1 != 0 { isClosed[y] = true }
        }
        return isClosed.indices.reduce(0) { $0 + (isClosed[$1] ? lines[1][$1 + 1] - lines[1][$1] : 0) } / low
    }
}

nonisolated extension ModelShape {
    /// Looks at a model from the front or from the side, whichever fits a body better. That may still be its back.
    static func standing(_ meshes: [Mesh], as kind: SkeletonKind) -> ModelShape? {
        guard let front = ModelShape(meshes, facing: .along(meshes)) else { return nil }
        guard kind != .chain, kind != .object, let side = front.next else { return front }
        // Bodies look the same on their left and right, but not at their front and back. People are wide, and animals are long.
        let symmetry = front.symmetry - side.symmetry, breadth = front.breadth
        let score = switch kind {
        case .person: symmetry + breadth + (side.closeness - front.closeness) / 2
        case .animal: symmetry * 4 - breadth
        default: symmetry * 10 + breadth
        }
        return score < 0 ? side : front
    }
}

nonisolated extension Facing {
    /// The upright direction that the walls of a model look in, at most an eighth of a turn away from the front.
    /// Models are built from blocks, so this tells how far one was turned after it was built.
    static func along(_ meshes: [Mesh]) -> Facing {
        var sum = SIMD2<Float>.zero, total: Float = 0
        for mesh in meshes {
            for face in mesh.faces {
                let points = face.indices.map(mesh.position), across = cross(points[2] - points[0], points[points.count - 1] - points[1])
                let size = simd_length(SIMD2(across.x, across.z))
                guard size > 1e-9 else { continue }
                // Four times the angle is the same for all four walls of a block.
                let angle = atan2(across.x, across.z) * 4
                sum += SIMD2(cos(angle), sin(angle)) * size
                total += size
            }
        }
        // Something round looks everywhere.
        guard simd_length(sum) > total * 0.4 else { return .front }
        let yaw = atan2(sum.y, sum.x) / 4
        return abs(yaw) < 0.01 ? .front : Facing(forward: SIMD3(sin(yaw), 0, cos(yaw)))
    }
}
