import CoreGraphics
import Foundation
import simd

/// What gets rendered and how. The canvas shows it, and a copy of it stays the same while a file is written.
struct RenderPlan {
    var kind: ExportKind
    var settings: RenderSettings
    /// The clip that is shown, or nil for the model at rest.
    var clip: Clip?
    var clipFrame = 0.0
    /// Turns the model while the clip plays.
    var turnsClip = false
    /// What all other objects do meanwhile.
    var otherClips: [UUID: Clip] = [:]

    // MARK: Shots

    /// A moment of the clip, seen after the model has turned.
    struct Shot {
        var frame: Double?
        var turn: Float = 0
    }

    /// Whether the model shows all of its sides.
    var turns: Bool { kind == .sprites || kind == .video && (clip == nil || turnsClip) }

    /// The single shot of a picture.
    var still: Shot { Shot(frame: clipFrame) }

    /// How many shots there are before the first one comes again.
    var count: Int {
        switch kind {
        case .model, .picture: 1
        case .video: clip == nil ? Int(Double(settings.turnSeconds) * framesPerSecond) : round * rounds
        case .sprites: spriteFrames * settings.directions
        }
    }

    var framesPerSecond: Double {
        switch kind {
        case .model, .picture: 1
        case .video:
            // Pixel art moves in fewer steps, the way it is drawn by hand. GIF files count in hundredths of a second.
            switch (settings.videoFormat, settings.isPixelated) {
            case (.mp4, false): 30
            case (.mp4, true): 15
            case (.gif, false): 25
            case (.gif, true): 100 / 7
            }
        case .sprites: clip.map { spriteFrames > 1 ? Double(spriteFrames) / $0.duration : 3 } ?? 3
        }
    }

    /// Shots in one round of the clip.
    private var round: Int { max(Int(((clip?.duration ?? 1) * framesPerSecond).rounded()), 1) }

    /// Whole rounds of the clip, so that the end leads back to the start.
    private var rounds: Int {
        guard let clip else { return 1 }
        if turnsClip { return max(Int((Double(settings.turnSeconds) / clip.duration).rounded()), 1) }
        // A GIF repeats by itself. A video should not be over before anyone has seen it.
        return settings.videoFormat == .gif ? 1 : max(Int((3 / clip.duration).rounded(.up)), 1)
    }

    func shot(_ index: Int) -> Shot {
        let index = index % max(count, 1), share = Float(index) / Float(max(count, 1))
        switch kind {
        case .model, .picture: return still
        case .video:
            guard let clip else { return Shot(turn: share * 2 * .pi) }
            return Shot(frame: Double(index % round) / Double(round) * Double(clip.frameCount), turn: turnsClip ? share * 2 * .pi : 0)
        case .sprites:
            let column = index % spriteFrames, row = index / spriteFrames, turn = Float(row) / Float(settings.directions) * 2 * .pi
            guard let clip, spriteFrames > 1 else { return Shot(frame: clipFrame, turn: turn) }
            return Shot(frame: Double(column) / Double(spriteFrames) * Double(clip.frameCount), turn: turn)
        }
    }

    /// How the objects stand at some moments that tell how much room the clip needs. The clip belongs to the given object.
    func moments(of leader: UUID) -> [Project.ObjectPose] {
        let frames = clip.map { clip in kind == .picture ? [clipFrame] : (0..<8).map { Double($0) / 8 * Double(clip.frameCount) } } ?? [0]
        return frames.map { frame in
            { object in object.id == leader ? pose(clip, at: frame) : pose(otherClips[object.id], at: frame, isOther: true) }
        }
    }

    /// Other objects are as far in their clips as the time says, and begin again whenever they are through.
    private func pose(_ shown: Clip?, at frame: Double, isOther: Bool = false) -> (TrackTarget) -> Pose {
        guard let clip, let shown else { return { _ in .rest } }
        let frame = isOther ? shown.frame(after: frame / Double(clip.framesPerSecond)) : frame
        return { shown.pose(of: $0, at: frame) }
    }

    /// Puts the model and the light where a shot needs them. The light stays with the camera.
    func apply(_ shot: Shot, to frame: inout SceneFrame) {
        if let bounds = frame.project.sceneBounds { frame.camera.turn(by: shot.turn, around: (bounds.min + bounds.max) / 2) }
        frame.isLit = settings.isLit
        frame.light = SceneLight(yaw: frame.camera.yaw + settings.sunYaw, pitch: settings.sunPitch, castsShadows: settings.hasShadow)
        guard clip != nil, let moment = shot.frame else { return }
        frame.apply(pose(clip, at: moment))
        frame.objectPoses = otherClips.mapValues { pose($0, at: moment, isOther: true) }
    }

    // MARK: Sprites

    var spriteFrames: Int { clip == nil ? 1 : settings.spriteFrames }

    /// One row of frames for every direction, or a single row of directions.
    var spriteGrid: (columns: Int, rows: Int) { spriteFrames > 1 ? (spriteFrames, settings.directions) : (settings.directions, 1) }

    // MARK: Look

    /// Only these make sense for what is being made. MP4 files cannot be see through, and sprites have to be.
    var backgroundKinds: [BackgroundKind] {
        switch kind {
        case .sprites: [.none]
        case .video where settings.videoFormat == .mp4: [.color, .gradient]
        default: BackgroundKind.allCases
        }
    }

    var backgroundKind: BackgroundKind { backgroundKinds.contains(settings.background) ? settings.background : backgroundKinds[0] }

    var style: PictureStyle {
        let background: PictureStyle.Background = switch backgroundKind {
        case .none: .clear
        case .color: .color(settings.plainColor)
        case .gradient: .gradient(settings.topColor, settings.bottomColor)
        }
        return PictureStyle(
            background: background, outline: settings.hasOutline ? .init(color: settings.outlineColor, width: settings.outlineWidth) : nil,
            isPixelated: settings.isPixelated, fadesShadows: background == .clear)
    }

    // MARK: Size

    /// Width divided by height.
    var aspect: CGFloat { kind == .sprites ? 1 : settings.shape.aspect }

    private var wantedSize: PixelSize {
        switch kind {
        case .model, .picture: settings.shape.size(longSide: settings.pictureSide)
        case .video where settings.videoFormat == .mp4: settings.shape.size(shortSide: settings.videoSide)
        case .video: settings.shape.size(longSide: settings.gifSide)
        case .sprites: PixelSize(width: settings.spriteSide, height: settings.spriteSide)
        }
    }

    private var hasLargePixels: Bool { settings.isPixelated && kind != .sprites }

    /// The size that is drawn, before hard pixels are enlarged.
    var drawnSize: PixelSize { hasLargePixels ? settings.shape.size(longSide: settings.pixelCount) : wantedSize }

    /// How much hard pixels are enlarged afterwards.
    var scale: Int { hasLargePixels ? max(max(wantedSize.width, wantedSize.height) / settings.pixelCount, 1) : 1 }

    /// The size of a finished picture. Hard pixels only fit a whole number of times, so it can be a little smaller than what was chosen.
    var size: PixelSize { PixelSize(width: drawnSize.width * scale, height: drawnSize.height * scale) }
}
