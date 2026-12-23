import simd
@testable import Tile3D

extension Sculptor {
    /// A picture that is one pixel thick. Its clear pixels are cut out, and those along the cut also show on the edge.
    ///
    /// `origin` is the bottom left corner of the front. The back shows the same picture, or one of its own as seen from behind.
    /// It can be left out where it lies on something else.
    mutating func cutout(_ area: PixelRect, of sheet: Sheet = .tileSet, back: PixelRect? = nil, hasBack: Bool = true, origin: Point, right: Point, up: Point = .up) {
        let image = sheet.layers[0].image, out = cross(right, up), (width, height) = (area.width, area.height), art = Art(area.x, area.y)
        func isSolid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && image[area.x + x, area.y + y].a > 0 }
        /// Rows count from the top, like on the sheet. A depth of 1 is the back.
        func point(_ x: Int, _ y: Int, _ depth: Float) -> Point { origin + right * Float(x) + up * Float(height - y) - out * depth }

        picture(origin, right: right, up: up, width: width, height: height, art)
        if hasBack { picture(point(width, height, 1), right: -right, up: up, width: width, height: height, back.map { Art($0.x, $0.y) } ?? art.mirrored()) }

        /// Joins neighboring places that need an edge.
        func runs(_ length: Int, _ needsEdge: (Int) -> Bool) -> [Range<Int>] {
            var result: [Range<Int>] = [], start: Int?
            for index in 0...length {
                let isEdge = index < length && needsEdge(index)
                if isEdge, start == nil { start = index }
                if !isEdge, let first = start {
                    result.append(first..<index)
                    start = nil
                }
            }
            return result
        }
        for y in 0..<height {
            for run in runs(width, { isSolid($0, y) && !isSolid($0, y - 1) }) {
                picture(point(run.lowerBound, y, 0), right: right, up: -out, width: run.count, height: 1, art.moved(run.lowerBound, y))
            }
            for run in runs(width, { isSolid($0, y) && !isSolid($0, y + 1) }) {
                picture(point(run.lowerBound, y + 1, 1), right: right, up: out, width: run.count, height: 1, art.moved(run.lowerBound, y))
            }
        }
        for x in 0..<width {
            for run in runs(height, { isSolid(x, $0) && !isSolid(x - 1, $0) }) {
                picture(point(x, run.upperBound, 1), right: out, up: up, width: 1, height: run.count, art.moved(x, run.lowerBound))
            }
            for run in runs(height, { isSolid(x, $0) && !isSolid(x + 1, $0) }) {
                picture(point(x + 1, run.upperBound, 0), right: -out, up: up, width: 1, height: run.count, art.moved(x, run.lowerBound))
            }
        }
    }
}
