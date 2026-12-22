import Foundation
import simd

nonisolated extension RGBA {
    /// Lightness and two color axes in which equal distances look equal.
    var lab: SIMD3<Float> {
        func linear(_ byte: UInt8) -> Float {
            let value = Float(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(r), g = linear(g), b = linear(b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    init(lab: SIMD3<Float>, alpha: UInt8 = 255) {
        let chroma = simd_length(SIMD2(lab.y, lab.z))
        self = Palette.oklch(lightness: Double(lab.x), chroma: Double(chroma), hue: Double(atan2(lab.z, lab.y)) * 180 / .pi)
        a = alpha
    }

    // MARK: Hue, saturation and brightness

    /// All three from 0 to 1.
    var hsb: SIMD3<Float> {
        let r = Float(r) / 255, g = Float(g) / 255, b = Float(b) / 255
        let high = max(r, g, b), range = high - min(r, g, b)
        guard range > 0 else { return SIMD3(0, 0, high) }
        let sector = high == r ? (g - b) / range : high == g ? (b - r) / range + 2 : (r - g) / range + 4
        return SIMD3((sector < 0 ? sector + 6 : sector) / 6, range / high, high)
    }

    init(hsb: SIMD3<Float>, alpha: UInt8 = 255) {
        let hue = (hsb.x - hsb.x.rounded(.down)) * 6, saturation = min(max(hsb.y, 0), 1), brightness = min(max(hsb.z, 0), 1)
        func part(_ offset: Float) -> UInt8 {
            let k = (offset + hue).truncatingRemainder(dividingBy: 6)
            return UInt8((brightness * (1 - saturation * max(0, min(k, 4 - k, 1))) * 255).rounded())
        }
        self.init(r: part(5), g: part(3), b: part(1), a: alpha)
    }

    // MARK: Hex

    var hex: String { String(format: "%02X%02X%02X", r, g, b) }

    /// Reads three, six or eight digits, with or without a leading number sign.
    init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        let full = digits.count == 6 ? value << 8 | 0xFF : value
        self.init(r: UInt8(full >> 24), g: UInt8(full >> 16 & 0xFF), b: UInt8(full >> 8 & 0xFF), a: UInt8(full & 0xFF))
    }
}

/// Finds the color that is one step lighter or darker in a palette. Remembers every answer.
nonisolated final class PaletteSteps {
    private let colors: [(color: RGBA, lab: SIMD3<Float>)]
    private let places: [RGBA: Int]
    private var lighter: [RGBA: RGBA] = [:]
    private var darker: [RGBA: RGBA] = [:]

    private static let smallestStep: Float = 0.025
    /// Colors in a row of the palette or below each other.
    private static let neighbors = [-1, 1, -Palette.columns, Palette.columns]
    private static let largestNeighborCost: Float = 0.45

    init(_ palette: [RGBA]) {
        colors = palette.map { ($0, $0.lab) }
        places = Dictionary(palette.enumerated().map { ($1, $0) }) { first, _ in first }
    }

    func step(from old: RGBA, lighter isLighter: Bool) -> RGBA {
        guard old.a > 0 else { return old }
        if let known = isLighter ? lighter[old] : darker[old] { return known }
        let lab = old.lab
        func best(_ choices: some Sequence<Int>) -> (cost: Float, index: Int)? {
            choices.compactMap { index in Self.cost(from: lab, to: colors[index].lab, isLighter: isLighter).map { ($0, index) } }.min { $0.0 < $1.0 }
        }
        // Whoever made the palette put the steps of a ramp next to each other, so those come first.
        var solid = old
        solid.a = 255
        let near = places[solid].flatMap { place in best(Self.neighbors.map { place + $0 }.filter(colors.indices.contains)) }
        var result = old
        if let near, near.cost < Self.largestNeighborCost {
            result = colors[near.index].color
        } else if let any = best(colors.indices) {
            result = colors[any.index].color
        }
        result.a = old.a
        if isLighter { lighter[old] = result } else { darker[old] = result }
        return result
    }

    /// Low for a small step in lightness that keeps the hue. Nil when it is no step in the right direction.
    private static func cost(from a: SIMD3<Float>, to b: SIMD3<Float>, isLighter: Bool) -> Float? {
        let climb = isLighter ? b.x - a.x : a.x - b.x
        guard climb > smallestStep else { return nil }
        let strengths = (simd_length(SIMD2(a.y, a.z)), simd_length(SIMD2(b.y, b.z)))
        let across = max(simd_distance_squared(SIMD2(a.y, a.z), SIMD2(b.y, b.z)) - (strengths.0 - strengths.1) * (strengths.0 - strengths.1), 0).squareRoot()
        return climb + 2 * across + 0.6 * abs(strengths.0 - strengths.1)
    }
}

/// The colors between two others, all taken from a palette.
nonisolated struct PaletteBlend: Sendable {
    let steps: [RGBA]

    init(from start: RGBA, to end: RGBA, palette: [RGBA]) {
        let colors = palette.map { ($0, $0.lab) }, a = start.lab, b = end.lab, span = simd_distance(a, b)
        var steps = [start]
        for index in 1..<32 {
            let wanted = simd_mix(a, b, SIMD3(repeating: Float(index) / 32))
            // A color far off to the side would look like a stain.
            guard let nearest = colors.min(by: { simd_distance($0.1, wanted) < simd_distance($1.1, wanted) }),
                  simd_distance(nearest.1, wanted) < span * 0.3, !steps.contains(nearest.0), nearest.0 != end else { continue }
            steps.append(nearest.0)
        }
        if end != start { steps.append(end) }
        self.steps = steps
    }

    /// The color at a place between 0 and 1. A dithered blend mixes neighbors in a pattern.
    func color(at value: Double, x: Int, y: Int, isDithered: Bool) -> RGBA {
        let value = min(max(value, 0), 1)
        guard isDithered, steps.count > 1 else { return steps[min(Int(value * Double(steps.count)), steps.count - 1)] }
        let place = value * Double(steps.count - 1), index = min(Int(place), steps.count - 2)
        return steps[place - Double(index) > Self.pattern[(y & 3) * 4 + (x & 3)] ? index + 1 : index]
    }

    /// Thresholds for mixing two colors, spread as evenly as possible over 4 by 4 pixels.
    private static let pattern: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }
}

nonisolated extension Palette {
    /// How many colors the palette shows next to each other.
    static let columns = 8

    /// New colors in even steps between two others, without the two themselves.
    static func ramp(from start: RGBA, to end: RGBA, steps: Int) -> [RGBA] {
        let a = start.lab, b = end.lab
        return (1..<max(steps + 1, 1)).map { RGBA(lab: simd_mix(a, b, SIMD3(repeating: Float($0) / Float(steps + 1)))) }
    }

    /// Grays first, then hue by hue, each from dark to light.
    static func sorted(_ colors: [RGBA]) -> [RGBA] {
        func key(_ color: RGBA) -> (Int, Float) {
            let lab = color.lab, chroma = simd_length(SIMD2(lab.y, lab.z))
            guard chroma > 0.03 else { return (-1, lab.x) }
            let turn = atan2(lab.z, lab.y) / (2 * .pi)
            return (Int((turn < 0 ? turn + 1 : turn) * 10), lab.x)
        }
        return colors.map { ($0, key($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    static func unique(_ colors: [RGBA]) -> [RGBA] {
        var seen: Set<RGBA> = []
        return colors.filter { seen.insert($0).inserted }
    }
}

/// A palette that comes with the app.
nonisolated struct BuiltInPalette: Identifiable, Sendable {
    let name: LocalizedStringResource
    let colors: [RGBA]

    var id: String { name.key }

    /// Colors from dark to light. Shadows lean toward one hue and lights toward another, which keeps them lively.
    private static func ramp(_ count: Int, hue: (Double, Double), chroma: Double, lightness: (Double, Double)) -> [RGBA] {
        (0..<count).map { index in
            let t = count > 1 ? Double(index) / Double(count - 1) : 0.5
            // Strongest in the middle, calmer at both ends.
            let strength = chroma * (0.55 + 0.45 * sin(.pi * min(max(t * 0.9 + 0.08, 0), 1)))
            return Palette.oklch(
                lightness: lightness.0 + (lightness.1 - lightness.0) * t, chroma: strength,
                hue: hue.0 + (hue.1 - hue.0) * t)
        }
    }

    static let all: [BuiltInPalette] = [
        BuiltInPalette(name: "Standard", colors: Palette.standard),
        // Grass, leaves, earth, stone and sky for places out in the open.
        BuiltInPalette(name: "Meadow", colors:
            ramp(6, hue: (165, 112), chroma: 0.14, lightness: (0.28, 0.90))
            + ramp(5, hue: (195, 150), chroma: 0.09, lightness: (0.26, 0.76))
            + ramp(6, hue: (30, 82), chroma: 0.085, lightness: (0.26, 0.86))
            + ramp(5, hue: (275, 95), chroma: 0.022, lightness: (0.30, 0.90))
            + ramp(5, hue: (262, 205), chroma: 0.12, lightness: (0.36, 0.93))
            + [Palette.oklch(lightness: 0.62, chroma: 0.19, hue: 28), Palette.oklch(lightness: 0.80, chroma: 0.15, hue: 75),
               Palette.oklch(lightness: 0.92, chroma: 0.13, hue: 102), Palette.oklch(lightness: 0.72, chroma: 0.14, hue: 340),
               Palette.oklch(lightness: 0.98, chroma: 0.012, hue: 95)]),
        // Fire against cold stone, for caves and castles.
        BuiltInPalette(name: "Ember", colors:
            ramp(7, hue: (292, 255), chroma: 0.055, lightness: (0.17, 0.82))
            + ramp(8, hue: (350, 98), chroma: 0.20, lightness: (0.24, 0.95))
            + ramp(5, hue: (20, 70), chroma: 0.07, lightness: (0.25, 0.80))
            + ramp(4, hue: (200, 165), chroma: 0.10, lightness: (0.32, 0.84))),
        // Water, wood and rope under a low sun.
        BuiltInPalette(name: "Harbor", colors:
            ramp(7, hue: (268, 188), chroma: 0.105, lightness: (0.24, 0.94))
            + ramp(6, hue: (15, 78), chroma: 0.10, lightness: (0.28, 0.90))
            + ramp(3, hue: (25, 45), chroma: 0.18, lightness: (0.48, 0.76))),
        // Soft and bright, with violet instead of black.
        BuiltInPalette(name: "Sherbet", colors:
            [Palette.oklch(lightness: 0.36, chroma: 0.10, hue: 300)]
            + [10.0, 55, 95, 150, 205, 255, 310].flatMap { hue in
                [Palette.oklch(lightness: 0.70, chroma: 0.13, hue: hue - 14), Palette.oklch(lightness: 0.87, chroma: 0.075, hue: hue)]
            }
            + [Palette.oklch(lightness: 0.985, chroma: 0.012, hue: 85)]),
        // Twelve colors between nightfall and lamplight.
        BuiltInPalette(name: "Dusk", colors:
            ramp(8, hue: (278, 425), chroma: 0.135, lightness: (0.18, 0.93))
            + ramp(4, hue: (245, 180), chroma: 0.09, lightness: (0.36, 0.86))),
        // Four tones of one ink.
        BuiltInPalette(name: "Moss", colors: ramp(4, hue: (175, 118), chroma: 0.085, lightness: (0.26, 0.92)))
    ]
}
