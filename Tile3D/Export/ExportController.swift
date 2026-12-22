import Observation
import SwiftUI
import simd

enum ExportTab { case model, render }

/// A finished file on its way to the share sheet.
struct SharedFile: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    var title: String
    var thumbnail: UIImage?
}

/// Settings for exporting, and the canvas while they are being chosen.
@Observable
final class ExportController: CanvasController {
    private unowned let editor: Editor

    var kind = ExportKind.model {
        didSet {
            guard kind != oldValue else { return }
            startTime = .now
            if tab == .model { leaveFrame() } else if isFitted { fitPicture() }
        }
    }
    var tab: ExportTab { kind == .model ? .model : .render }

    var destination = ExportController.stored("export.destination", ModelDestination.blender) { didSet { store("export.destination", destination) } }
    private var modelSettings = ExportController.stored("export.models", [ModelDestination: ModelSettings]()) {
        didSet { store("export.models", modelSettings) }
    }
    /// What the chosen app gets. Changes are remembered for every app on its own.
    var model: ModelSettings {
        get { modelSettings[destination] ?? destination.settings }
        set { modelSettings[destination] = newValue == destination.settings ? nil : newValue }
    }

    var render = RenderSettings.saved {
        didSet {
            guard render != oldValue else { return }
            render.save()
        }
    }
    /// The clip that is shown, or nil for the model at rest.
    var clipID: UUID? { didSet { startTime = .now } }
    var clipFrame = 0.0
    /// Turns the model while a clip plays.
    var turnsClip = false

    /// The part of the canvas that ends up in the picture.
    private(set) var pictureArea = CGRect.zero
    private var canvasSize = CGSize.zero
    /// The space that the panel takes up at the top trailing corner.
    var panelSize = CGSize.zero

    enum Work: Equatable {
        case none
        /// The share that is done, if it is known.
        case running(Double?)
    }

    private(set) var work = Work.none
    var isWorking: Bool { task != nil }
    var sharedFile: SharedFile?
    var errorMessage: String?
    private var task: Task<Void, Never>?

    init(editor: Editor) { self.editor = editor }

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        frame.overlay = SceneOverlay()
        guard tab == .render else { return }
        apply(currentShot, to: &frame)
        guard pictureArea.width > 1 else { return }
        let output = output
        frame.picture = FramedPicture(
            area: pictureArea, style: style, pixelSize: render.isPixelated || kind == .sprites ? (output.size.width, output.size.height) : nil)
    }

    /// Starts with the pose that was last shown while animating.
    func prepare() {
        let animation = editor.animation!
        guard animation.clip?.id != lastClipID || animation.time != lastClipFrame else { return }
        (lastClipID, lastClipFrame) = (animation.clip?.id, animation.time)
        (clipID, clipFrame) = (lastClipID, lastClipFrame)
    }

    @ObservationIgnored private var lastClipID: UUID?
    @ObservationIgnored private var lastClipFrame = 0.0

    func finish() {
        cancel()
        if tab == .render { leaveFrame() }
    }

    // MARK: Framing

    /// The view while a picture is composed is separate from the one for modeling, and each waits for the other to end.
    @ObservationIgnored private var modelingCamera: OrbitCamera?
    @ObservationIgnored private var pictureCamera: OrbitCamera?
    @ObservationIgnored private var fittedCamera: OrbitCamera?
    @ObservationIgnored private var fitEnd = Date.distantPast

    /// Whether the size and place of the model are still the ones that were chosen automatically.
    var isFitted: Bool {
        let camera = editor.camera
        guard let fittedCamera, fitEnd < .now else { return fittedCamera != nil }
        return max(simd_distance(camera.target, fittedCamera.target), abs(camera.distance - fittedCamera.distance)) < camera.distance * 0.001
    }

    /// Called when the frame on the canvas gets a new place or shape.
    func place(_ area: CGRect, in size: CGSize) {
        guard area != pictureArea || size != canvasSize else { return }
        let isFirst = modelingCamera == nil, wasFitted = isFitted
        (pictureArea, canvasSize) = (area, size)
        if isFirst {
            modelingCamera = editor.camera
            if let pictureCamera {
                editor.withCameraAnimation { $0 = pictureCamera }
                return
            }
        }
        if isFirst || wasFitted { fitPicture() }
    }

    private func leaveFrame() {
        guard let camera = modelingCamera else { return }
        pictureCamera = editor.camera
        modelingCamera = nil
        pictureArea = .zero
        editor.withCameraAnimation { $0 = camera }
    }

    /// Puts the whole model in the middle of the picture, with room for everything it does.
    func fitPicture() {
        guard let bounds = editor.project.bounds, pictureArea.width > 1 else { return }
        let middle = (bounds.min + bounds.max) / 2, clip = clip
        let moments = clip.map { clip in kind == .picture ? [clipFrame] : (0..<8).map { Double($0) / 8 * Double(clip.frameCount) } } ?? [0]
        var points = editor.project.outerPoints(moments.map { moment in { clip?.pose(of: $0, at: moment) ?? .rest } })
        if kind != .picture { points = (0..<16).flatMap { step in points.map { middle + ($0 - middle).turned(by: Float(step) / 16 * 2 * .pi) } } }
        editor.withCameraAnimation { camera in
            camera.fit(points, into: pictureArea.insetBy(dx: pictureArea.width * 0.1, dy: pictureArea.height * 0.1), of: canvasSize)
            fittedCamera = camera
        }
        fitEnd = .now + 0.35
    }

    // MARK: Shots

    /// A moment of a clip, seen after the model has turned.
    private struct Shot {
        var frame: Double?
        var turn: Float = 0
    }

    /// A series of shots that begins again after the last one.
    private struct Motion {
        var count: Int
        var framesPerSecond: Double
        var shot: (Int) -> Shot
    }

    var clip: Clip? { editor.project.clipIndex(clipID).map { editor.project.clips[$0] } }
    var clips: [Clip] { editor.project.clips }
    var isEmpty: Bool { editor.project.isEmpty }

    private var motion: Motion? {
        switch kind {
        case .model, .picture: nil
        case .video: videoMotion
        case .sprites: spriteMotion
        }
    }

    private var videoMotion: Motion {
        // Pixel art moves in fewer steps, the way it is drawn by hand.
        let framesPerSecond: Double = switch (render.videoFormat, render.isPixelated) {
        case (.mp4, false): 30
        case (.mp4, true): 15
        case (.gif, false): 25
        case (.gif, true): 100 / 7
        }
        guard let clip else {
            let count = Int(Double(render.turnSeconds) * framesPerSecond)
            return Motion(count: count, framesPerSecond: framesPerSecond) { Shot(turn: Float($0) / Float(count) * 2 * .pi) }
        }
        // Whole rounds of the clip, so that the end leads back to the start.
        let round = max(Int((clip.duration * framesPerSecond).rounded()), 1), wanted = turnsClip ? Double(render.turnSeconds) : render.videoFormat == .mp4 ? 3 : 0
        let rounds = max(Int((wanted / clip.duration).rounded(turnsClip ? .toNearestOrAwayFromZero : .up)), 1), count = round * rounds, turnsClip = turnsClip
        return Motion(count: count, framesPerSecond: framesPerSecond) {
            Shot(frame: Double($0 % round) / Double(round) * Double(clip.frameCount), turn: turnsClip ? Float($0) / Float(count) * 2 * .pi : 0)
        }
    }

    /// One row of frames for every direction.
    private var spriteMotion: Motion {
        let frames = spriteFrames, directions = render.directions, clip = clip
        return Motion(count: frames * directions, framesPerSecond: clip.map { frames > 1 ? Double(frames) / $0.duration : 3 } ?? 3) { index in
            Shot(frame: clip.map { frames > 1 ? Double(index % frames) / Double(frames) * Double($0.frameCount) : self.clipFrame },
                 turn: Float(index / frames) / Float(directions) * 2 * .pi)
        }
    }

    var spriteFrames: Int { clip == nil ? 1 : render.spriteFrames }

    /// How the cells of a sprite sheet are arranged.
    var spriteGrid: (columns: Int, rows: Int) { spriteFrames > 1 ? (spriteFrames, render.directions) : (render.directions, 1) }

    private var currentShot: Shot {
        guard let motion else { return Shot(frame: clipFrame) }
        return motion.shot(step % max(motion.count, 1))
    }

    private func apply(_ shot: Shot, to frame: inout SceneFrame) {
        if let bounds = editor.project.bounds { frame.camera.turn(by: shot.turn, around: (bounds.min + bounds.max) / 2) }
        frame.isLit = render.isLit
        frame.light = SceneLight(yaw: frame.camera.yaw + render.sunYaw, pitch: render.sunPitch, castsShadows: render.hasShadow)
        if let clip, let moment = shot.frame { frame.apply { clip.pose(of: $0, at: moment) } }
    }

    // MARK: Playing

    @ObservationIgnored private var startTime = Date.now
    private var step = 0

    var isPlaying: Bool { motion != nil && !isWorking }
    var framesPerSecond: Double { motion?.framesPerSecond ?? 1 }

    func play(at time: Date) {
        guard let motion else { return }
        let next = Int(max(time.timeIntervalSince(startTime), 0) * motion.framesPerSecond) % max(motion.count, 1)
        if next != step { step = next }
    }

    // MARK: Look

    /// Only these make sense for what is being made. MP4 files cannot be see through, and sprites have to be.
    var backgroundKinds: [BackgroundKind] {
        switch kind {
        case .sprites: [.none]
        case .video where render.videoFormat == .mp4: [.color, .gradient]
        default: BackgroundKind.allCases
        }
    }

    var backgroundKind: BackgroundKind {
        get { backgroundKinds.contains(render.background) ? render.background : backgroundKinds[0] }
        set { render.background = newValue }
    }

    private var style: PictureStyle {
        let background: PictureStyle.Background = switch backgroundKind {
        case .none: .clear
        case .color: .color(render.plainColor)
        case .gradient: .gradient(render.topColor, render.bottomColor)
        }
        return PictureStyle(
            background: background, outline: render.hasOutline ? .init(color: render.outlineColor, width: render.outlineWidth) : nil,
            isPixelated: render.isPixelated, fadesShadows: background == .clear)
    }

    /// The size that is drawn, and how much every hard pixel is enlarged afterwards.
    private var output: (size: PixelSize, scale: Int) {
        let full: PixelSize = switch kind {
        case .model, .picture: render.shape.size(longSide: render.pictureSide)
        case .video: render.videoFormat == .mp4 ? render.shape.size(shortSide: render.videoSide) : render.shape.size(longSide: render.gifSide)
        case .sprites: PixelSize(width: render.spriteSide, height: render.spriteSide)
        }
        guard render.isPixelated, kind != .sprites else { return (full, 1) }
        return (render.shape.size(longSide: render.pixelCount), max(max(full.width, full.height) / render.pixelCount, 1))
    }

    /// The size of the finished file.
    var outputSize: PixelSize {
        let (size, scale) = output
        guard kind == .sprites else { return PixelSize(width: size.width * scale, height: size.height * scale) }
        return PixelSize(width: size.width * spriteGrid.columns, height: size.height * spriteGrid.rows)
    }

    var pictureAspect: CGFloat { kind == .sprites ? 1 : render.shape.aspect }

    // MARK: Files

    /// Writes a file without holding up the interface, and shows the share sheet when it is ready.
    func start(named name: String) {
        guard task == nil else { return }
        task = Task {
            defer { (task, work) = (nil, .none) }
            let patience = Task {
                try await Task.sleep(for: .milliseconds(250))
                if work == .none { work = .running(nil) }
            }
            defer { patience.cancel() }
            do {
                let url = try await write(named: name)
                try Task.checkCancellation()
                let thumbnail = kind == .model ? Renderer.thumbnail(of: editor.project, size: 256).map { UIImage(cgImage: $0.cgImage) } : nil
                sharedFile = SharedFile(url: url, title: name, thumbnail: thumbnail)
            } catch where error is CancellationError || Task.isCancelled {
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    private func write(named name: String) async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Export")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = name.replacing("/", with: "-")
        switch kind {
        case .model:
            let url = folder.appending(path: "\(name).\(model.format.rawValue)")
            try await Self.writeModel(editor.project, name: name, model, to: url)
            return url
        case .picture:
            let url = folder.appending(path: "\(name).png")
            try await Self.write(Renderer.pngData(from: draw(currentShot, scale: output.scale)), to: url)
            return url
        case .video:
            let url = folder.appending(path: "\(name).\(render.videoFormat.rawValue)")
            switch render.videoFormat {
            case .mp4: try await writeVideo(to: url)
            case .gif: try await writeGIF(to: url)
            }
            return url
        case .sprites:
            let grid = spriteGrid, url = folder.appending(path: "\(name) \(grid.columns)x\(grid.rows).png")
            try await writeSprites(to: url)
            return url
        }
    }

    @concurrent private nonisolated static func writeModel(_ project: Project, name: String, _ settings: ModelSettings, to url: URL) async throws {
        let data = switch settings.format {
        case .glb: try GLBExporter.data(for: project, name: name, options: settings.options)
        case .fbx: try FBXExporter.data(for: project, name: name, options: settings.options)
        }
        try data.write(to: url, options: .atomic)
    }

    @concurrent private nonisolated static func write(_ data: Data, to url: URL) async throws { try data.write(to: url, options: .atomic) }

    /// Draws exactly what the frame on the canvas shows.
    private func draw(_ shot: Shot, scale: Int = 1) async throws -> any MTLTexture {
        try Task.checkCancellation()
        var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        apply(shot, to: &frame)
        frame.window = SceneWindow(area: pictureArea, in: canvasSize)
        let size = output.size
        guard let renderer = Renderer.pictures else { throw CocoaError(.fileWriteUnknown) }
        return try await renderer.texture(of: frame, style: style, width: size.width, height: size.height, scale: scale)
    }

    private func writeVideo(to url: URL) async throws {
        guard let motion else { return }
        let rate = Int(motion.framesPerSecond)
        let writer = try VideoWriter(url: url, size: outputSize, framesPerSecond: rate)
        do {
            for index in 0..<motion.count {
                try await writer.append(draw(motion.shot(index), scale: output.scale))
                work = .running(Double(index + 1) / Double(motion.count))
            }
            try await writer.finish()
        } catch {
            await writer.cancel()
            throw error
        }
    }

    private func writeGIF(to url: URL) async throws {
        guard let motion else { return }
        // A first look at some of the frames finds the colors for all of them.
        let looks = min(motion.count, 12), total = Double(looks + motion.count)
        var samples: [PixelImage] = []
        for look in 0..<looks {
            samples.append(await Self.image(from: try await draw(motion.shot(look * motion.count / looks))))
            work = .running(Double(look + 1) / total)
        }
        let animation = await GIFAnimation(size: output.size, scale: output.scale, samples: samples, hasClearPixels: backgroundKind == .none)
        for index in 0..<motion.count {
            await animation.add(try await draw(motion.shot(index)), hundredths: Int((100 / motion.framesPerSecond).rounded()))
            work = .running(Double(looks + index + 1) / total)
        }
        try await Self.write(animation.finish(), to: url)
    }

    private func writeSprites(to url: URL) async throws {
        guard let motion else { return }
        let grid = spriteGrid, side = render.spriteSide
        var sheet = PixelImage(width: grid.columns * side, height: grid.rows * side)
        for index in 0..<motion.count {
            let sprite = await Self.image(from: try await draw(motion.shot(index)))
            sheet.place(sprite, x: index % grid.columns * side, y: index / grid.columns * side)
            work = .running(Double(index + 1) / Double(motion.count))
        }
        try await Self.write(Self.pngData(sheet), to: url)
    }

    @concurrent private nonisolated static func image(from texture: sending any MTLTexture) async -> PixelImage { Renderer.image(from: texture) }
    @concurrent private nonisolated static func pngData(_ image: PixelImage) async -> Data { image.pngData }

    // MARK: Storage

    private static func stored<Value: Decodable>(_ key: String, _ standard: Value) -> Value {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? standard
    }

    private func store(_ key: String, _ value: some Encodable) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
}

/// Collects the frames of a GIF away from the interface.
private actor GIFAnimation {
    private var writer: GIFWriter

    init(size: PixelSize, scale: Int, samples: [PixelImage], hasClearPixels: Bool) async {
        writer = GIFWriter(size: size, scale: scale, palette: GIFPalette(samples: samples), hasClearPixels: hasClearPixels)
    }

    func add(_ picture: sending any MTLTexture, hundredths: Int) { writer.add(Renderer.image(from: picture), hundredths: hundredths) }

    func finish() -> Data { writer.finish() }
}

private extension PixelImage {
    nonisolated mutating func place(_ image: PixelImage, x: Int, y: Int) {
        let width = width
        edit { pixels in
            for row in 0..<image.height {
                pixels.replaceSubrange((y + row) * width + x..<(y + row) * width + x + image.width, with: image.pixels[row * image.width..<(row + 1) * image.width])
            }
        }
    }
}
