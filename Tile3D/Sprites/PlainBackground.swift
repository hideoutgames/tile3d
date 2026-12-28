import Foundation
import simd

/// The plain color around a thing, in a picture without any clear pixels.
///
/// It goes from the edge inward and never through an outline, so eyes that are as white as the paper stay.
nonisolated struct PlainBackground: Sendable {
    /// For every pixel of the picture whether it belongs to the background.
    let pixels: [Bool]
    /// Whether that is what it looks like. Ground, walls and frames are plain at their edge as well, so without this, somebody has to say so.
    let isLikely: Bool
    /// Its color, when the thing is mixed with it at its edge. Nil for pixel art.
    private let mixed: RGBA?

    /// With more colors than this it is no pixel art. In a photo, or in anything that was made larger or smaller, white has many shades.
    private static let fewColors = 64
    /// How far apart two of these shades may be.
    private static let tolerance: Float = 0.1
    /// How many pixels of a soft edge are looked at one by one, once most of it is gone.
    private static let softest = 3

    /// Nil when nothing could go away. A tile comes along with the whole sheet that it is on.
    init?(of picture: PixelImage, on sheet: PixelImage? = nil) {
        guard picture.pixels.allSatisfy({ $0.a >= 128 }) else { return nil }
        var isPixelArt = Set(picture.pixels).count <= Self.fewColors
        func isPlain(_ color: RGBA, _ other: RGBA) -> Bool { isPixelArt ? color == other : color.a >= 128 && color.gap(to: other) < Self.tolerance }
        /// The color that most of an edge has, and which share of the edge that is.
        func plainColor(of edge: [RGBA]) -> (color: RGBA, share: Float)? {
            let image = PixelImage(width: edge.count, height: 1, pixels: edge)
            guard let color = (isPixelArt ? image.dominantColors(limit: 1) : image.typicalColors(limit: 1)).first else { return nil }
            return (color, Float(edge.count { isPlain($0, color) }) / Float(edge.count))
        }
        let rim = picture.rim, edge = rim.map { picture.pixels[$0] }, around = sheet.map { sheet in sheet.rim.map { sheet.pixels[$0] } }
        // Tiles for the ground are plain all around as well. On a sheet with things, the same color goes around all of them.
        let known = around.flatMap(plainColor).flatMap { found in found.share >= 0.5 && edge.contains { isPlain($0, found.color) } ? found.color : nil }
        // Where some tiles have clear pixels, no other one needs a color around its thing.
        let isClear = around?.contains { $0.a < 128 } == true
        guard let own = plainColor(of: edge), known != nil || own.share >= 0.5 && !isClear else { return nil }
        let color = known ?? own.color

        func spread() -> [Bool] {
            var pixels = [Bool](repeating: false, count: picture.pixels.count), open = rim.filter { isPlain(picture.pixels[$0], color) }
            for index in open { pixels[index] = true }
            while let next = open.popLast() {
                picture.forEachNeighbor(of: next) { index in
                    guard !pixels[index], isPlain(picture.pixels[index], color) else { return }
                    pixels[index] = true
                    open.append(index)
                }
            }
            return pixels
        }
        var pixels = spread()
        if isPixelArt, Self.hasSoftEdge(picture, around: pixels, color) {
            isPixelArt = false
            pixels = spread()
        }
        if !isPixelArt { Self.peel(&pixels, from: picture, color) }

        let rest = pixels.indices.filter { !pixels[$0] }, side = min(picture.width, picture.height)
        guard !rest.isEmpty, rest.count < pixels.count else { return nil }
        // An outline is thin, and darker than what it goes around.
        let isThin = Self.largestSquare(in: pixels, width: picture.width) < max(3, (side + 9) / 10)
        let isOutline = isThin && color.vector.xyz.sum() < rest.reduce(0) { $0 + picture.pixels[$1].vector.xyz.sum() } / Float(rest.count)
        guard !isOutline || known != nil && !isClear else { return nil }
        // Blades of grass and cracks in a wall are left over as well, but none of them is a thing.
        isLikely = !isOutline && (known != nil || sheet == nil && own.share >= 2 / 3 && picture.hangsTogether(pixels.map { !$0 }))
        (self.pixels, mixed) = (pixels, isPixelArt ? nil : color)
    }

    // MARK: Cutting out

    /// What is left of some tiles without it.
    func thing(in area: PixelRect) -> PixelMask? { PixelMask(area, bits: pixels.map { !$0 }) }

    /// A picture that is clear where it was. What is still mixed with it at the edge gets the color back that it has a little further inside.
    func cut(from picture: PixelImage) -> PixelImage {
        var result = picture
        if let mask = PixelMask(picture.bounds, bits: pixels) { result.clear(mask) }
        guard let mixed else { return result }
        var passed = pixels
        result.edit { colors in
            for _ in 0..<Self.softest {
                for index in Self.ring(around: passed, in: picture) {
                    passed[index] = true
                    if let (color, share) = Self.pure(index, of: picture, around: pixels, mixed), share >= 0.5 { colors[index] = color }
                }
            }
        }
        return result
    }

    // MARK: Soft edges

    /// Whether something with few colors has soft edges all the same, such as an icon. Beside the background, there are many colors then that it has
    /// nowhere else, all of them mixed with the background. An outline in pixel art can look like that, but it only has a few.
    private static func hasSoftEdge(_ picture: PixelImage, around pixels: [Bool], _ color: RGBA) -> Bool {
        let ring = ring(around: pixels, in: picture)
        var isCovered = pixels
        for index in ring { isCovered[index] = true }
        let inside = Set(isCovered.indices.filter { !isCovered[$0] }.map { picture.pixels[$0] }), outside = Set(ring.map { picture.pixels[$0] }).subtracting(inside)
        return outside.count { edge in inside.contains { edge.isMix(of: $0, with: color, tolerance: 0.02) } } > 8
    }

    /// Where a thing was mixed with its background, a pale line would be left around it. This takes one ring after the other away, for as long as the
    /// edge is by and large hardly more than half as far from the background as what comes below.
    private static func peel(_ pixels: inout [Bool], from picture: PixelImage, _ color: RGBA) {
        func gap(_ places: [Int]) -> Float { places.reduce(0) { $0 + picture.pixels[$1].gap(to: color) } / Float(places.count) }
        while true {
            let ring = ring(around: pixels, in: picture)
            var next = pixels
            for index in ring { next[index] = true }
            let below = Self.ring(around: next, in: picture)
            guard !below.isEmpty, gap(ring) < gap(below) * 0.6 else { break }
            pixels = next
        }
        // What is left of the edge goes to whatever it has more of.
        for _ in 0..<softest {
            let pale = ring(around: pixels, in: picture).filter { pure($0, of: picture, around: pixels, color).map { $0.share < 0.5 } ?? false }
            for index in pale { pixels[index] = true }
        }
    }

    /// The color that a pixel has without the background, and how much there is of it. That is the strongest one nearby that it can be mixed from, or nil when
    /// it is not mixed at all.
    private static func pure(_ index: Int, of picture: PixelImage, around pixels: [Bool], _ background: RGBA) -> (color: RGBA, share: Float)? {
        let (x, y) = (index % picture.width, index / picture.width), color = picture.pixels[index]
        var best: RGBA?
        for row in max(y - softest, 0)...min(y + softest, picture.height - 1) {
            for column in max(x - softest, 0)...min(x + softest, picture.width - 1) where !pixels[row * picture.width + column] {
                let other = picture[column, row]
                if other.gap(to: background) > (best ?? color).gap(to: background), color.isMix(of: other, with: background, tolerance: 0.06) { best = other }
            }
        }
        return best.map { ($0, color.gap(to: background) / $0.gap(to: background)) }
    }

    /// All other pixels that touch these, also at their corners.
    private static func ring(around pixels: [Bool], in picture: PixelImage) -> [Int] {
        pixels.indices.filter { index in
            var touches = false
            if !pixels[index] { picture.forEachNeighbor(of: index, withCorners: true) { if pixels[$0] { touches = true } } }
            return touches
        }
    }

    /// How long the sides of the largest square are that fits into some pixels.
    private static func largestSquare(in pixels: [Bool], width: Int) -> Int {
        // For every pixel, the largest one that has it as its last corner.
        var sides = [Int](repeating: 0, count: pixels.count)
        for index in pixels.indices where pixels[index] { sides[index] = index < width || index % width == 0 ? 1 : min(sides[index - 1], sides[index - width], sides[index - width - 1]) + 1 }
        return sides.max() ?? 0
    }
}

nonisolated extension ViewSource {
    /// What is plain around the thing that it shows. A tile that moves has none, because its other pictures may need the same pixels.
    var background: PlainBackground? {
        switch self {
        case .picture(let image): PlainBackground(of: image)
        case .tiles(let sheet, let area):
            sheet.moving.contains { !$0.area.intersection(area).isEmpty } ? nil : PlainBackground(of: sheet.composite.cropped(to: area), on: area == sheet.bounds ? nil : sheet.composite)
        }
    }
}

private nonisolated extension RGBA {
    /// How different two colors are. A mix of both is as far from one of them as there is of the other in it. That is not so in `lab`, which also finds many
    /// differences in what everybody calls black.
    func gap(to other: RGBA) -> Float { simd_distance(vector.xyz, other.vector.xyz) }

    /// Whether another color becomes this one when some of the background is added to it.
    func isMix(of other: RGBA, with background: RGBA, tolerance: Float) -> Bool {
        let start = background.vector.xyz, own = vector.xyz - start, way = other.vector.xyz - start, length = simd_length_squared(way)
        return length > simd_length_squared(own) && simd_distance(own, way * dot(own, way) / length) < tolerance
    }
}

private nonisolated extension PixelImage {
    /// Where the pixels at its edge are.
    var rim: [Int] {
        let last = (height - 1) * width
        return (0..<width).flatMap { height > 1 ? [$0, last + $0] : [$0] } + (1..<max(height - 1, 1)).flatMap { width > 1 ? [$0 * width, ($0 + 1) * width - 1] : [$0] }
    }

    /// Visits the pixels to the left and right, above and below, and the four at the corners when somebody asks for them.
    func forEachNeighbor(of index: Int, withCorners: Bool = false, _ body: (Int) -> Void) {
        let isFirst = index % width == 0, isLast = (index + 1) % width == 0
        if !isFirst { body(index - 1) }
        if !isLast { body(index + 1) }
        for middle in [index - width, index + width] where middle >= 0 && middle < pixels.count {
            body(middle)
            if withCorners, !isFirst { body(middle - 1) }
            if withCorners, !isLast { body(middle + 1) }
        }
    }
}
