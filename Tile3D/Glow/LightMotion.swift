import Foundation

/// How a light gets darker and brighter again all by itself. Lights that stay as they are have none.
nonisolated struct LightMotion: Hashable, Sendable {
    enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case flicker, pulse, blink

        var id: Self { self }
    }

    enum Speed: Int, CaseIterable, Identifiable, Sendable {
        case slow, normal, fast

        var id: Self { self }
    }

    var kind: Kind
    var speed = Speed.normal

    static let all = Kind.allCases.flatMap { kind in Speed.allCases.map { LightMotion(kind: kind, speed: $0) } }

    init(kind: Kind, speed: Speed = .normal) { (self.kind, self.speed) = (kind, speed) }

    /// Its place among all of them, from 1 on. 0 stands for a light that stays as it is.
    var number: Int { kind.rawValue * Speed.allCases.count + speed.rawValue + 1 }

    init?(number: Int) {
        guard Self.all.indices.contains(number - 1) else { return nil }
        self = Self.all[number - 1]
    }

    // MARK: Time

    /// How many steps there are in a second.
    static let rate = 20

    /// Steps until it starts over.
    var steps: Int {
        let usual = switch kind {
        case .flicker: Self.flames.count * 4
        case .pulse: 48
        case .blink: 24
        }
        return switch speed {
        case .slow: usual * 2
        case .normal: usual
        case .fast: usual / 2
        }
    }

    /// The same in seconds.
    var duration: Double { Double(steps) / Double(Self.rate) }

    /// How bright a fire is from one moment to the next. Any order that nobody can follow does.
    private static let flames: [Float] = [1, 0.7, 0.92, 0.56, 0.84, 1, 0.64, 0.95, 0.76, 0.48, 0.88, 0.66]

    /// How much of the light is there, from 0 to 1. The share says how much of the time has passed until it starts over. All of them begin
    /// with everything they have, so whatever stands still shows the light that somebody has painted.
    func level(at share: Double) -> Float {
        let share = share - share.rounded(.down)
        switch kind {
        case .flicker:
            let place = share * Double(Self.flames.count), index = min(Int(place), Self.flames.count - 1), way = Float(place - Double(index))
            return Self.flames[index] * (1 - way) + Self.flames[(index + 1) % Self.flames.count] * way
        case .pulse: return 0.6 + 0.4 * Float(cos(share * 2 * .pi))
        case .blink: return share < 0.5 ? 1 : 0
        }
    }

    /// The moments that say everything about it, as shares of its time. In between it goes straight from one to the next, or not at all.
    var keys: [Double] {
        let count = switch kind {
        case .flicker: Self.flames.count
        case .pulse: 16
        case .blink: 2
        }
        return (0...count).map { Double($0) / Double(count) }
    }

    var isStepped: Bool { kind == .blink }
}

/// Files only know the number, so that a motion can get another name.
nonisolated extension LightMotion: Codable {
    init(from decoder: any Decoder) throws {
        guard let motion = LightMotion(number: try decoder.singleValueContainer().decode(Int.self)) else { throw CocoaError(.coderInvalidValue) }
        self = motion
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(number)
    }
}

/// How much of every kind of light is there at one moment. All lights go by the same clock, like tiles that move.
nonisolated struct LightLevels: Equatable, Sendable {
    /// What stands still shows all of its light.
    static let full = LightLevels()

    private var levels = SIMD16<Float>(repeating: 1)

    init() {}

    /// Every motion may be somewhere else on its way. The share says where.
    init(_ share: (LightMotion) -> Double) {
        for motion in LightMotion.all { levels[motion.number] = motion.level(at: share(motion)) }
    }

    /// Goes in whole steps, so that nothing is drawn again for a change that nobody sees.
    init(at seconds: Double) {
        let step = Self.step(at: seconds)
        self.init { Double(step % $0.steps) / Double($0.steps) }
    }

    private static func step(at seconds: Double) -> Int { Int((seconds * Double(LightMotion.rate) + 1e-6).rounded(.down)) }

    subscript(motion: LightMotion?) -> Float { levels[motion?.number ?? 0] }

    /// When any of these looks different again. Nil when there are none.
    static func nextChange(after seconds: Double, of motions: Set<LightMotion>) -> Double? {
        let step = step(at: seconds)
        return motions.map { motion in
            // A light that blinks stays as it is for half of its time.
            let length = motion.kind == .blink ? motion.steps / 2 : 1
            return Double((step / length + 1) * length) / Double(LightMotion.rate)
        }.min()
    }
}

/// The light of a sheet at one moment, as a picture that only changes where light moves.
nonisolated struct MovingGlow {
    private var source: Revision?
    private var levels = LightLevels.full
    /// Where light moves on the sheet, and in which ways.
    private(set) var area: PixelRect?
    private(set) var motions: Set<LightMotion> = []
    private var picture: PixelImage?

    mutating func picture(of glow: PixelImage, at next: LightLevels) -> PixelImage {
        if source != glow.revision {
            (source, picture, levels) = (glow.revision, nil, .full)
            (area, motions) = glow.movingLight
        }
        guard let area else { return glow }
        guard next != levels || picture == nil else { return picture! }
        levels = next
        var image = picture ?? glow
        image.edit(in: area) { out in
            for y in area.y..<area.maxY {
                for index in y * glow.width + area.x..<y * glow.width + area.maxX { out[index].a = glow.pixels[index].glow(at: next) }
            }
        }
        picture = image
        return image
    }
}

nonisolated extension PixelImage {
    /// The smallest rectangle around all light that moves, and how it does. Only for pictures of light.
    fileprivate var movingLight: (area: PixelRect?, motions: Set<LightMotion>) {
        var low = SIMD2(Int.max, Int.max), high = SIMD2(-1, -1), reds: Set<UInt8> = []
        pixels.withUnsafeBufferPointer { pixels in
            for index in pixels.indices where pixels[index].a > 0 && pixels[index].r < 255 {
                let place = SIMD2(index % width, index / width)
                (low, high) = (pointwiseMin(low, place), pointwiseMax(high, place))
                reds.insert(pixels[index].r)
            }
        }
        let motions = Set(reds.compactMap { RGBA(r: $0, g: 255, b: 255, a: 255).lightMotion })
        return motions.isEmpty ? (nil, []) : (PixelRect(x: low.x, y: low.y, width: high.x - low.x + 1, height: high.y - low.y + 1), motions)
    }
}

nonisolated extension RGBA {
    /// What the light of a sheet is made of. The alpha says how strong it is, and red how it moves. Without a motion it is white.
    static func glow(_ strength: UInt8, _ motion: LightMotion? = nil) -> RGBA {
        strength == 0 ? .clear : RGBA(r: 255 - UInt8((motion?.number ?? 0) * 20), g: 255, b: 255, a: strength)
    }

    /// How the light of a pixel moves. Only for pictures of light.
    var lightMotion: LightMotion? { r == 255 ? nil : LightMotion(number: (265 - Int(r)) / 20) }

    /// How strong the light of a pixel is at one moment.
    func glow(at levels: LightLevels) -> UInt8 {
        guard r < 255, a > 0 else { return a }
        return UInt8((Float(a) * levels[lightMotion]).rounded())
    }
}
