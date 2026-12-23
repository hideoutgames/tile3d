import Foundation
import simd

/// Finds the color that is one step lighter or darker than another one, in the tile itself if there is one, and in the palette otherwise.
nonisolated final class TileColors {
    private struct Tone {
        var color: RGBA
        var lab: SIMD3<Float>
    }

    /// Pixel art gets by with fewer colors than this. In a photo, a step is just a little more light.
    private static let mostColors = 256
    /// How different two colors of one ramp can be.
    private static let farthest: Float = 0.42

    /// Every color of the tile once, or none when there are too many.
    private var own: [Tone] = []
    private var places: [RGBA: Int] = [:]
    /// How often two colors of the tile lie next to each other. Whoever drew it put the steps of a ramp side by side.
    private var contacts: [Int] = []
    private let palette: [Tone]
    private let ramps: PaletteSteps
    private var lighter: [RGBA: RGBA] = [:]
    private var darker: [RGBA: RGBA] = [:]

    init(_ tile: PixelImage, palette: [RGBA]) {
        self.palette = palette.map { Tone(color: $0, lab: $0.lab) }
        ramps = PaletteSteps(palette)
        let pixels = tile.pixels.map { $0.a > 0 ? RGBA(r: $0.r, g: $0.g, b: $0.b, a: 255) : .clear }
        for color in pixels where color.a > 0 && places[color] == nil {
            places[color] = own.count
            own.append(Tone(color: color, lab: color.lab))
            if own.count > Self.mostColors { break }
        }
        guard own.count <= Self.mostColors else {
            (own, places) = ([], [:])
            return
        }
        let numbers = pixels.map { places[$0] ?? -1 }, count = own.count
        contacts = [Int](repeating: 0, count: count * count)
        for y in 0..<tile.height {
            for x in 0..<tile.width {
                let index = y * tile.width + x, number = numbers[index]
                for other in [x + 1 < tile.width ? numbers[index + 1] : -1, y + 1 < tile.height ? numbers[index + tile.width] : -1] where number >= 0 && other >= 0 {
                    contacts[number * count + other] += 1
                    contacts[other * count + number] += 1
                }
            }
        }
    }

    func step(from color: RGBA, by steps: Int) -> RGBA {
        guard color.a > 0, steps != 0 else { return color }
        var result = RGBA(r: color.r, g: color.g, b: color.b, a: 255)
        if steps == PictureChange.glint { result = glint(on: result) } else {
            for _ in 0..<abs(steps) { result = next(to: result, isLighter: steps > 0) }
        }
        result.a = color.a
        return result
    }

    /// The lightest color there is, and among several of them the one that suits the surroundings.
    private func glint(on color: RGBA) -> RGBA {
        let lab = color.lab
        func value(_ tone: Tone) -> Float { tone.lab.x - 0.35 * simd_distance(SIMD2(tone.lab.y, tone.lab.z), SIMD2(lab.y, lab.z)) }
        return (own + palette).max { value($0) < value($1) }?.color ?? .white
    }

    private func next(to color: RGBA, isLighter: Bool) -> RGBA {
        if let known = isLighter ? lighter[color] : darker[color] { return known }
        let result = find(from: color, isLighter: isLighter)
        if isLighter { lighter[color] = result } else { darker[color] = result }
        return result
    }

    private func find(from color: RGBA, isLighter: Bool) -> RGBA {
        let lab = color.lab, strength = simd_length(SIMD2(lab.y, lab.z))
        guard let place = places[color] else {
            return own.isEmpty ? RGBA(lab: SIMD3(min(max(lab.x + (isLighter ? 0.09 : -0.09), 0), 1), lab.y, lab.z)) : ramps.step(from: color, lighter: isLighter)
        }
        func climb(_ tone: Tone) -> Float { isLighter ? tone.lab.x - lab.x : lab.x - tone.lab.x }
        let candidates = own.indices.filter { climb(own[$0]) > 0.012 }
        let touching = max(candidates.reduce(0) { $0 + contacts[place * own.count + $1] }, 1)
        func cost(_ index: Int) -> Float {
            let tone = own[index], fade = abs(simd_length(SIMD2(tone.lab.y, tone.lab.z)) - strength)
            let turn = max(simd_distance_squared(SIMD2(lab.y, lab.z), SIMD2(tone.lab.y, tone.lab.z)) - fade * fade, 0).squareRoot()
            let share = Float(contacts[place * own.count + index]) / Float(touching)
            return climb(tone) + 2 * turn + fade - 0.15 * min(share * 4, 1)
        }
        if let best = candidates.min(by: { (cost($0), own[$0].color.hex) < (cost($1), own[$1].color.hex) }), cost(best) < Self.farthest { return own[best].color }
        return ramps.step(from: color, lighter: isLighter)
    }
}
