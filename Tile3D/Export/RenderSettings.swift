import CoreGraphics
import Foundation

/// What the Export mode makes.
nonisolated enum ExportKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case model, picture, video, sprites, sheets

    var id: Self { self }

    /// Whether it can go into the same folder again and again.
    var hasPlace: Bool { self == .model || self == .sheets }

    var title: LocalizedStringResource {
        switch self {
        case .model: "Model"
        case .picture: "Picture"
        case .video: "Video"
        case .sprites: "Sprites"
        case .sheets: "Sheets"
        }
    }
}

nonisolated enum PictureShape: String, CaseIterable, Identifiable, Codable, Sendable {
    case square, tall, landscape, wide, portrait

    var id: Self { self }

    var title: String {
        switch self {
        case .square: "1:1"
        case .tall: "4:5"
        case .landscape: "4:3"
        case .wide: "16:9"
        case .portrait: "9:16"
        }
    }

    /// Width divided by height.
    var aspect: CGFloat {
        switch self {
        case .square: 1
        case .tall: 4 / 5
        case .landscape: 4 / 3
        case .wide: 16 / 9
        case .portrait: 9 / 16
        }
    }

    /// Both sides are even, because videos ask for that.
    func size(longSide: Int) -> PixelSize {
        func even(_ value: CGFloat) -> Int { max(Int((value / 2).rounded()) * 2, 2) }
        let long = CGFloat(longSide)
        return aspect >= 1 ? PixelSize(width: even(long), height: even(long / aspect)) : PixelSize(width: even(long * aspect), height: even(long))
    }

    func size(shortSide: Int) -> PixelSize { size(longSide: Int((CGFloat(shortSide) * max(aspect, 1 / aspect)).rounded())) }
}

nonisolated struct PixelSize: Equatable, Hashable, Sendable {
    var width: Int
    var height: Int

    var title: String { "\(width) x \(height)" }
}

nonisolated enum VideoFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4, gif

    var id: Self { self }
    var title: String { self == .mp4 ? "MP4" : "GIF" }
}

nonisolated enum BackgroundKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case none, color, gradient, picture

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .none: "None"
        case .color: "Color"
        case .gradient: "Gradient"
        case .picture: "Picture"
        }
    }
}

/// The views that 2D games show their sprites in. None of them has any perspective.
enum SpriteView: CaseIterable, Identifiable {
    case side, threeQuarter, isometric, top

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .side: "Side"
        case .threeQuarter: "Three Quarter"
        case .isometric: "Isometric"
        case .top: "Top Down"
        }
    }

    private var pitch: Float {
        switch self {
        case .side: 0
        case .threeQuarter: .pi / 4
        // Slanted lines go two pixels across for every pixel up.
        case .isometric: .pi / 6
        case .top: .pi / 2 - 0.001
        }
    }

    /// The horizontal angle closest to another one, straight on or across a corner.
    private func yaw(near yaw: Float) -> Float {
        let quarter = Float.pi / 2, corner = self == .isometric ? quarter / 2 : 0
        return ((yaw - corner) / quarter).rounded() * quarter + corner
    }

    func apply(to camera: inout OrbitCamera) {
        camera.isOrthographic = true
        camera.pitch = pitch
        camera.yaw = yaw(near: camera.yaw)
    }

    func matches(_ camera: OrbitCamera) -> Bool {
        camera.isOrthographic && abs(camera.pitch - pitch) < 0.002 && abs(camera.yaw - yaw(near: camera.yaw)) < 0.002
    }
}

/// How renders look and how large they are. The same for every project, so that a series of pictures matches.
nonisolated struct RenderSettings: Codable, Equatable, Sendable {
    var isLit = true
    /// Where the sun stands, seen from the camera. Zero is behind the viewer, and positive angles are to the right.
    var sunYaw: Float = -1.09
    var sunPitch: Float = 0.88
    var hasShadow = true

    var isPixelated = false
    /// Hard pixels along the longer side.
    var pixelCount = 128

    var hasOutline = false
    var outlineColor = RGBA(r: 38, g: 34, b: 56, a: 255)
    /// A share of the longer side.
    var outlineWidth: Float = 0.006

    var background = BackgroundKind.gradient
    var plainColor = RGBA.white
    var topColor = RGBA(r: 190, g: 220, b: 255, a: 255)
    var bottomColor = RGBA(r: 250, g: 240, b: 225, a: 255)

    private struct Tiling: Codable, Equatable {
        var isOn = false
        var size: Float = 0.25
    }

    /// The picture behind the model, see `Backdrops`. Settings from before there were any have none of these.
    var backdrop: UUID?
    /// Every picture keeps its own, so that a pattern is still one after a look at a photo.
    private var tilings: [UUID: Tiling]?
    private var tiling: Tiling {
        get { backdrop.flatMap { tilings?[$0] } ?? Tiling() }
        set { if let backdrop { tilings = (tilings ?? [:]).merging([backdrop: newValue]) { $1 } } }
    }
    /// Whether the picture repeats, or fills everything.
    var tilesBackdrop: Bool {
        get { tiling.isOn }
        set { tiling.isOn = newValue }
    }
    /// How large it is when it repeats, see `BackdropLayout.share`.
    var backdropSize: Float {
        get { tiling.size }
        set { tiling.size = newValue }
    }
    /// Forgets pictures that are gone.
    mutating func keepBackdrops(_ ids: [UUID]) { tilings = tilings?.filter { ids.contains($0.key) } }

    /// Settings from before there was any of it have neither of these.
    private var blurStrength: Float?
    private var fogStrength: Float?
    /// Nil as long as far parts turn into whatever is behind them.
    var fogColor: RGBA?

    /// How far everything is out of focus that is not at the sharp place, from 0 to 1.
    var blur: Float {
        get { blurStrength ?? 0 }
        set { blurStrength = newValue }
    }
    /// How soon far parts fade, from 0 to 1.
    var fog: Float {
        get { fogStrength ?? 0 }
        set { fogStrength = newValue }
    }

    /// The colors of the background for the other time of day. Nobody wants a bright sky behind a dark house.
    private struct Backdrop: Codable, Equatable {
        var plain = RGBA(r: 24, g: 28, b: 48, a: 255)
        var top = RGBA(r: 9, g: 14, b: 38, a: 255)
        var bottom = RGBA(r: 45, g: 60, b: 104, a: 255)
        var fog: RGBA?
    }

    /// Nil by day. Settings from before there were nights have neither.
    private var backdropByDay: Backdrop?
    private var backdropAtNight: Backdrop?

    /// Shows the model at night. Both times of day keep a background of their own.
    var isNight: Bool {
        get { backdropByDay != nil }
        set {
            guard newValue != isNight else { return }
            let current = Backdrop(plain: plainColor, top: topColor, bottom: bottomColor, fog: fogColor), other = newValue ? backdropAtNight ?? Backdrop() : backdropByDay!
            (plainColor, topColor, bottomColor, fogColor) = (other.plain, other.top, other.bottom, other.fog)
            if newValue { backdropByDay = current } else { (backdropAtNight, backdropByDay) = (current, nil) }
        }
    }

    var shape = PictureShape.square
    /// Width divided by height. Sprites are always square.
    func aspect(of kind: ExportKind) -> CGFloat { kind == .sprites ? 1 : shape.aspect }

    /// Settings from before there were any have none.
    private var timelapseSettings: TimelapseSettings?
    var timelapse: TimelapseSettings {
        get { timelapseSettings ?? TimelapseSettings() }
        set { timelapseSettings = newValue }
    }

    var pictureSide = 2048
    var videoSide = 1080
    var gifSide = 480
    var videoFormat = VideoFormat.mp4
    /// Seconds for one full turn.
    var turnSeconds = 4
    var directions = 8
    var spriteFrames = 8
    var spriteSide = 64

    static let pictureSides = [1024, 2048, 4096, 8192]
    static let videoSides = [720, 1080, 2160]
    static let gifSides = [240, 320, 480, 640]
    static let turnLengths = [2, 3, 4, 6, 8, 12]
    static let directionCounts = [1, 4, 8, 16]
    static let frameCounts = [1, 2, 4, 6, 8, 12, 16, 24]
    static let spriteSides = [16, 24, 32, 48, 64, 96, 128, 256, 512]
}

// MARK: Models

nonisolated enum ModelFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case glb, fbx

    var id: Self { self }
    var title: String { rawValue.uppercased() }
}

/// An app that opens models, and what it opens best.
nonisolated enum ModelDestination: String, CaseIterable, Identifiable, Codable, Sendable {
    case blender, godot, unity, unreal, haptic

    var id: Self { self }

    var title: String {
        switch self {
        case .blender: "Blender"
        case .godot: "Godot"
        case .unity: "Unity"
        case .unreal: "Unreal Engine"
        case .haptic: "Haptic"
        }
    }

    /// Unity and Unreal Engine read rigs and animations from FBX without any extra package. The others prefer glTF,
    /// which also tells them to keep pixels sharp.
    var settings: ModelSettings {
        switch self {
        case .blender, .godot, .haptic: ModelSettings(format: .glb)
        case .unity, .unreal: ModelSettings(format: .fbx)
        }
    }
}

nonisolated struct ModelSettings: Codable, Equatable, Sendable {
    var format: ModelFormat
    var includesRig = true
    var includesAnimations = true
    /// Both sides show, the same as on the canvas.
    var isDoubleSided = true
    var isUnlit = false
    var scale: Float = 1
    /// Nil means true, which is also what settings from before there were collisions say.
    var includesCollisions: Bool?
    /// False for people who want to share the texture between models, which only works with the whole sheet. Nil means true.
    var hasCleanEdges: Bool?
    /// Nil means false.
    var trimsClearAreas: Bool?

    var options: ExportOptions {
        var options = ExportOptions()
        options.includesRig = includesRig
        options.includesAnimations = includesAnimations
        options.isDoubleSided = isDoubleSided
        options.isUnlit = isUnlit
        options.scale = scale
        options.hasCleanEdges = hasCleanEdges ?? true
        options.trimsClearAreas = trimsClearAreas ?? false
        return options
    }
}

/// The numbers that people can scale a model by.
nonisolated enum ExportScale {
    static let range: ClosedRange<Float> = 0.0001...10_000
    private static let step: Float = 0.25

    /// Reads what somebody has typed, with a point or a comma. Nil for everything that is no size.
    static func read(_ text: String) -> Float? {
        guard let value = Float(text.replacing(",", with: ".").trimmingCharacters(in: .whitespaces)), value.isFinite, value > 0 else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// The next quarter up.
    static func larger(_ scale: Float) -> Float { min(((scale / step + 1e-3).rounded(.down) + 1) * step, range.upperBound) }

    /// The next quarter down, and halves below the first one.
    static func smaller(_ scale: Float) -> Float { scale > step * 1.001 ? ((scale / step - 1e-3).rounded(.up) - 1) * step : max(scale / 2, range.lowerBound) }
}
