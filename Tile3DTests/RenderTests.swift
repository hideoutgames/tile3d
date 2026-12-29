import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import simd
import SwiftUI
import Testing
@testable import Tile3D

struct GIFTests {
    private func frames(_ data: Data) throws -> [PixelImage] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            var pixels = [RGBA](repeating: .clear, count: image.width * image.height)
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(
                    data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return PixelImage(width: image.width, height: image.height, pixels: pixels)
        }
    }

    private func encode(_ images: [PixelImage], scale: Int = 1, hasClearPixels: Bool = false) -> Data {
        let size = PixelSize(width: images[0].width, height: images[0].height)
        var writer = GIFWriter(size: size, scale: scale, palette: GIFPalette(samples: images), hasClearPixels: hasClearPixels)
        for image in images { writer.add(image, hundredths: 7) }
        return writer.finish()
    }

    /// Enough noise to fill the table of codes several times.
    private func noise(width: Int, height: Int, colors: Int, seed: UInt64) -> PixelImage {
        var state = seed
        var image = PixelImage(width: width, height: height)
        image.edit { pixels in
            for index in pixels.indices {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let value = Int(state >> 33) % colors
                pixels[index] = RGBA(r: UInt8(value * 97 & 0xFF), g: UInt8(value * 31 & 0xFF), b: UInt8(value), a: 255)
            }
        }
        return image
    }

    @Test(arguments: [1, 2, 3, 4, 5, 16, 17, 200, 255]) func fewColorsStayExact(colors: Int) throws {
        let images = (1...3).map { noise(width: 131, height: 97, colors: colors, seed: UInt64($0)) }
        let result = try frames(encode(images))
        #expect(result.count == 3)
        for (image, decoded) in zip(images, result) { #expect(image.pixels == decoded.pixels) }
    }

    @Test func everyFrameHasItsTime() throws {
        let source = try #require(CGImageSourceCreateWithData(encode([noise(width: 8, height: 8, colors: 4, seed: 1)]) as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let gif = try #require(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        #expect(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double == 0.07)
    }

    @Test func hardPixelsGrow() throws {
        let image = noise(width: 9, height: 7, colors: 12, seed: 5)
        let result = try frames(encode([image, noise(width: 9, height: 7, colors: 12, seed: 6)], scale: 5))
        #expect(result[0].width == 45 && result[0].height == 35)
        for y in 0..<35 { for x in 0..<45 { #expect(result[0][x, y] == image[x / 5, y / 5]) } }
    }

    @Test func clearPixelsStayClear() throws {
        var first = PixelImage(width: 20, height: 20), second = first
        for x in 2..<8 { first[x, 10] = RGBA(r: 200, g: 20, b: 20, a: 255) }
        for x in 9..<15 { second[x, 10] = RGBA(r: 20, g: 20, b: 200, a: 255) }
        let result = try frames(encode([first, second], hasClearPixels: true))
        #expect(result[0].pixels == first.pixels)
        #expect(result[1].pixels == second.pixels)
    }

    @Test func manyColorsStayClose() throws {
        var image = PixelImage(width: 256, height: 128)
        for y in 0..<128 { for x in 0..<256 { image[x, y] = RGBA(r: UInt8(x), g: UInt8(y * 2), b: UInt8((x + y) / 3), a: 255) } }
        let result = try frames(encode([image]))[0]
        let errors = zip(image.pixels, result.pixels).map { abs(Int($0.r) - Int($1.r)) + abs(Int($0.g) - Int($1.g)) + abs(Int($0.b) - Int($1.b)) }
        #expect(errors.reduce(0, +) / errors.count < 30)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RenderTests {
    private let size = CGSize(width: 1000, height: 700)
    private let area = CGRect(x: 40, y: 90, width: 560, height: 560)

    private func makeEditor(_ project: Project) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .export
        editor.export.render = RenderSettings()
        return editor
    }

    private func export(_ editor: Editor, _ kind: ExportKind) async throws -> URL {
        let export = editor.export!
        export.kind = kind
        export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        export.start(named: "Test")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(export.editor.problem == nil)
        return try #require(export.sharedFile).url
    }

    /// Every pixel of a sheet comes back out of its file, with all of its layers, and sheets with the same name do not replace each other.
    @Test func sheetsArePictures() async throws {
        var project = Look.cube(), second = Sheet(name: "Tiles/A", image: PixelImage(width: 32, height: 16), tileSize: 16)
        second.layers.append(PixelLayer(name: "", image: PixelImage(width: 32, height: 16)))
        for x in 0..<20 { second.layers[0].image[x, 3] = RGBA(r: 200, g: UInt8(x * 9), b: 40, a: 255) }
        for x in 10..<32 { second.layers[1].image[x, 3] = RGBA(r: 20, g: 90, b: 250, a: 255) }
        second.layers[1].opacity = 0.5
        project.sheets += [second, Sheet(name: "Tiles/A", image: PixelImage(width: 8, height: 8), tileSize: 8)]
        let editor = makeEditor(project), export = editor.export!
        _ = try await self.export(editor, .sheets)
        let urls = try #require(export.sharedFile).urls
        #expect(urls.map(\.lastPathComponent) == ["\(project.sheets[0].name).png", "Tiles-A.png", "Tiles-A 2.png"])
        for (url, sheet) in zip(urls, project.sheets) {
            let image = try #require(PixelImage(data: Data(contentsOf: url)))
            #expect(image.width == sheet.width && image.height == sheet.height && image.pixels == sheet.composite.pixels)
        }
        // The canvas goes on showing the model, and what somebody leaves out stays here.
        #expect(export.tab == .model && !export.isEmpty && export.exportedSheets.count == 3)
        export.toggle(project.sheets[0])
        export.toggle(project.sheets[2])
        let only = try await self.export(editor, .sheets)
        #expect(only.lastPathComponent == "Tiles-A.png" && export.sharedFile?.urls.count == 1 && export.sharedFile?.title == "Tiles-A")
        export.toggle(project.sheets[1])
        #expect(export.isEmpty)
        // A project without anything in its scene still has its sheets.
        let empty = makeEditor(.starter())
        empty.export.kind = .sheets
        #expect(!empty.export.isEmpty && empty.export.exportedSheets.count == 1)
    }

    private func moving() -> Project {
        var project = Look.cube()
        var clip = Clip(name: "Slide", frameCount: 12)
        let layer = project.layers[0].id
        clip.updateTrack(.layer(layer)) {
            $0.setKey(Keyframe(frame: 0, pose: Pose(translation: SIMD3(-1, 0, 0)), easing: .linear))
            $0.setKey(Keyframe(frame: 12, pose: Pose(translation: SIMD3(1, 0, 0)), easing: .linear))
        }
        project.clips = [clip]
        return project
    }

    @Test func pictureHasTheChosenSize() async throws {
        let editor = makeEditor(Look.cube())
        editor.export.render.pictureSide = 1024
        editor.export.render.background = .none
        editor.export.render.shape = .landscape
        let image = try #require(PixelImage(data: Data(contentsOf: try await export(editor, .picture))))
        #expect(image.width == 1024 && image.height == 768)
        #expect(image[2, 2] == .clear)
        #expect(image[512, 384].a == 255)
    }

    /// The frame on the canvas has to look like the file, with a pattern where the file is empty.
    @Test(arguments: ["gradient", "color", "none", "outline", "low sun", "pixels", "flat", "night", "clear night", "pixels at night", "blur", "fog", "blur and fog at night", "picture", "tiles"]) func canvasShowsWhatIsSaved(look: String) async throws {
        var project = moving()
        if look.contains("night") { project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8))) }
        let editor = makeEditor(project), export = editor.export!, colors = Look.colors()
        export.clipID = editor.project.clips[0].id
        export.clipFrame = 4
        export.render.pictureSide = 1024
        switch look {
        case "color": (export.render.background, export.render.plainColor) = (.color, RGBA(r: 255, g: 200, b: 90, a: 255))
        case "none": export.render.background = .none
        case "outline": (export.render.background, export.render.hasOutline) = (.none, true)
        case "low sun": (export.render.sunYaw, export.render.sunPitch) = (1.8, 0.4)
        case "pixels": (export.render.isPixelated, export.render.hasOutline) = (true, true)
        case "flat": export.render.isLit = false
        case "night": export.render.isNight = true
        case "clear night": (export.render.isNight, export.render.background) = (true, .none)
        case "pixels at night": (export.render.isNight, export.render.isPixelated) = (true, true)
        case "blur": export.render.blur = 1
        case "fog": (export.render.fog, export.render.fogColor) = (0.8, RGBA(r: 250, g: 220, b: 180, a: 255))
        case "blur and fog at night": (export.render.isNight, export.render.blur, export.render.fog, export.render.hasOutline) = (true, 0.6, 0.6, true)
        default: break
        }
        defer { if let backdrop = export.render.backdrop { Backdrops.shared.remove(backdrop) } }
        if ["picture", "tiles"].contains(look) {
            var drawing = PixelImage(width: 24, height: 16)
            for y in 0..<16 { for x in 0..<24 { drawing[x, y] = RGBA(r: UInt8(x * 10), g: UInt8(y * 15), b: 90, a: 255) } }
            await export.addBackdrop(drawing.pngData)
            (export.render.background, export.render.tilesBackdrop, export.render.fog) = (.picture, look == "tiles", 0.6)
        }
        let area = CGRect(x: 40, y: 90, width: 512, height: 512)
        export.kind = .picture
        export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        let canvas = try Look.canvas(editor.sceneFrame(camera: editor.camera, colors: colors, size: size, isPreview: false), width: 1000, height: 700, scale: 2)
        let shown = canvas.cropped(to: PixelRect(x: 80, y: 180, width: 1024, height: 1024))
        export.start(named: "Test")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        let file = try #require(export.sharedFile).url, saved = try #require(PixelImage(data: Data(contentsOf: file)))
        #expect(saved.width == 1024 && saved.height == 1024)

        func byte(_ color: SIMD4<Float>) -> RGBA { RGBA(r: UInt8(color.x * 255), g: UInt8(color.y * 255), b: UInt8(color.z * 255), a: 255) }
        let shownColors = colors.at(night: look.contains("night") ? 1 : 0), empty = [byte(shownColors.empty.0), byte(shownColors.empty.1)]
        var different = 0
        for y in 0..<1024 {
            for x in 0..<1024 {
                let expected = saved[x, y].over(empty[(x / 24 + y / 24) & 1]), color = shown[x, y]
                let distance = max(abs(Int(expected.r) - Int(color.r)), abs(Int(expected.g) - Int(color.g)), abs(Int(expected.b) - Int(color.b)))
                if distance > 10 { different += 1 }
            }
        }
        // Only the edges differ a little, because the file has more samples there.
        #expect(different < 1024 * 1024 / 200)
    }

    @Test func turnedModelsStayInTheFrame() async throws {
        var project = Look.castle()
        project.objects[0].layers[0].mesh.setFace(
            [SIMD3(3, 0, 1), SIMD3(14, 0, 1), SIMD3(14, 0, 0), SIMD3(3, 0, 0)], uv: Look.tile(1, 1, size: 18), sheet: project.sheets[0].id)
        let editor = makeEditor(project), export = editor.export!, points = project.outerPoints([{ _ in .rest }])
        // Looks along the long side first.
        editor.remember(PictureCamera(target: .zero, yaw: 1.5, pitch: 0.5, distance: 5))
        export.kind = .picture
        export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        func missing() -> CGFloat {
            let places = points.compactMap { editor.camera.project($0, in: size) }
            return places.map { max(area.minX - $0.x, $0.x - area.maxX, area.minY - $0.y, $0.y - area.maxY) }.max() ?? 0
        }
        #expect(missing() < 0)
        editor.camera.yaw = 0.1
        #expect(missing() > 0)
        // Nothing moves on its own as long as a finger rests on the canvas.
        editor.canvasFingers = 1
        let waiting = Task { await export.keepFitted() }
        try await Task.sleep(for: .milliseconds(500))
        #expect(missing() > 0)
        editor.canvasFingers = 0
        await waiting.value
        try await Task.sleep(for: .milliseconds(450))
        #expect(missing() < 0 && export.isFitted)

        // Someone who zooms wants to see a part.
        editor.camera.zoom(by: 3)
        let camera = editor.camera
        editor.camera.yaw += 1
        await export.keepFitted()
        try await Task.sleep(for: .milliseconds(450))
        #expect(editor.camera.distance == camera.distance && !export.isFitted)
    }

    /// The view on the canvas has to notice when the camera has turned.
    @Test func theFrameFollowsATurn() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let editor = makeEditor(Look.castle()), export = editor.export!, window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        editor.mode = .export
        export.kind = .picture
        window.rootViewController = UIHostingController(rootView: PictureFrame(export: export))
        window.isHidden = false
        try await Task.sleep(for: .milliseconds(700))
        #expect(export.pictureArea.width > 100 && export.isFitted)
        let before = editor.camera
        for _ in 0..<10 {
            editor.camera.yaw += 0.08
            try await Task.sleep(for: .milliseconds(16))
        }
        try await Task.sleep(for: .milliseconds(900))
        #expect(editor.camera.target != before.target)
    }

    /// Everybody in the scene is in the picture and moves along.
    @Test func sceneMovesTogether() async throws {
        var project = moving()
        var friend = project.objects[0].copied(named: "Friend")
        friend.transform(by: simd_float4x4(translation: SIMD3(6, 0, 0)))
        project.objects.append(friend)
        // The object in hand does not move on its own.
        project.objects.append(.empty(named: "Nothing"))
        project.activeObjectID = project.objects[2].id
        let editor = makeEditor(project), export = editor.export!
        export.kind = .picture
        #expect(export.clips.count == 1)
        export.choose(clip: project.objects[0].clips[0].id)
        export.playsClip = false
        export.clipFrame = 3
        #expect(Set(export.plan.clips.keys) == [project.objects[0].id, friend.id])
        export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        let frame = editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: size, isPreview: false)
        for body in frame.bodies.prefix(2) {
            let object = try #require(frame.project.objects.first { $0.id == body.object }), bounds = try #require(object.bounds)
            let move = try #require(body.moves.values.first)
            #expect(abs(move.columns.3.x + 0.5) < 1e-4)
            let place = try #require(editor.camera.project(move.transform(point: (bounds.min + bounds.max) / 2), in: size))
            #expect(area.contains(place))
        }

        // Alone, only one of them is left.
        export.subject = .object(friend.id)
        #expect(Array(export.plan.clips.keys) == [friend.id] && export.project.objects.count == 1)
    }

    @Test func playingMovesTheMoment() {
        let editor = makeEditor(moving()), export = editor.export!
        export.kind = .picture
        export.choose(clip: editor.project.clips[0].id)
        #expect(export.isPlaying)
        export.play(at: .now + 0.5)
        #expect(abs(export.clipFrame - 6) < 0.2)
        export.playsClip = false
        #expect(!export.isPlaying)
        export.choose(clip: nil)
        #expect(!export.isPlaying && export.clipFrame == 0)
    }

    @Test func pixelArtHasHardPixels() async throws {
        let editor = makeEditor(Look.cube())
        editor.export.render.pictureSide = 1024
        editor.export.render.isPixelated = true
        editor.export.render.pixelCount = 64
        editor.export.render.hasOutline = true
        editor.export.render.hasShadow = false
        editor.export.render.background = .none
        let image = try #require(PixelImage(data: Data(contentsOf: try await export(editor, .picture))))
        #expect(image.width == 1024 && image.height == 1024)
        for y in stride(from: 0, to: 1024, by: 16) {
            for x in stride(from: 0, to: 1024, by: 16) {
                let color = image[x, y]
                #expect(color.a == 0 || color.a == 255)
                #expect(image[x + 15, y + 15] == color)
            }
        }
        #expect(image.pixels.contains(editor.export.render.outlineColor))
    }

    @Test func spriteSheetHasACellForEveryFrame() async throws {
        let editor = makeEditor(moving())
        editor.export.clipID = editor.project.clips[0].id
        editor.export.render.directions = 4
        editor.export.render.spriteFrames = 6
        editor.export.render.spriteSide = 32
        let url = try await export(editor, .sprites)
        #expect(url.lastPathComponent == "Test 6x4.png")
        let image = try #require(PixelImage(data: Data(contentsOf: url)))
        #expect(image.width == 192 && image.height == 128)
        var cells: Set<[RGBA]> = []
        for row in 0..<4 {
            for column in 0..<6 {
                let cell = image.cropped(to: PixelRect(x: column * 32, y: row * 32, width: 32, height: 32))
                #expect(cell.pixels.contains { $0.a == 255 })
                cells.insert(cell.pixels)
            }
        }
        // Some look the same, because a cube does from many sides.
        #expect(cells.count > 12)
    }

    @Test func gifOfATurnRepeats() async throws {
        let editor = makeEditor(Look.cube())
        editor.export.render.videoFormat = .gif
        editor.export.render.gifSide = 240
        editor.export.render.turnSeconds = 2
        let data = try Data(contentsOf: try await export(editor, .video))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 50)
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 240)
    }

    /// Without the turntable, a model that has no animation stands still for as long as somebody chose.
    @Test func theTurntableCanBeSwitchedOff() async throws {
        let editor = makeEditor(Look.cube()), export = editor.export!
        export.kind = .video
        (export.render.videoFormat, export.render.videoSide, export.render.turnSeconds) = (.mp4, 720, 2)
        #expect(export.isTurning && export.plan.count == 60 && export.plan.shot(15).turn > 1)
        export.isTurning = false
        #expect(!export.isTurning && export.plan.isStill && export.plan.count == 60 && (0..<60).allSatisfy { export.plan.shot($0).turn == 0 })
        let asset = AVURLAsset(url: try await self.export(editor, .video))
        #expect(try await asset.load(.duration).seconds == 2)
        // A GIF of it only needs one picture.
        export.render.videoFormat = .gif
        #expect(export.plan.count == 1)
        export.isTurning = true
        #expect(export.plan.count == 50)
    }

    @Test func videoKeepsColorsAndLength() async throws {
        let editor = makeEditor(Look.cube())
        editor.export.render.videoSide = 720
        editor.export.render.turnSeconds = 2
        editor.export.render.background = .color
        editor.export.render.plainColor = RGBA(r: 90, g: 160, b: 220, a: 255)
        let asset = AVURLAsset(url: try await export(editor, .video))
        #expect(try await asset.load(.duration).seconds == 2)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 720, height: 720))
        let picture = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
        let image = PixelImage(picture), corner = image[20, 20]
        #expect(abs(Int(corner.r) - 90) < 6 && abs(Int(corner.g) - 160) < 6 && abs(Int(corner.b) - 220) < 6)
    }

    /// Whoever slows an animation down or speeds it up in Animate mode gets that in the file.
    @Test(arguments: [VideoFormat.gif, .mp4], [0.5, 1, 2]) func filmsPlayAtTheSpeedOfAnimateMode(format: VideoFormat, speed: Double) async throws {
        let editor = makeEditor(moving()), clip = editor.project.clips[0]
        editor.mode = .animate
        editor.animation.clipID = clip.id
        editor.animation.setSpeed(speed)
        editor.mode = .export
        editor.export.choose(clip: clip.id)
        (editor.export.render.videoFormat, editor.export.render.gifSide, editor.export.render.videoSide) = (format, 240, 720)
        let url = try await export(editor, .video), round = Double(clip.frameCount) / Double(clip.framesPerSecond) / speed
        var seconds = 0.0
        if format == .mp4 {
            seconds = try await AVURLAsset(url: url).load(.duration).seconds
        } else {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            for index in 0..<CGImageSourceGetCount(source) {
                let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]), gif = try #require(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
                seconds += try #require(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            }
        }
        // A GIF is one round, because it repeats by itself. A video goes on for at least three seconds.
        let rounds = format == .gif ? 1 : max((3 / round).rounded(.up), 1)
        #expect(abs(seconds - round * rounds) < 0.06, "\(seconds) s instead of \(rounds) times \(round) s")
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        let editor = makeEditor(Look.cube()), export = editor.export!
        export.kind = .video
        export.render.turnSeconds = 12
        export.place(area, in: size)
        export.start(named: "Test")
        try await Task.sleep(for: .milliseconds(100))
        #expect(export.isWorking)
        export.cancel()
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(export.sharedFile == nil && export.editor.problem == nil && export.work == .none)
    }

    /// Somebody goes on working while a video is made. It is the one that was asked for, and it waits in Export.
    @Test func aVideoGoesOnInOtherModes() async throws {
        let editor = makeEditor(Look.cube()), export = editor.export!
        export.kind = .video
        (export.render.turnSeconds, export.render.videoSide) = (2, 480)
        export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        export.start(named: "Test")
        try await Task.sleep(for: .milliseconds(60))
        editor.mode = .model
        #expect(export.isWorking && export.pictureArea == .zero)
        editor.changeMesh { $0 = Mesh() }
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(editor.notice.map { String(localized: $0.text) } == "Ready to share in Export" && editor.problem == nil)
        let asset = AVURLAsset(url: try #require(export.sharedFile).url)
        #expect(try await asset.load(.duration).seconds == 2)
        let image = PixelImage(try await AVAssetImageGenerator(asset: asset).image(at: .zero).image)
        #expect(Set(image.pixels.map { [$0.r / 32, $0.g / 32, $0.b / 32] }).count > 4)

        // Where the panel shows it, there is no need for a note.
        (export.sharedFile, editor.notice, editor.mode) = (nil, nil, .export)
        editor.undo()
        editor.notice = nil
        _ = try await self.export(editor, .picture)
        #expect(editor.notice == nil)
    }

    /// When the project closes, nobody is left to share a video.
    @Test func closingEndsAnExport() async throws {
        let editor = makeEditor(Look.cube()), export = editor.export!
        export.kind = .video
        export.render.turnSeconds = 12
        export.place(area, in: size)
        export.start(named: "Test")
        try await Task.sleep(for: .milliseconds(60))
        #expect(export.isWorking)
        export.leave()
        #expect(!export.isWorking && export.sharedFile == nil)
    }

    @Test func modelsGoOutInTheFormatOfTheirApp() async throws {
        let editor = makeEditor(Look.cube())
        for destination in ModelDestination.allCases {
            editor.export.destination = destination
            editor.export.sharedFile = nil
            editor.export.start(named: "Test")
            while editor.export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
            let url = try #require(editor.export.sharedFile).url
            #expect(url.pathExtension == destination.settings.format.rawValue)
            #expect(try Data(contentsOf: url).count > 1000)
        }
    }

    @Test func pictureHasItsOwnView() async throws {
        let editor = makeEditor(Look.castle()), before = editor.camera
        editor.export.kind = .picture
        editor.export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        #expect(editor.export.isFitted)
        // Somebody turns the model and comes closer.
        editor.camera.yaw += 1
        editor.camera.distance *= 0.8
        let composed = editor.camera
        editor.export.kind = .model
        try await Task.sleep(for: .milliseconds(450))
        #expect(editor.camera == before)
        editor.export.kind = .picture
        editor.export.place(area, in: size)
        try await Task.sleep(for: .milliseconds(450))
        #expect(!editor.export.isFitted && PictureCamera(editor.camera, area: area, in: size).isClose(to: PictureCamera(composed, area: area, in: size)))
    }

    @Test(arguments: SpriteView.allCases) func spriteViewsAreFound(view: SpriteView) async throws {
        let editor = makeEditor(Look.castle())
        editor.export.kind = .sprites
        editor.export.place(area, in: size)
        #expect(editor.export.spriteView == nil)
        editor.export.spriteView = view
        try await Task.sleep(for: .milliseconds(450))
        #expect(editor.export.spriteView == view)
        #expect(editor.export.isFitted)
    }

    @Test(arguments: [false, true], [false, true]) func fittingFillsTheFrame(isOrthographic: Bool, composes: Bool) {
        for (low, high) in [(SIMD3<Float>(-4, 0, -1), SIMD3<Float>(4, 1, 1)), (SIMD3(2, 0, 2), SIMD3(3, 9, 3)), (SIMD3(0, 0, 0), SIMD3(0.2, 0.2, 0.2))] {
            var camera = OrbitCamera()
            camera.isOrthographic = isOrthographic
            let points = Bounds(low: low, high: high).corners
            if composes { camera.compose(points, around: (low + high) / 2, in: area, of: size) } else { camera.fit(points, around: (low + high) / 2, into: area, of: size) }
            let places = points.compactMap { camera.project($0, in: size) }
            let left = places.map(\.x).min()!, right = places.map(\.x).max()!, top = places.map(\.y).min()!, bottom = places.map(\.y).max()!
            #expect(left > area.minX - 2 && right < area.maxX + 2 && top > area.minY - 2 && bottom < area.maxY + 2)
            #expect(max((right - left) / area.width, (bottom - top) / area.height) > 0.98)
            // Taps still find what they touch.
            let ray = camera.ray(through: places[0], in: size)
            #expect(simd_length(cross(points[0] - ray.origin, ray.direction)) < 0.01 * simd_distance(low, high))
        }
    }

    /// Whatever is in the middle of the frame stays there while someone zooms or orbits.
    @Test func framesStayCentered() throws {
        var camera = OrbitCamera()
        camera.compose(Bounds(low: SIMD3(-4, 0, -1), high: SIMD3(1, 3, 1)).corners, around: SIMD3(-1.5, 1.5, 0), in: area, of: size)
        for change in [{ $0.zoom(by: 2) }, { $0.orbit(by: CGPoint(x: 90, y: 20)) }] as [(inout OrbitCamera) -> Void] {
            change(&camera)
            let middle = try #require(camera.project(camera.target, in: size))
            #expect(abs(middle.x - area.midX) < 0.5 && abs(middle.y - area.midY) < 0.5)
        }
    }

    @Test func turningKeepsTheModelInPlace() {
        var camera = OrbitCamera(target: SIMD3(1, 2, 3))
        let center = SIMD3<Float>(0.5, 1, -2), before = camera.project(center, in: size)!
        camera.turn(by: 1.3, around: center)
        let after = camera.project(center, in: size)!
        #expect(abs(before.x - after.x) < 0.1 && abs(before.y - after.y) < 0.1)
    }

    @Test func settingsSurviveARoundTrip() throws {
        var settings = RenderSettings()
        settings.background = .gradient
        settings.sunYaw = 2
        #expect(try JSONDecoder().decode(RenderSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}
