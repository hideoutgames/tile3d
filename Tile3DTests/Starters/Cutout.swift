import simd
@testable import Tile3D

extension Sculptor {
    /// A picture that is one pixel thick. Its clear pixels are cut out, and those along the cut also show on the edge.
    ///
    /// `origin` is the bottom left corner of the front. The back shows the same picture, or one of its own as seen from behind.
    /// It can be left out where it lies on something else.
    mutating func cutout(_ area: PixelRect, of picture: Sheet, back: PixelRect? = nil, hasBack: Bool = true, origin: Point, right: Point, up: Point) {
        let image = picture.layers[0].image, out = cross(right, up)
        func isSolid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < area.width && y < area.height && image[area.x + x, area.y + y].a > 0 }
        /// Rows count from the top, like on the sheet. A depth of 1 is the back.
        func point(_ x: Int, _ y: Int, _ depth: Float) -> Point { origin + right * Float(x) + up * Float(area.height - y) - out * depth }

        let (width, height) = (area.width, area.height)
        quad([point(0, height, 0), point(width, height, 0), point(width, 0, 0), point(0, 0, 0)], x: area.x, y: area.y, width: width, height: height)
        if hasBack {
            let other = back ?? area
            quad([point(width, height, 1), point(0, height, 1), point(0, 0, 1), point(width, 0, 1)], x: other.x, y: other.y, width: width, height: height, isMirrored: back == nil)
        }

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
                quad([point(run.lowerBound, y, 0), point(run.upperBound, y, 0), point(run.upperBound, y, 1), point(run.lowerBound, y, 1)],
                     x: area.x + run.lowerBound, y: area.y + y, width: run.count, height: 1)
            }
            for run in runs(width, { isSolid($0, y) && !isSolid($0, y + 1) }) {
                quad([point(run.lowerBound, y + 1, 1), point(run.upperBound, y + 1, 1), point(run.upperBound, y + 1, 0), point(run.lowerBound, y + 1, 0)],
                     x: area.x + run.lowerBound, y: area.y + y, width: run.count, height: 1)
            }
        }
        for x in 0..<width {
            for run in runs(height, { isSolid(x, $0) && !isSolid(x - 1, $0) }) {
                quad([point(x, run.upperBound, 1), point(x, run.upperBound, 0), point(x, run.lowerBound, 0), point(x, run.lowerBound, 1)],
                     x: area.x + x, y: area.y + run.lowerBound, width: 1, height: run.count)
            }
            for run in runs(height, { isSolid(x, $0) && !isSolid(x + 1, $0) }) {
                quad([point(x + 1, run.upperBound, 0), point(x + 1, run.upperBound, 1), point(x + 1, run.lowerBound, 1), point(x + 1, run.lowerBound, 0)],
                     x: area.x + x, y: area.y + run.lowerBound, width: 1, height: run.count)
            }
        }
    }
}
