@testable import Tile3D

/// Boxes the way somebody draws them for an isometric game: two pixels to the side for every one up or down.
struct IsometricSample {
    /// How many pixels the lower left side is wide, and the lower right one.
    var left = 6
    var right = 6
    var height = 6
    var top: (_ x: Int, _ y: Int) -> RGBA = { _, _ in .white }
    var front: (_ x: Int, _ y: Int) -> RGBA = { _, _ in RGBA(r: 190, g: 194, b: 200, a: 255) }
    var side: (_ x: Int, _ y: Int) -> RGBA = { _, _ in RGBA(r: 112, g: 100, b: 110, a: 255) }

    /// The first row of both sides in a column, from the one in the first column on.
    private func start(_ x: Int) -> Int { x < left ? x / 2 : (left - 1) / 2 - (right - 1) / 2 + (left + right - 1 - x) / 2 }

    /// Without anything around it.
    var image: PixelImage {
        let width = left + right, starts = (0..<width).map(start), ends = starts[0] - 1, others = starts[width - 1] - 1
        /// Where the upper side begins.
        let tops = (0..<width).map { x in x < right ? ends - x / 2 : others - (width - 1 - x) / 2 }, first = tops.min()!
        var image = PixelImage(width: width, height: (starts.max()! + height) - first)
        for x in 0..<width {
            for y in tops[x]..<starts[x] { image[x, y - first] = top(x, y - first) }
            for y in 0..<height { image[x, starts[x] + y - first] = x < left ? front(x, y) : side(x - left, y) }
        }
        return image
    }

    /// Three dots on the upper side and one on the left, in the colors of stone. The edges of the upper side are drawn on both others.
    static var dice: IsometricSample {
        let dark = RGBA(r: 112, g: 100, b: 110, a: 255), gray = RGBA(r: 190, g: 194, b: 200, a: 255)
        return IsometricSample(top: { x, y in y == 2 && x % 3 == 2 && x < 9 ? gray : .white }, front: { x, y in y == 0 ? .white : x == 2 && y == 3 ? dark : gray }, side: { _, y in y == 0 ? gray : dark })
    }
}

extension PixelImage {
    /// With a line around everything solid, as many pixels wide as somebody wants.
    func lined(_ color: RGBA, width line: Int = 1) -> PixelImage {
        var result = PixelImage(width: width + 2 * line, height: height + 2 * line)
        result.stamp(self, x: line, y: line)
        for step in 0..<line {
            let before = result
            for y in 0..<result.height {
                for x in 0..<result.width where before[x, y].a == 0 {
                    // Corners only count from the second round on, or the line would be too thick there.
                    let ways = [(-1, 0), (1, 0), (0, -1), (0, 1)] + (step > 0 ? [(-1, -1), (1, -1), (-1, 1), (1, 1)] : [])
                    if ways.contains(where: { before.contains(x + $0.0, y + $0.1) && before[x + $0.0, y + $0.1].a > 0 }) { result[x, y] = color }
                }
            }
        }
        return result
    }
}
