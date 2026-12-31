import Foundation
import simd

/// What the faces of a scene show of their sheets, looked up once for all of them.
nonisolated struct TextureSources {
    struct Source {
        var colors: PixelImage
        var glow: PixelImage?
        var moving: [MovingTile]
        var isUnwrapped: Bool
    }

    private(set) var sheets: [UUID: Source] = [:]
    private var known: [Key: Bool] = [:]

    private struct Key: Hashable {
        var sheet: UUID
        var uv: SIMD8<Float>
    }

    init(_ sheets: [Sheet]) {
        for sheet in sheets { self.sheets[sheet.id] = Source(colors: sheet.composite, glow: sheet.glow?.image, moving: sheet.moving, isUnwrapped: sheet.isUnwrapped) }
    }

    /// Whether everything on a face has the same color and light. A sheet that is gone shows nothing at all.
    mutating func isPlain(_ face: Face) -> Bool {
        guard let source = sheets[face.sheet] else { return true }
        let key = Key(sheet: face.sheet, uv: face.uv)
        if let known = known[key] { return known }
        let width = source.colors.width, height = source.colors.height
        var isPlain = true, first: Int?
        source.colors.pixels.withUnsafeBufferPointer { colors in
            face.outline.eachRow { y, columns in
                guard isPlain, y >= 0, y < height else { return }
                for x in max(columns.lowerBound, 0)..<max(min(columns.upperBound, width), max(columns.lowerBound, 0)) {
                    let index = y * width + x
                    guard let start = first else { first = index; continue }
                    if colors[index] != colors[start] { return isPlain = false }
                    if let glow = source.glow, glow.pixels[index] != glow.pixels[start] { return isPlain = false }
                }
            }
        }
        known[key] = isPlain
        return isPlain
    }

    /// Whether a face shows a tile with several pictures. Such a tile cannot be anywhere else, or it would stand still.
    func moves(_ face: Face) -> Bool {
        guard let source = sheets[face.sheet], !source.moving.isEmpty, case let area = face.pixelArea else { return false }
        return source.moving.contains { $0.area.intersection(area) == area }
    }
}

nonisolated extension Face {
    /// What it shows of its sheet, in pixels.
    var outline: [SIMD2<Double>] { (0..<count).map { SIMD2<Double>(uv(at: $0)) } }
}

/// Finds out for every pixel of a texture where its color comes from.
nonisolated struct TextureMoves {
    struct Move {
        var to: Int32
        var from: Int32
    }

    /// A face at its old place on some sheet, and at its new one.
    struct Item {
        var sheet: UUID
        var old: [SIMD2<Double>]
        var new: [SIMD2<Double>]
    }

    /// By the sheet that the colors come from.
    private(set) var moves: [UUID: [Move]] = [:]

    /// Every pixel belongs to the face that has its middle. Where there is none, such as along a slanted edge, any face that touches it will do.
    init(_ items: [Item], from sources: [UUID: PixelSize], onto size: PixelSize) {
        var isDrawn = [Bool](repeating: false, count: size.width * size.height)
        for isLast in [false, true] {
            for item in items {
                guard let source = sources[item.sheet], !isLast || !item.new.isUpright else { continue }
                var own: [Move] = []
                let low = SIMD2<Int>((item.old.reduce(item.old[0], simd_min) + 0.01).rounded(.down)), high = pointwiseMax(SIMD2<Int>((item.old.reduce(item.old[0], simd_max) - 0.01).rounded(.up)) &- 1, low)
                let first = pointwiseMin(pointwiseMax(low, SIMD2(0, 0)), SIMD2(source.width - 1, source.height - 1)), last = pointwiseMax(pointwiseMin(high, SIMD2(source.width - 1, source.height - 1)), first)
                let triangles = (item.new.count == 3 ? [[0, 1, 2]] : [[0, 1, 2], [0, 2, 3]]).compactMap { Triangle($0.map { item.old[$0] }, $0.map { item.new[$0] }) }
                guard !triangles.isEmpty else { continue }
                item.new.eachRow { y, columns in
                    guard y >= 0, y < size.height else { return }
                    for x in max(columns.lowerBound, 0)..<max(min(columns.upperBound, size.width), max(columns.lowerBound, 0)) where !isDrawn[y * size.width + x] {
                        let point = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
                        guard let place = isLast ? triangles.map({ $0.closest(to: point) }).min(by: { $0.distance < $1.distance })?.place : triangles.lazy.compactMap({ $0.place(of: point) }).first else { continue }
                        let from = SIMD2<Int>(place.rounded(.down)).clamped(lowerBound: first, upperBound: last)
                        isDrawn[y * size.width + x] = true
                        own.append(Move(to: Int32(y * size.width + x), from: Int32(from.y * source.width + from.x)))
                    }
                }
                moves[item.sheet, default: []] += own
            }
        }
    }

    /// Leads from a point of the new place to the old one.
    private struct Triangle {
        let start: SIMD2<Double>, across: SIMD2<Double>, along: SIMD2<Double>, size: Double
        let old: [SIMD2<Double>]

        init?(_ old: [SIMD2<Double>], _ new: [SIMD2<Double>]) {
            (start, across, along, self.old) = (new[0], new[1] - new[0], new[2] - new[0], old)
            size = across.x * along.y - across.y * along.x
            if abs(size) < 1e-9 { return nil }
        }

        private func shares(_ point: SIMD2<Double>) -> SIMD3<Double> {
            let way = point - start, b = (way.x * along.y - way.y * along.x) / size, c = (across.x * way.y - across.y * way.x) / size
            return SIMD3(1 - b - c, b, c)
        }

        func place(of point: SIMD2<Double>) -> SIMD2<Double>? {
            let share = shares(point)
            guard share.min() >= -1e-6 else { return nil }
            return old[0] * share.x + old[1] * share.y + old[2] * share.z
        }

        /// The same for a point beside it, which gets what is at the edge.
        func closest(to point: SIMD2<Double>) -> (place: SIMD2<Double>, distance: Double) {
            var share = simd_max(shares(point), .zero)
            share /= share.sum()
            let there = start + across * share.y + along * share.z
            return (old[0] * share.x + old[1] * share.y + old[2] * share.z, simd_distance(there, point))
        }
    }
}

nonisolated extension [SIMD2<Double>] {
    /// Whether it is a rectangle of whole pixels, which has no edge that runs through one.
    var isUpright: Bool {
        guard count == 4, allSatisfy({ simd_distance($0, $0.rounded(.toNearestOrAwayFromZero)) < 1e-6 }) else { return false }
        let low = reduce(self[0], simd_min), high = reduce(self[0], simd_max)
        return allSatisfy { ($0.x == low.x || $0.x == high.x) && ($0.y == low.y || $0.y == high.y) }
    }
}

nonisolated extension PixelImage {
    /// Takes over pixels from another picture.
    mutating func take(_ moves: [TextureMoves.Move], from other: PixelImage) {
        guard let area = area(of: moves) else { return }
        edit(in: area) { out in other.pixels.withUnsafeBufferPointer { source in for move in moves { out[Int(move.to)] = source[Int(move.from)] } } }
    }

    /// Leaves nothing at these places.
    mutating func clear(_ moves: [TextureMoves.Move]) {
        guard let area = area(of: moves) else { return }
        edit(in: area) { out in for move in moves { out[Int(move.to)] = .clear } }
    }

    private func area(of moves: [TextureMoves.Move]) -> PixelRect? {
        guard let first = moves.first else { return nil }
        let start = PixelPoint(x: Int(first.to) % width, y: Int(first.to) / width)
        var low = start, high = start
        for move in moves {
            let x = Int(move.to) % width, y = Int(move.to) / width
            (low.x, low.y, high.x, high.y) = (min(low.x, x), min(low.y, y), max(high.x, x), max(high.y, y))
        }
        return PixelRect(from: low, to: high)
    }
}
