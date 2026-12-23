import CoreGraphics
import Foundation
import simd

/// What gets rendered and how. The canvas shows it, and a copy of it stays the same while a file is written.
struct RenderPlan {
    var kind: ExportKind
    var settings: RenderSettings
    /// The clip that each object shows. Objects that are not listed stay at rest.
    var clips: [UUID: Clip] = [:]
    /// The object whose clip decides about time.
    var leader: UUID?
    /// The moment of that clip which a picture shows.
    var clipFrame = 0.0
    /// Turns the model while the clip plays.
    var turnsClip = false

    /// The clip that decides about time, or nil when everything is at rest.
    var clip: Clip? { leader.flatMap { clips[$0] } }

    // MARK: Shots

    /// A moment of the motion, seen after the model has turned.
    struct Shot {
        /// The frame of its clip that each object shows.
        var frames: [UUID: Double] = [:]
        var turn: Float = 0
    }

    /// The single shot of a picture. Everyone is where they are at this moment in Animate mode, too.
    var still: Shot {
        guard let clip else { return Shot() }
        let seconds = clipFrame / clip.rate
        return Shot(frames: Dictionary(uniqueKeysWithValues: clips.map { ($0.key, $0.key == leader ? clipFrame : $0.value.frame(after: seconds)) }))
    }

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

    /// Whole rounds of the clip, so that the end leads back to the start. When others move along, it takes as many until
    /// all of them are back at the start as well.
    private var rounds: Int {
        guard let clip else { return 1 }
        if turnsClip { return max(Int((Double(settings.turnSeconds) / clip.duration).rounded()), 1) }
        /// How much faster or slower somebody has to move to arrive in time.
        func strain(_ rounds: Int) -> Double {
            let length = Double(rounds) * clip.duration
            return clips.values.map { abs(Double(Self.rounds(of: $0, in: length)) * $0.duration / length - 1) }.max() ?? 0
        }
        // A GIF repeats by itself. A video should not be over before anyone has seen it.
        let least = settings.videoFormat == .gif ? 1 : max(Int((3 / clip.duration).rounded(.up)), 1)
        let choices = least...max(Int(Self.longestLoop / clip.duration), least)
        return choices.first { strain($0) < 0.06 } ?? choices.min { strain($0) < strain($1) }!
    }

    /// In seconds.
    private static let longestLoop = 10.0

    private static func rounds(of clip: Clip, in length: Double) -> Int { max(Int((length / clip.duration).rounded()), 1) }

    /// Where everyone is after some of the steps that whole rounds of the leading clip are divided into.
    private func frames(at step: Int, of count: Int, rounds: Int) -> [UUID: Double] {
        let length = Double(rounds) * (clip?.duration ?? 1)
        return clips.mapValues { Double(step * Self.rounds(of: $0, in: length) % count) / Double(count) * Double($0.frameCount) }
    }

    func shot(_ index: Int) -> Shot {
        let index = index % max(count, 1), share = Float(index) / Float(max(count, 1))
        switch kind {
        case .model, .picture: return still
        case .video:
            guard clip != nil else { return Shot(turn: share * 2 * .pi) }
            return Shot(frames: frames(at: index, of: count, rounds: rounds), turn: turnsClip ? share * 2 * .pi : 0)
        case .sprites:
            let column = index % spriteFrames, row = index / spriteFrames, turn = Float(row) / Float(settings.directions) * 2 * .pi
            return Shot(frames: spriteFrames > 1 ? frames(at: column, of: spriteFrames, rounds: 1) : still.frames, turn: turn)
        }
    }

    /// Whether everything turns in front of the camera.
    var isTurning: Bool {
        switch kind {
        case .model, .picture: false
        case .video: clip == nil || turnsClip
        case .sprites: true
        }
    }

    /// Moments that tell how much room everything needs. Every object goes through the whole of its own clip.
    var moments: [Project.ObjectPose] {
        let still = still, steps = kind == .picture || clips.isEmpty ? 1 : 12
        return (0..<steps).map { step in
            { object in
                guard let clip = clips[object.id] else { return { _ in .rest } }
                let frame = steps == 1 ? still.frames[object.id] ?? 0 : Double(step) / Double(steps) * Double(clip.frameCount)
                return { clip.pose(of: $0, at: frame) }
            }
        }
    }

    /// Puts everyone and the light where a shot needs them. The light stays with the camera.
    func apply(_ shot: Shot, to frame: inout SceneFrame) {
        if let bounds = frame.project.sceneBounds { frame.camera.turn(by: shot.turn, around: (bounds.min + bounds.max) / 2) }
        frame.isLit = settings.isLit || frame.night > 0
        frame.light = SceneLight(yaw: frame.camera.yaw + settings.sunYaw, pitch: settings.sunPitch, castsShadows: settings.hasShadow)
        for (object, moment) in shot.frames {
            guard let clip = clips[object] else { continue }
            let pose = { (target: TrackTarget) in clip.pose(of: target, at: moment) }
            if object == frame.project.activeObjectID { frame.apply(pose) } else { frame.objectPoses[object] = pose }
        }
    }

    // MARK: Sprites

    var spriteFrames: Int { clip == nil ? 1 : settings.spriteFrames }

    /// One row of frames for every direction, or a single row of directions.
    var spriteGrid: (columns: Int, rows: Int) { spriteFrames > 1 ? (spriteFrames, settings.directions) : (settings.directions, 1) }

    // MARK: Look

    /// Without light there is no night either.
    var isNight: Bool { settings.isLit && settings.isNight }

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
            isPixelated: settings.isPixelated, fadesShadows: background == .clear,
            // A GIF would turn the faint light around a lamp into single bright dots.
            hasHardEdges: background == .clear && kind == .video)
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
