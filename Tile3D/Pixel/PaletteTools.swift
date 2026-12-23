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
    /// Anything smaller would hardly be seen.
    private static let leastStep: Float = 0.05

    /// How far apart the steps of a ramp are, with the usual way first. Some palettes keep ramps in rows, others in columns.
    private let ways: [Int]

    init(_ palette: [RGBA]) {
        let labs = palette.map(\.lab)
        colors = Array(zip(palette, labs))
        places = Dictionary(palette.enumerated().map { ($1, $0) }) { first, _ in first }
        func share(_ way: Int) -> Double {
            let pairs = zip(labs, labs.dropFirst(way)).map { a, b in Step(from: a, to: b, isLighter: b.x > a.x).isOnRamp }
            return pairs.isEmpty ? 0 : Double(pairs.count { $0 }) / Double(pairs.count)
        }
        ways = share(1) >= share(Palette.columns) ? [1, Palette.columns] : [Palette.columns, 1]
    }

    func step(from old: RGBA, lighter isLighter: Bool) -> RGBA {
        guard old.a > 0 else { return old }
        if let known = isLighter ? lighter[old] : darker[old] { return known }
        var solid = old
        solid.a = 255
        var result = places[solid].flatMap { nextOnRamp(from: $0, isLighter: isLighter) } ?? closest(to: solid, isLighter: isLighter) ?? old
        result.a = old.a
        if isLighter { lighter[old] = result } else { darker[old] = result }
        return result
    }

    /// Whoever made the palette put the steps of a ramp next to each other, so those come first. Where two ramps meet, the longer one counts.
    private func nextOnRamp(from place: Int, isLighter: Bool) -> RGBA? {
        for way in ways {
            let lengths = [-way, way].map { (way: $0, length: length(from: place, way: $0, isLighter: isLighter)) }
            if let best = lengths.max(by: { $0.length < $1.length }), best.length > 0 { return colors[place + best.way].color }
        }
        return nil
    }

    /// How many steps a ramp goes on.
    private func length(from place: Int, way: Int, isLighter: Bool) -> Int {
        var length = 0, place = place
        while colors.indices.contains(place + way), Step(from: colors[place].lab, to: colors[place + way].lab, isLighter: isLighter).isOnRamp {
            place += way
            length += 1
        }
        return length
    }

    private func closest(to color: RGBA, isLighter: Bool) -> RGBA? {
        let lab = color.lab
        return colors.map { (color: $0.color, step: Step(from: lab, to: $0.lab, isLighter: isLighter)) }
            .filter { $0.step.climb > Self.leastStep }.min { $0.step.cost < $1.step.cost }?.color
    }

    private struct Step {
        /// How much lighter or darker it gets.
        let climb: Float
        /// How far the hue moves, no matter how strong the colors are.
        let turn: Float
        /// How much stronger or weaker the color gets.
        let fade: Float
        let cost: Float

        init(from a: SIMD3<Float>, to b: SIMD3<Float>, isLighter: Bool) {
            climb = isLighter ? b.x - a.x : a.x - b.x
            let old = SIMD2(a.y, a.z), new = SIMD2(b.y, b.z)
            fade = abs(simd_length(old) - simd_length(new))
            turn = max(simd_distance_squared(old, new) - fade * fade, 0).squareRoot()
            cost = climb + 2 * turn + 2 * fade
        }

        /// Whether it looks like the next color of the same ramp.
        var isOnRamp: Bool { climb > 0.015 && climb < 0.22 && turn < 0.06 && fade < 0.09 }
    }
}

/// The colors between two others, all taken from a palette.
nonisolated struct PaletteBlend: Sendable {
    let steps: [RGBA]

    /// Finds the smoothest way through the palette. Many small steps are better than a few large ones.
    init(from start: RGBA, to end: RGBA, palette: [RGBA]) {
        guard start != end else {
            steps = [start]
            return
        }
        let colors = [start] + palette.filter { $0 != start && $0 != end } + [end], labs = colors.map(\.lab)
        let places = colors.map(palette.firstIndex), strengths = labs.map { simd_length(SIMD2($0.y, $0.z)) }
        // Between two grays, anything with a hue would look like a stain.
        let isGray = max(strengths[0], strengths[colors.count - 1]) < 0.03
        func cost(from a: Int, to b: Int) -> Float {
            var cost = pow(simd_distance(labs[a], labs[b]), 1.6)
            if isGray { cost *= 1 + 10 * strengths[b] }
            // Whoever made the palette put the steps of a ramp next to each other.
            if let a = places[a], let b = places[b], abs(a - b) == 1 || abs(a - b) == Palette.columns { cost *= 0.7 }
            return cost
        }
        var costs = [Float](repeating: .infinity, count: colors.count), previous = [Int?](repeating: nil, count: colors.count)
        var open = Set(colors.indices)
        costs[0] = 0
        while let next = open.min(by: { (costs[$0], $0) < (costs[$1], $1) }), next != colors.count - 1 {
            open.remove(next)
            for other in open {
                let total = costs[next] + cost(from: next, to: other)
                if total < costs[other] { (costs[other], previous[other]) = (total, next) }
            }
        }
        var way = [colors.count - 1]
        while let last = way.last, let before = previous[last] { way.append(before) }
        steps = way.reversed().map { colors[$0] }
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

    private static func tone(_ lightness: Double, _ chroma: Double, _ hue: Double) -> RGBA { Palette.oklch(lightness: lightness, chroma: chroma, hue: hue) }

    static let standard = BuiltInPalette(name: "Standard", colors: Palette.standard)
    static let all = [standard] + popular + own

    /// Eight colors make a row in the panel, so ramps are eight or four steps long.
    static let own: [BuiltInPalette] = [
        // Grass, earth, pine, sky and stone for places out in the open.
        BuiltInPalette(name: "Meadow", colors:
            ramp(8, hue: (172, 110), chroma: 0.14, lightness: (0.27, 0.92))
            + ramp(8, hue: (28, 84), chroma: 0.085, lightness: (0.25, 0.90))
            + ramp(4, hue: (205, 155), chroma: 0.075, lightness: (0.30, 0.68))
            + ramp(4, hue: (262, 212), chroma: 0.12, lightness: (0.45, 0.92))
            + ramp(4, hue: (280, 90), chroma: 0.018, lightness: (0.34, 0.86))
            + [tone(0.60, 0.19, 27), tone(0.79, 0.155, 72), tone(0.74, 0.13, 345), tone(0.985, 0.012, 95)]),
        // Fire against cold stone, for caves and castles.
        BuiltInPalette(name: "Ember", colors:
            ramp(8, hue: (295, 252), chroma: 0.055, lightness: (0.16, 0.86))
            + ramp(8, hue: (-8, 98), chroma: 0.19, lightness: (0.24, 0.95))
            + ramp(4, hue: (22, 68), chroma: 0.075, lightness: (0.27, 0.76))
            + ramp(4, hue: (205, 165), chroma: 0.095, lightness: (0.32, 0.84))),
        // Water, wood and signal red under a low sun.
        BuiltInPalette(name: "Harbor", colors:
            ramp(8, hue: (270, 188), chroma: 0.105, lightness: (0.23, 0.95))
            + ramp(5, hue: (15, 80), chroma: 0.095, lightness: (0.28, 0.91))
            + ramp(3, hue: (24, 48), chroma: 0.19, lightness: (0.46, 0.76))),
        // Soft and bright. Every color has its shadow above it, and violet stands in for black.
        BuiltInPalette(name: "Sherbet", colors:
            [tone(0.36, 0.10, 300)] + [2.0, 42, 82, 140, 195, 245, 300].map { tone(0.69, 0.13, $0) }
            + [tone(0.985, 0.012, 85)] + [12.0, 58, 96, 152, 207, 257, 312].map { tone(0.88, 0.075, $0) }),
        // Twelve colors between nightfall and lamplight.
        BuiltInPalette(name: "Dusk", colors:
            ramp(8, hue: (278, 425), chroma: 0.135, lightness: (0.18, 0.93))
            + ramp(4, hue: (245, 180), chroma: 0.09, lightness: (0.36, 0.86))),
        // Four tones of one ink.
        BuiltInPalette(name: "Moss", colors: ramp(4, hue: (175, 118), chroma: 0.085, lightness: (0.26, 0.92)))
    ]
}
