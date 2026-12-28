import Foundation
import simd

/// A picture of one thing, with what can be told about its pixels before anybody has divided it.
nonisolated struct StudioSprite: Sendable, Equatable {
    /// Without anything clear around it.
    let image: PixelImage
    var width: Int { image.width }
    var height: Int { image.height }
    let isSolid: [Bool]
    /// The line that many sprites have around them and between their parts, whatever color it has. All false for those without one.
    private(set) var isLine: [Bool]
    /// The part of the line that has nothing behind it: all around the thing, and where two lines run side by side, such as between two legs.
    private(set) var isRim: [Bool]
    /// How many pixels wide the line is at most places.
    let lineWidth: Int
    /// Whether the line surely is an outline. A crate can have a frame, and something round gets darker toward its edge.
    let isOutlineLikely: Bool
    /// What the colors look like, see `RGBA.lab`.
    let tones: [SIMD3<Float>]
    var hasOutline: Bool { isLine.contains(true) }
    /// The same picture for somebody who does not know of any line.
    var withoutLine: StudioSprite {
        var result = self
        (result.isLine, result.isRim) = (isLine.map { _ in false }, isRim.map { _ in false })
        return result
    }

    static func == (a: StudioSprite, b: StudioSprite) -> Bool { a.image.revision == b.image.revision }

    /// Nil for a picture that shows nothing.
    init?(_ picture: PixelImage) {
        let filled = picture.pixels.indices.filter { picture.pixels[$0].a >= 128 }.map { PixelPoint(x: $0 % picture.width, y: $0 / picture.width) }
        guard let area = PixelRect(around: filled) else { return nil }
        let image = picture.cropped(to: area), solid = image.pixels.map { $0.a >= 128 }
        (self.image, isSolid, tones) = (image, solid, Self.tones(of: image))
        let outline = SpriteOutline(solid, width: image.width, colors: image.pixels, tones: tones)
        (isLine, isRim, lineWidth, isOutlineLikely) = (outline.isLine, outline.isRim, outline.width, outline.isLikely)
    }

    private static func tones(of image: PixelImage) -> [SIMD3<Float>] {
        var known: [RGBA: SIMD3<Float>] = [:]
        return image.pixels.map { color in
            if let tone = known[color] { return tone }
            known[color] = color.lab
            return known[color]!
        }
    }

    /// Whether two pixels look like the same material, one of them maybe in the shade.
    func isAlike(_ a: Int, _ b: Int) -> Bool { Self.gap(tones[a], tones[b]) < 0.075 }

    /// Shade changes how light something is much more than which color it has.
    static func gap(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length((a - b) * SIMD3(0.35, 1, 1)) }

    /// The box that it shows from above at an angle. Nil when it shows something else. A line around the picture belongs to none of its sides, so only one
    /// that may be something else can stay.
    func box(withOutline: Bool) -> IsometricBox? {
        let drops = hasOutline && (isOutlineLikely || !withOutline)
        return IsometricBox(image, solid: isSolid.indices.map { isSolid[$0] && !(drops && isRim[$0]) }, line: isLine.map { drops && $0 })
    }

    func neighbors(_ index: Int) -> [Int] { Self.neighbors(index, width: width, count: isSolid.count) }

    /// Those that share a side.
    static func neighbors(_ index: Int, width: Int, count: Int) -> [Int] {
        let x = index % width
        return [x > 0 ? index - 1 : -1, x < width - 1 ? index + 1 : -1, index - width, index + width].filter { $0 >= 0 && $0 < count }
    }

    /// Those that share a corner as well, or all within some more steps.
    static func around(_ index: Int, width: Int, count: Int, steps: Int = 1) -> [Int] {
        let x = index % width, y = index / width, height = count / width
        return (max(y - steps, 0)...min(y + steps, height - 1)).flatMap { row in (max(x - steps, 0)...min(x + steps, width - 1)).map { row * width + $0 } }.filter { $0 != index }
    }

    /// Lines that go through a part, such as between a lid and its chest. What is left in the corners of an outline is none.
    var isDrawn: [Bool] {
        var result = [Bool](repeating: false, count: isSolid.count), rest = Set(isLine.indices.filter { isLine[$0] && !isRim[$0] })
        while let start = rest.popFirst() {
            var piece = [start], next = 0
            while next < piece.count {
                for other in Self.around(piece[next], width: width, count: isSolid.count) where rest.remove(other) != nil { piece.append(other) }
                next += 1
            }
            if piece.count > 2 * lineWidth * lineWidth { for index in piece { result[index] = true } }
        }
        return result
    }
}
