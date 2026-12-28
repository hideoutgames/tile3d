import Foundation
import simd

/// The shape of some pixels: the points where its outline turns, and few large pieces that fill it.
nonisolated struct Silhouette: Sendable {
    /// Where every point is, in pixels of the picture.
    private(set) var points: [SIMD2<Float>] = []
    /// The numbers of the corners of every piece, counterclockwise on a picture whose rows count down.
    private(set) var pieces: [[Int]] = []

    /// `parts` tells for every cell of a grid, row by row, which part of the shape it belongs to, or 0 when it is clear. No piece goes from one
    /// part to another. `x` and `y` are the places of the lines of the grid. `isStop` tells which crossings of these lines need a point when they
    /// lie on an outline, because something beside it has one there.
    init(parts: [UInt8], x: [Float], y: [Float], isStop: (Int) -> Bool = { _ in false }) {
        var numbers = [Int32](repeating: -1, count: x.count * y.count)
        for crossing in Self.turns(of: parts, columns: x.count - 1, isStop: isStop) {
            numbers[crossing] = Int32(points.count)
            points.append(SIMD2(x[crossing % x.count], y[crossing / x.count]))
        }
        for number in Set(parts).subtracting([0]).sorted() {
            pieces += PieceMaker.pieces(of: parts.map { $0 == number }, points: numbers, x: x, y: y).map { $0.map(Int.init) }
        }
    }

    /// The crossings of the grid at which an outline turns, or stops.
    static func turns(of parts: [UInt8], columns: Int, isStop: (Int) -> Bool = { _ in false }) -> [Int] {
        let rows = parts.count / columns
        var result: [Int] = []
        parts.withUnsafeBufferPointer { parts in
            for row in 0...rows {
                // The cells around a crossing: two above it, and two below.
                var a: UInt8 = 0, c: UInt8 = 0
                for column in 0...columns {
                    let b = row > 0 && column < columns ? parts[(row - 1) * columns + column] : 0, d = row < rows && column < columns ? parts[row * columns + column] : 0
                    let isStraight = a == b && c == d || a == c && b == d, crossing = row * (columns + 1) + column
                    if !isStraight || a != d && isStop(crossing) { result.append(crossing) }
                    (a, c) = (b, d)
                }
            }
        }
        return result
    }

    /// New numbers for the cells of a grid whose corners are somewhere in space. Cells get the same one when a picture can lie on all of them together
    /// without being bent, or when they are in the same block and nothing goes on beyond it. All others beside each other have different ones. Only cells of
    /// the same kind belong together, and 0 is clear.
    static func joining(_ kinds: [Int], columns: Int, blocks: [[Int]] = [], corner: (Int) -> SIMD3<Float>) -> [UInt8] {
        let ways = kinds.indices.map { cell -> (across: SIMD3<Float>, down: SIMD3<Float>)? in
            guard kinds[cell] > 0 else { return nil }
            let first = cell / columns * (columns + 1) + cell % columns, start = corner(first), across = corner(first + 1) - start, down = corner(first + columns + 1) - start
            return simd_distance(start + across + down, corner(first + columns + 2)) < 1e-3 ? (across, down) : nil
        }
        var groups = Array(kinds.indices)
        func root(_ cell: Int) -> Int {
            var cell = cell
            while groups[cell] != cell {
                groups[cell] = groups[groups[cell]]
                cell = groups[cell]
            }
            return cell
        }
        for cell in kinds.indices {
            for other in [cell % columns + 1 < columns ? cell + 1 : nil, cell + columns < kinds.count ? cell + columns : nil] {
                guard let other, kinds[cell] == kinds[other], let one = ways[cell], let next = ways[other], simd_distance(one.across, next.across) < 1e-3, simd_distance(one.down, next.down) < 1e-3 else { continue }
                groups[root(cell)] = root(other)
            }
        }
        if !blocks.isEmpty {
            let sizes = kinds.indices.reduce(into: [Int: Int]()) { $0[root($1), default: 0] += 1 }
            for block in blocks where Set(block.map(root)).reduce(0, { $0 + sizes[$1]! }) == block.count {
                for cell in block { groups[root(cell)] = root(block[0]) }
            }
        }
        // Each group takes the first number that none of its neighbors has.
        var neighbors: [Int: Set<Int>] = [:], numbers: [Int: UInt8] = [:]
        for cell in kinds.indices where kinds[cell] > 0 {
            for other in [cell % columns + 1 < columns ? cell + 1 : nil, cell + columns < kinds.count ? cell + columns : nil] {
                guard let other, kinds[other] > 0, case let (one, next) = (root(cell), root(other)), one != next else { continue }
                neighbors[one, default: []].insert(next)
                neighbors[next, default: []].insert(one)
            }
        }
        return kinds.indices.map { cell in
            guard kinds[cell] > 0 else { return 0 }
            let group = root(cell)
            if let known = numbers[group] { return known }
            let taken = Set((neighbors[group] ?? []).compactMap { numbers[$0] }), number = (1...UInt8.max).first { !taken.contains($0) } ?? .max
            numbers[group] = number
            return number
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
