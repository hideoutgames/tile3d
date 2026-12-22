import Foundation

/// A shift of all colors, with zero in the middle of every range.
nonisolated struct ColorAdjustment: Equatable, Sendable {
    /// Part of a full turn around the color wheel, from -0.5 to 0.5.
    var hue: Float = 0
    /// From -1 for gray to 1 for twice as strong.
    var saturation: Float = 0
    /// From -1 for black to 1 for white.
    var brightness: Float = 0

    var isNeutral: Bool { self == ColorAdjustment() }

    func apply(to color: RGBA) -> RGBA {
        guard color.a > 0, !isNeutral else { return color }
        var hsb = color.hsb
        hsb.x += hue
        hsb.y = min(hsb.y * (1 + saturation), 1)
        if brightness < 0 {
            hsb.z *= 1 + brightness
        } else {
            // Toward white, which needs less strength as well as more light.
            hsb.z += (1 - hsb.z) * brightness
            hsb.y *= 1 - brightness
        }
        return RGBA(hsb: hsb, alpha: color.a)
    }

    /// Pixel art repeats few colors many times, so every answer is kept.
    func apply(to image: inout PixelImage, in mask: PixelMask, over base: PixelImage) {
        var known: [RGBA: RGBA] = [:]
        var last = (from: RGBA.clear, to: RGBA.clear)
        image.recolor(mask, over: base) { _, _, color in
            if color == last.from { return last.to }
            let result: RGBA
            if let found = known[color] {
                result = found
            } else {
                result = apply(to: color)
                known[color] = result
            }
            last = (color, result)
            return result
        }
    }
}
