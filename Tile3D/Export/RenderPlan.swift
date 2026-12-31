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
    /// Tiles that move, such as water. They always join in.
    var tiles = ShownTiles()
    /// Turns the model while the clip plays.
    var turnsClip = false
    /// Turns a model that stands still. Nothing else would happen in a video of it, so that has to be switched off.
    var turnsStill = true
    /// What stays sharp in a blurred picture. Nil for the middle of the model.
    var focus: PictureFocus?
    /// The picture for the background. Nil while it is on its way, and when nobody has chosen one.
    var backdrop: BackdropPicture?
    /// Whether a video shows how the project came to be, instead of what moves in it.
    var isTimelapse = false
    /// All images of that. Nil while they are on their way.
    var cut: TimelapseCut?

    /// The clip that decides about time, or nil when everything is at rest.
    var clip: Clip? { leader.flatMap { clips[$0] } }

    /// How lights get darker and brighter. That only counts at night, and for lights that somebody has put into the scene.
    var lights: Set<LightMotion> = []

    /// Whether anything moves besides the camera.
    var isMoving: Bool { clip != nil || !tiles.isEmpty || !lights.isEmpty }
    /// Seconds until whoever decides about time starts over. Without a clip, these are the slowest tiles, or the slowest lights.
    private var pace: Double { clip?.duration ?? tiles.shown.map(\.duration).max() ?? lights.map(\.duration).max() ?? 1 }
    /// Whether a video takes as long as somebody chose, because nothing in it has a length of its own.
    private var hasChosenLength: Bool { clip == nil && (tiles.isEmpty && lights.isEmpty || turnsClip) }
    /// Whether every shot looks the same.
    var isStill: Bool { !isMoving && !isTurning && !isTimelapse }

    // MARK: Shots

    /// A moment of the motion, seen after the model has turned.
    struct Shot {
        /// The frame of its clip that each object shows.
        var frames: [UUID: Double] = [:]
        /// The picture that every moving tile of a sheet shows.
        var pictures: [UUID: [Int]] = [:]
        var levels = LightLevels.full
        var turn: Float = 0
        /// The number of an image in the cut of a timelapse.
        var image: Int?
    }

    /// The single shot of a picture. Everyone is where they are at this moment in Animate mode, too.
    var still: Shot {
        guard let clip else { return Shot() }
        let seconds = clipFrame / clip.rate
        return Shot(
            frames: Dictionary(uniqueKeysWithValues: clips.map { ($0.key, $0.key == leader ? clipFrame : $0.value.frame(after: seconds)) }),
            pictures: tiles.pictures(at: seconds), levels: LightLevels { seconds / $0.duration })
    }

    /// How many shots there are before the first one comes again.
    var count: Int {
        switch kind {
        case .model, .sheets, .picture: 1
        case .video where isTimelapse: cut?.images.count ?? 1
        // A GIF shows its last picture for as long as people look at it.
        case .video: isStill && settings.videoFormat == .gif ? 1 : hasChosenLength ? Int(Double(settings.turnSeconds) * framesPerSecond) : round * rounds
        case .sprites: spriteFrames * settings.directions
        }
    }

    var framesPerSecond: Double {
        switch kind {
        case .model, .sheets, .picture: 1
        case .video:
            // Pixel art moves in fewer steps, the way it is drawn by hand. GIF files count in hundredths of a second.
            switch (settings.videoFormat, settings.isPixelated) {
            case (.mp4, false): 30
            case (.mp4, true): 15
            case (.gif, false): 25
            case (.gif, true): 100 / 7
            }
        case .sprites: spriteFrames > 1 ? Double(spriteFrames) / pace : 3
        }
    }

    /// Shots in one round of the clip.
    private var round: Int { max(Int((pace * framesPerSecond).rounded()), 1) }

    /// Whole rounds of the clip, so that the end leads back to the start. When others move along, it takes as many until
    /// all of them are back at the start as well.
    private var rounds: Int {
        let pace = pace
        if turnsClip { return max(Int((Double(settings.turnSeconds) / pace).rounded()), 1) }
        /// How much faster or slower somebody has to move to arrive in time. It shows less on water than on someone who walks.
        func strain(_ rounds: Int) -> Double {
            let length = Double(rounds) * pace
            func strain(_ duration: Double) -> Double { abs(Double(Self.rounds(of: duration, in: length)) * duration / length - 1) }
            let others = tiles.shown.map(\.duration) + lights.map(\.duration)
            return max(clips.values.map { strain($0.duration) }.max() ?? 0, (others.map(strain).max() ?? 0) / 2)
        }
        // A GIF repeats by itself. A video should not be over before anyone has seen it.
        let least = settings.videoFormat == .gif ? 1 : max(Int((3 / pace).rounded(.up)), 1)
        let choices = least...max(Int(Self.longestLoop / pace), least)
        return choices.first { strain($0) < 0.06 } ?? choices.min { strain($0) < strain($1) }!
    }

    /// In seconds.
    private static let longestLoop = 10.0

    private static func rounds(of duration: Double, in length: Double) -> Int { max(Int((length / duration).rounded()), 1) }

    /// Where everyone is after some of the steps that whole rounds of the leading clip are divided into.
    private func shot(at step: Int, of count: Int, rounds: Int, turn: Float) -> Shot {
        let length = hasChosenLength && kind == .video ? Double(settings.turnSeconds) : Double(rounds) * pace
        return Shot(
            frames: clips.mapValues { Double(step * Self.rounds(of: $0.duration, in: length) % count) / Double(count) * Double($0.frameCount) },
            pictures: tiles.pictures { $0.frame(atStep: step * Self.rounds(of: $0.duration, in: length) * $0.count / count) },
            levels: LightLevels { Double(step * Self.rounds(of: $0.duration, in: length) % count) / Double(count) }, turn: turn)
    }

    func shot(_ index: Int) -> Shot {
        let index = index % max(count, 1), share = Float(index) / Float(max(count, 1))
        switch kind {
        case .model, .sheets, .picture: return still
        case .video where isTimelapse: return Shot(image: cut == nil ? nil : index)
        case .video: return shot(at: index, of: count, rounds: rounds, turn: isTurning ? share * 2 * .pi : 0)
        case .sprites:
            let column = index % spriteFrames, row = index / spriteFrames, turn = Float(row) / Float(settings.directions) * 2 * .pi
            if spriteFrames > 1 { return shot(at: column, of: spriteFrames, rounds: 1, turn: turn) }
            var shot = still
            shot.turn = turn
            return shot
        }
    }

    /// Whether everything turns in front of the camera.
    var isTurning: Bool {
        switch kind {
        case .model, .sheets, .picture: false
        case .video where isTimelapse: settings.timelapse.camera == .turntable
        case .video: isMoving ? turnsClip : turnsStill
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
        if let cut, let image = shot.image {
            cut.aim(&frame.camera, at: image)
            frame.card = cut.images[image].card
            // The model grows all the time, so this goes by what the camera looks at, and by how far away that is.
            let middle = frame.camera.target
            if blur > 0 || fog > 0 { frame.depth = PictureDepth(blur: blur, fog: fog, fogColor: settings.fogColor, focus: focus ?? PictureFocus(place: middle), middle: middle, size: cut.size(at: image)) }
        } else if let bounds = frame.project.sceneBounds {
            let middle = (bounds.min + bounds.max) / 2
            frame.camera.turn(by: shot.turn, around: middle)
            if blur > 0 || fog > 0 { frame.depth = PictureDepth(blur: blur, fog: fog, fogColor: settings.fogColor, focus: focus ?? PictureFocus(place: middle), middle: middle, size: bounds.max - middle) }
        }
        frame.isLit = settings.isLit || frame.night > 0
        frame.lights = frame.project.lights.filter(\.isVisible)
        frame.light = SceneLight(yaw: frame.camera.yaw + settings.sunYaw, pitch: settings.sunPitch, castsShadows: settings.hasShadow)
        (frame.pictures, frame.levels) = (shot.pictures, shot.levels)
        for (object, moment) in shot.frames {
            guard let clip = clips[object] else { continue }
            let pose = { (target: TrackTarget) in clip.pose(of: target, at: moment) }
            if object == frame.project.activeObjectID { frame.apply(pose) } else { frame.objectPoses[object] = pose }
        }
    }

    // MARK: Sprites

    var spriteFrames: Int { isMoving ? settings.spriteFrames : 1 }

    /// One row of frames for every direction, or a single row of directions.
    var spriteGrid: (columns: Int, rows: Int) { spriteFrames > 1 ? (spriteFrames, settings.directions) : (settings.directions, 1) }

    // MARK: Look

    /// Without light there is no night either.
    var isNight: Bool { settings.isLit && settings.isNight }

    /// Whether anything can be out of focus or in the fog. Games put sprites together, and all of them have to look the same.
    private var hasDepth: Bool { kind == .picture || kind == .video }
    /// Pixel art is sharp, and has too few colors for anything to fade.
    var takesBlur: Bool { hasDepth && !settings.isPixelated }
    /// The pixels of a GIF are there or not, so nothing can fade into nothing.
    var takesFog: Bool { hasDepth && !settings.isPixelated && !(kind == .video && backgroundKind == .none) }
    var blur: Float { takesBlur ? settings.blur : 0 }
    var fog: Float { takesFog ? settings.fog : 0 }

    /// What fog looks like when nobody has chosen a color: the background where far parts are, in the upper part of the picture.
    var fogColor: RGBA {
        if let color = settings.fogColor { return color }
        switch backgroundKind {
        case .none: return .white
        case .color: return settings.plainColor
        case .gradient: return settings.topColor.mixed(with: settings.bottomColor, 0.35)
        case .picture: return backdrop?.color ?? settings.plainColor
        }
    }

    /// Only these make sense for what is being made. MP4 files cannot be see through, and sprites have to be.
    var backgroundKinds: [BackgroundKind] {
        switch kind {
        case .sprites: [.none]
        case .video where settings.videoFormat == .mp4: [.color, .gradient, .picture]
        default: BackgroundKind.allCases
        }
    }

    var backgroundKind: BackgroundKind { backgroundKinds.contains(settings.background) ? settings.background : backgroundKinds[0] }

    var style: PictureStyle {
        let background: PictureStyle.Background = switch backgroundKind {
        case .none: .clear
        case .color: .color(settings.plainColor)
        // Without a picture, there is what was there before.
        case .picture, .gradient:
            if backgroundKind == .picture, let backdrop {
                .picture(BackdropLayout(picture: backdrop, isTiled: settings.tilesBackdrop, share: settings.backdropSize, color: settings.plainColor))
            } else {
                .gradient(settings.topColor, settings.bottomColor)
            }
        }
        return PictureStyle(
            background: background, outline: settings.hasOutline ? .init(color: settings.outlineColor, width: settings.outlineWidth) : nil,
            isPixelated: settings.isPixelated, fadesShadows: background == .clear,
            // A GIF would turn the faint light around a lamp into single bright dots.
            hasHardEdges: background == .clear && kind == .video)
    }

    // MARK: Size

    /// Width divided by height.
    var aspect: CGFloat { settings.aspect(of: kind) }

    private var wantedSize: PixelSize {
        switch kind {
        case .model, .sheets, .picture: settings.shape.size(longSide: settings.pictureSide)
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
