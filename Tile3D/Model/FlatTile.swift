import simd

/// A flat piece of a mesh with up to four corners: a whole tile, or one half of a bent one. Triangles have their last corner twice.
nonisolated struct FlatTile {
    /// The space that something takes up.
    struct Box {
        var low: SIMD3<Float>
        var high: SIMD3<Float>

        /// Whether two flat things can have an area in common. They do so along two axes at least.
        func reaches(_ other: Box, by margin: Float) -> Bool {
            let common = simd_min(high, other.high) - simd_max(low, other.low)
            return SIMD3<Int32>.zero.replacing(with: 1, where: common .> margin).wrappedSum() > 1
        }
    }

    var a, b, c, d: SIMD3<Float>
    var normal: SIMD3<Float>

    var box: Box { Box(low: simd_min(simd_min(a, b), simd_min(c, d)), high: simd_max(simd_max(a, b), simd_max(c, d))) }

    /// Whether another one is in the same plane.
    func isLevel(with other: FlatTile, _ slack: Float) -> Bool {
        func isLevel(_ corner: SIMD3<Float>) -> Bool { abs(dot(corner - a, normal)) < slack }
        return isLevel(other.a) && isLevel(other.b) && isLevel(other.c) && isLevel(other.d)
    }

    /// Whether a straight line along one side keeps another one apart. Having less than `margin` in common does not count.
    func isApart(from other: FlatTile, _ margin: Float) -> Bool {
        func separates(_ start: SIMD3<Float>, _ end: SIMD3<Float>) -> Bool {
            let out = cross(end - start, normal), border = dot(start, out) - margin * simd_length(out)
            return start != end && dot(other.a, out) >= border && dot(other.b, out) >= border && dot(other.c, out) >= border && dot(other.d, out) >= border
        }
        return separates(a, b) || separates(b, c) || separates(c, d) || separates(d, a)
    }

    /// Hands out the flat pieces of a tile: itself, or both halves of a bent one.
    static func pieces(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>?, normal: SIMD3<Float>, slack: Float, _ body: (FlatTile) -> Void) {
        guard let d else { return body(FlatTile(a: a, b: b, c: c, d: c, normal: normal)) }
        let isFlat = abs(dot(b - a, normal)) < slack && abs(dot(c - a, normal)) < slack && abs(dot(d - a, normal)) < slack
        if isFlat, dot(cross(b - a, d - a), normal) > 0, dot(cross(d - c, b - c), normal) > 0 { return body(FlatTile(a: a, b: b, c: c, d: d, normal: normal)) }
        body(FlatTile(a: a, b: b, c: c, d: c, normal: cross(b - a, c - a).normalizedOrZero))
        body(FlatTile(a: a, b: c, c: d, d: d, normal: cross(c - a, d - a).normalizedOrZero))
    }
}

/// Finds things that are close to each other in space. It is made of cells, and each one knows what reaches into it.
nonisolated struct TileCells {
    /// How long the sides of a cell are.
    let size: Float
    /// Tiles that are closer than this count as touching.
    private let slack: Float
    /// The latest thing in every cell, and the one before each of them.
    private var latest: [Int32]
    private var entries: [(item: Int32, before: Int32)] = []
    /// Those that take up so many cells that it is faster to look at them every time.
    private(set) var large: [Int32] = []

    /// How many places are taken, whether anybody still needs them or not.
    var count: Int { entries.count }
    var room: Int { latest.count }

    init(size: Float, slack: Float, count: Int) {
        (self.size, self.slack) = (size, slack)
        latest = Array(repeating: -1, count: 1 << (Int.bitWidth - max(count, 8).leadingZeroBitCount + 1))
        entries.reserveCapacity(count * 3)
    }

    /// A little more than most tiles measure from corner to corner.
    static func size(for meshes: [Mesh], pixel: Float) -> Float {
        var count = 0, length: Float = 0
        for mesh in meshes {
            count += mesh.faces.count
            // A few of them tell how large most tiles are.
            let share = max(mesh.faces.count / 64, 1)
            for index in stride(from: 0, to: mesh.faces.count, by: share) {
                let corners = mesh.faces[index].corners
                length += simd_distance(mesh.position(Int(corners.x)), mesh.position(Int(corners.z))) * Float(share)
            }
        }
        return max(length / Float(max(count, 1)) * 1.4, pixel)
    }

    struct Area {
        var low: SIMD3<Int32>
        var high: SIMD3<Int32>
        var isLarge: Bool
    }

    /// The cells that something reaches into. Nil for places that make no sense.
    func area(of box: FlatTile.Box) -> Area? {
        // Many planes are at whole numbers, where a cell should not begin.
        let low = ((box.low - slack) / size + 0.37).rounded(.down), high = ((box.high + slack) / size + 0.37).rounded(.down), count = high - low + 1
        guard simd_reduce_max(simd_max(simd_abs(low), simd_abs(high))) < 1e9 else { return nil }
        return Area(low: SIMD3<Int32>(low), high: SIMD3<Int32>(high), isLarge: count.x * count.y * count.z > 128)
    }

    private func place(_ x: Int32, _ y: Int32, _ z: Int32) -> Int {
        Int(truncatingIfNeeded: UInt32(bitPattern: x &* 73_856_093 ^ y &* 19_349_663 ^ z &* 83_492_791)) & (latest.count - 1)
    }

    /// Goes through everything that may be close, which is not large. The same thing can come up more than once.
    func visit(_ area: Area, _ body: (Int) -> Void) {
        for z in area.low.z...area.high.z {
            for y in area.low.y...area.high.y {
                for x in area.low.x...area.high.x {
                    var entry = latest[place(x, y, z)]
                    while entry >= 0 {
                        let (item, before) = entries[Int(entry)]
                        body(Int(item))
                        entry = before
                    }
                }
            }
        }
    }

    mutating func add(_ item: Int, _ area: Area) {
        if area.isLarge { return large.append(Int32(item)) }
        for z in area.low.z...area.high.z {
            for y in area.low.y...area.high.y {
                for x in area.low.x...area.high.x {
                    let place = place(x, y, z)
                    entries.append((Int32(item), latest[place]))
                    latest[place] = Int32(entries.count - 1)
                }
            }
        }
    }
}
