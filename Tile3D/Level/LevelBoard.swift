import Foundation
import simd

/// One of the boards that a standing picture is drawn on, in cells and steps.
nonisolated struct LevelBoard {
    /// From the left end of the picture to its right one.
    var start: SIMD2<Float>
    var end: SIMD2<Float>
    var low: Float
    var high: Float

    /// The boards of a picture that has its foot in a cell, which begins at a height.
    static func boards(of paint: LevelPaint, on cell: LevelCell, at place: SIMD2<Int>, base: LevelStack.Base, in map: LevelMap) -> [LevelBoard] {
        let width = Float(paint.columns), slope = cell.slope ?? (cell.height == 0 ? base.slope : nil), middle = SIMD2<Float>(repeating: 0.5)
        let lift = base.shift.at(middle) + LevelRelief(cell.corners).at(middle)
        let low = Float(base.height) + lift / Float(LevelCell.parts) + (slope?.height(at: middle) ?? 0), high = low + Float(paint.rows * map.cell) / Float(map.step)
        let back = Float(cell.foot) / 2, foot = SIMD2(Float(place.x), Float(place.y + 1) - back)
        func board(_ start: SIMD2<Float>, _ end: SIMD2<Float>) -> LevelBoard { LevelBoard(start: start, end: end, low: low, high: high) }
        switch cell.stand {
        case .front: return [board(foot, foot + SIMD2(width, 0))]
        case .side: return [board(SIMD2(foot.x + back, foot.y + back), SIMD2(foot.x + back, foot.y + back - width))]
        case .cross:
            let middle = foot + SIMD2(width / 2, 0), reach = width / 2 * Float(0.5).squareRoot()
            return [board(middle - reach, middle + reach), board(middle + SIMD2(-reach, reach), middle + SIMD2(reach, -reach))]
        }
    }

    /// Where a ray goes through it, from the upper left corner of the picture and as parts of its size.
    func hit(_ start: SIMD3<Float>, _ way: SIMD3<Float>) -> (place: SIMD2<Float>, distance: Float)? {
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }
        let along = end - self.start, gap = self.start - SIMD2(start.x, start.z), flat = SIMD2(way.x, way.z), size = cross(flat, along)
        guard abs(size) > 1e-7, case let distance = cross(gap, along) / size, distance > 0 else { return nil }
        let place = SIMD2(cross(gap, flat) / size, (high - start.y - way.y * distance) / (high - low))
        return place.x >= 0 && place.x < 1 && place.y >= 0 && place.y < 1 ? (place, distance) : nil
    }
}

nonisolated extension LevelStack {
    /// The picture that a ray meets first, by the cell that its foot is in. A map shows all of them lying on their back, see `LevelFlatPictures`.
    ///
    /// Whether there is something to see at a place on a paint is up to the sheet. That counts in cells from the upper left corner.
    func picture(_ ray: Ray, onMap isMap: Bool, only layer: Int? = nil, _ isSolid: (LevelPaint, SIMD2<Float>) -> Bool) -> LevelHit? {
        let layers = maps.indices.filter { !hidden.contains($0) && $0 == layer ?? $0 }
        var places: Set<SIMD2<Int>> = []
        for layer in layers { maps[layer].forEachCell { if $1.picture != 0 { places.insert($0) } } }
        guard !places.isEmpty else { return nil }
        let matrix = toGrid, start = matrix.transform(point: ray.origin), way = matrix.transform(direction: ray.direction)
        // The one that lies on top of the others there.
        var best: LevelHit?, order = (layer: -1, row: Int.min, column: Int.min)
        for place in places {
            var column = Column()
            for (layer, map) in maps.enumerated() {
                let cell = map[place], base = column.add(cell, elevation: map.elevation)
                guard layers.contains(layer), let paint = map.paint(cell.picture) else { continue }
                let size = SIMD2(Float(paint.columns), Float(paint.rows))
                if isMap {
                    guard way.y < -1e-6, (layer, place.y, place.x) > order else { continue }
                    let distance = (Float(Int(base.peak) + cell.peak + Int(cell.lift)) / Float(LevelCell.parts) - start.y) / way.y, point = start + way * distance
                    let spot = SIMD2(point.x - Float(place.x), point.z - Float(place.y + 1) + size.y)
                    guard all(spot .>= 0), all(spot .< size), isSolid(paint, spot) else { continue }
                    order = (layer, place.y, place.x)
                    best = LevelHit(cell: place, part: .picture, layer: layer, point: point, distance: distance)
                } else {
                    for board in LevelBoard.boards(of: paint, on: cell, at: place, base: base, in: map) {
                        guard let hit = board.hit(start, way), hit.distance < best?.distance ?? .infinity, isSolid(paint, hit.place * size) else { continue }
                        best = LevelHit(cell: place, part: .picture, layer: layer, point: start + way * hit.distance, distance: hit.distance)
                    }
                }
            }
        }
        return best
    }
}
