import Foundation
import simd

/// The shape of some pixels: the points where its outline turns, and few large pieces that fill it.
nonisolated struct Silhouette: Sendable {
    /// Where every point is, in pixels of the picture.
    private(set) var points: [SIMD2<Float>] = []
    /// The numbers of the corners of every piece, counterclockwise on a picture whose rows count down.
    private(set) var pieces: [[Int]] = []

    /// `parts` tells for every cell of a grid, row by row, which part of the shape it belongs to, or 0 when it is clear. No piece goes from one
    /// part to another. `x` and `y` are the places of the lines of the grid. `stops` are crossings of these lines that need a point when they
    /// lie on an outline, because something beside it has one there.
    init(parts: [UInt8], x: [Float], y: [Float], stops: Set<Int> = []) {
        var numbers = [Int32](repeating: -1, count: x.count * y.count)
        for crossing in Self.turns(of: parts, columns: x.count - 1, stops: stops) {
            numbers[crossing] = Int32(points.count)
            points.append(SIMD2(x[crossing % x.count], y[crossing / x.count]))
        }
        for number in Set(parts).subtracting([0]).sorted() {
            pieces += PieceMaker.pieces(of: parts.map { $0 == number }, points: numbers, x: x, y: y).map { $0.map(Int.init) }
        }
    }

    /// The crossings of the grid at which an outline turns, or stops.
    static func turns(of parts: [UInt8], columns: Int, stops: Set<Int> = []) -> [Int] {
        let rows = parts.count / columns, wide = columns + 1
        func part(_ column: Int, _ row: Int) -> UInt8 { column >= 0 && row >= 0 && column < columns && row < rows ? parts[row * columns + column] : 0 }
        return (0..<wide * (rows + 1)).filter { crossing in
            let column = crossing % wide, row = crossing / wide
            let a = part(column - 1, row - 1), b = part(column, row - 1), c = part(column - 1, row), d = part(column, row), isStraight = a == b && c == d || a == c && b == d
            return !isStraight || a != d && stops.contains(crossing)
        }
    }

    /// The pieces as tiles that lie flat in space.
    func flat(of sheet: UUID, on plane: PicturePlane) -> Mesh {
        Mesh(vertices: points.map { Vertex(position: plane($0)) }, faces: pieces.map { piece in
            Face(piece.map { FaceCorner(vertex: $0, uv: points[$0], tint: .white) }, sheet: sheet)
        })
    }
}

/// Where a picture lies in space.
nonisolated struct PicturePlane: Sendable {
    /// The top left corner of the picture.
    var origin: SIMD3<Float>
    /// The way from one pixel to the next one on its right, and to the one below it.
    var right: SIMD3<Float>
    var down: SIMD3<Float>

    func callAsFunction(_ pixel: SIMD2<Float>) -> SIMD3<Float> { origin + right * pixel.x + down * pixel.y }

    /// Points to where the picture can be read. From the other side it looks mirrored.
    var normal: SIMD3<Float> { cross(down, right).normalizedOrZero }
}
