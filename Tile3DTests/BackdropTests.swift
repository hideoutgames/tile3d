import AVFoundation
import Foundation
import ImageIO
import simd
import Testing
import UIKit
@testable import Tile3D

/// Pictures behind renders: how they are laid out, and which ones are kept.
@MainActor @Suite(.serialized) struct BackdropTests {
    private static let red = RGBA(r: 220, g: 40, b: 30, a: 255), blue = RGBA(r: 20, g: 60, b: 210, a: 255), clear = RGBA(r: 0, g: 0, b: 0, a: 0)

    private func drawing(_ width: Int, _ height: Int, _ color: (Int, Int) -> RGBA) -> Data {
        PixelImage(width: width, height: height, pixels: (0..<width * height).map { color($0 % width, $0 / width) }).pngData
    }

    private func open(_ data: Data) async throws -> BackdropPicture {
        let device = try #require(Renderer.pictures).device
        return try #require(await BackdropPicture.open(data, id: UUID(), on: device))
    }

    /// Nothing but the background, because the scene is empty.
    private func render(_ layout: BackdropLayout, _ width: Int, _ height: Int, isPixelated: Bool = false) async throws -> PixelImage {
        let style = PictureStyle(background: .picture(layout), isPixelated: isPixelated), frame = Look.frame(Project.starter(), OrbitCamera())
        let renderer = try #require(Renderer.pictures)
        return Renderer.image(from: try await renderer.texture(of: frame, style: style, width: width, height: height))
    }

    private func isClose(_ a: RGBA, _ b: RGBA, _ limit: Int = 2) -> Bool { max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)), abs(Int(a.a) - Int(b.a))) <= limit }

    // MARK: Layout

    /// The middle stays in the middle, and what does not fit is cut off on both sides alike.
    @Test(arguments: [(200, 200), (400, 100), (100, 400)]) func aPictureFillsEverything(width: Int, height: Int) async throws {
        let image = try await render(BackdropLayout(picture: open(drawing(2, 1) { x, _ in x == 0 ? Self.red : Self.blue })), width, height)
        for y in [0, height / 2, height - 1] {
            for x in 0..<width where x != width / 2 && x != width / 2 - 1 { #expect(isClose(image[x, y], x < width / 2 ? Self.red : Self.blue), "\(x) \(y)") }
        }
    }

    /// Every copy begins on a whole pixel, and the pixels of a small drawing stay sharp.
    @Test func aDrawingRepeats() async throws {
        let picture = try await open(drawing(2, 2) { x, y in x == y ? Self.red : Self.blue }), image = try await render(BackdropLayout(picture: picture, isTiled: true, share: 0.25), 256, 192)
        // 48 pixels is a quarter of the shorter side, and one copy is in the middle.
        #expect(picture.hasHardPixels)
        for y in stride(from: 0, to: 192, by: 5) {
            for x in stride(from: 1, to: 256, by: 5) {
                let column = (x - 104 + 480) % 48, row = (y - 72 + 480) % 48
                guard ![0, 23, 24, 47].contains(column), ![0, 23, 24, 47].contains(row) else { continue }
                #expect(isClose(image[x, y], (column < 24) == (row < 24) ? Self.red : Self.blue), "\(x) \(y)")
            }
        }
    }

    /// Pixel art gets every pixel of a small drawing exactly, whatever size somebody has chosen.
    @Test(arguments: [Float(0.13), 0.3, 1]) func pixelsFitAWholeNumberOfTimes(share: Float) async throws {
        let picture = try await open(drawing(16, 16) { x, y in RGBA(r: UInt8(x * 15), g: UInt8(y * 15), b: UInt8((x * 7 + y * 3) % 16 * 15), a: 255) })
        let layout = BackdropLayout(picture: picture, isTiled: true, share: share), place = layout.place(width: 128, height: 128, isPixelated: true), step = Int(place.size.x) / 16
        #expect(place.size == SIMD2(repeating: Float(step * 16)) && place.origin == place.origin.rounded(.down) && step == max(Int((share * 8).rounded()), 1))
        let image = try await render(layout, 128, 128, isPixelated: true)
        for y in 0..<128 {
            for x in 0..<128 {
                let column = (x - Int(place.origin.x) + 1280) / step % 16, row = (y - Int(place.origin.y) + 1280) / step % 16
                let expected = RGBA(r: UInt8(column * 15), g: UInt8(row * 15), b: UInt8((column * 7 + row * 3) % 16 * 15), a: 255)
                guard isClose(image[x, y], expected) else { return #expect(Bool(false), "\(x) \(y): \(image[x, y]) instead of \(expected)") }
            }
        }
    }

    @Test func thePlainColorShowsThroughHoles() async throws {
        let picture = try await open(drawing(4, 1) { x, _ in x < 2 ? Self.clear : RGBA(r: 255, g: 0, b: 0, a: 128) })
        let image = try await render(BackdropLayout(picture: picture, color: Self.blue), 100, 25)
        #expect(isClose(image[10, 12], Self.blue) && isClose(image[90, 12], RGBA(r: 138, g: 30, b: 105, a: 255), 3))
    }

    /// Only copies go on at the other side. A photo that fills everything does not.
    @Test func photosEndAtTheirEdge() async throws {
        var ramp = PixelImage(width: 64, height: 64)
        for y in 0..<64 { for x in 0..<64 { ramp[x, y] = RGBA(r: UInt8(x * 4), g: UInt8(x * 4), b: UInt8((y * 3 + x) % 256), a: 255) } }
        let data = try #require(UIImage(cgImage: ramp.cgImage).jpegData(compressionQuality: 1)), photo = try await open(data)
        let image = try await render(BackdropLayout(picture: photo), 640, 640)
        #expect(!photo.hasHardPixels && image[0, 320].r < 24 && image[639, 320].r > 230)
    }

    /// Far places of a scene fade into the color of the picture, and never show the picture itself.
    @Test func fogHasTheColorOfThePicture() async throws {
        let background = PictureStyle.Background.picture(BackdropLayout(picture: try await open(drawing(2, 2) { _, _ in Self.red })))
        var depth = PictureDepth(blur: 0, fog: 0.5, fogColor: nil, focus: PictureFocus(place: .zero), middle: .zero, size: .one)
        #expect(try #require(depth.sceneFog(OrbitCamera(), over: background)).colors?.top == Self.red.vector)
        depth.fogColor = Self.blue
        #expect(try #require(depth.sceneFog(OrbitCamera(), over: background)).colors?.top == Self.blue.vector)
    }

    // MARK: Settings

    @Test func oldSettingsStay() throws {
        var old = RenderSettings()
        (old.background, old.pictureSide, old.sunYaw) = (.color, 4096, 0.7)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        for name in ["backdrop", "tilings"] { json[name] = nil }
        let read = try JSONDecoder().decode(RenderSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(read == old && read.backdrop == nil && !read.tilesBackdrop && read.backdropSize == 0.25)
        var new = read
        (new.background, new.backdrop, new.tilesBackdrop, new.backdropSize) = (.picture, UUID(), true, 0.1)
        #expect(try JSONDecoder().decode(RenderSettings.self, from: JSONEncoder().encode(new)) == new)

        // A pattern stays one after a look at a photo, and nobody remembers pictures that are gone.
        let pattern = try #require(new.backdrop), photo = UUID()
        new.backdrop = photo
        #expect(!new.tilesBackdrop && new.backdropSize == 0.25)
        new.backdropSize = 0.7
        new.backdrop = pattern
        #expect(new.tilesBackdrop && new.backdropSize == 0.1)
        new.keepBackdrops([photo])
        #expect(!new.tilesBackdrop)
        new.backdrop = photo
        #expect(new.backdropSize == 0.7)
    }

    @Test func everythingButSpritesTakesAPicture() async throws {
        var settings = RenderSettings()
        settings.background = .picture
        var plan = RenderPlan(kind: .picture, settings: settings)
        // As long as there is none, the background is what it was before.
        #expect(plan.backgroundKind == .picture && plan.style.background == .gradient(settings.topColor, settings.bottomColor))
        plan.backdrop = try await open(drawing(2, 2) { _, _ in Self.red })
        for (kind, format) in [(ExportKind.picture, VideoFormat.mp4), (.video, .mp4), (.video, .gif)] {
            (plan.kind, plan.settings.videoFormat) = (kind, format)
            guard case .picture(let layout) = plan.style.background else { #expect(Bool(false), "\(kind) \(format)"); continue }
            #expect(layout.picture == plan.backdrop && !plan.style.fadesShadows)
        }
        #expect(plan.fogColor == Self.red)
        plan.kind = .sprites
        #expect(plan.style.background == .clear)
    }

    // MARK: Keeping

    @Test func theLastOnesAreKept() async throws {
        let folder = URL.temporaryDirectory.appending(path: "Backdrops \(UUID().uuidString)", directoryHint: .isDirectory), backdrops = Backdrops(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(backdrops.all.isEmpty && backdrops.picture(UUID()) == nil)
        #expect(await backdrops.add(Data("Not a picture".utf8), inUse: nil) == nil)
        let first = try #require(await backdrops.add(drawing(16, 16) { _, _ in Self.red }, inUse: nil))
        #expect(first.isSmall && backdrops.all == [first.id])
        #expect(await backdrops.opened(first.id)?.size == SIMD2(16, 16) && backdrops.picture(first.id)?.id == first.id)
        var added = [first.id]
        for side in [300, 20, 30, 40, 50] {
            let next = try #require(await backdrops.add(drawing(side, 10) { _, _ in Self.blue }, inUse: first.id))
            #expect(next.isSmall == (side < 257))
            added.insert(next.id, at: 0)
        }
        // The one in use stays, although it is the oldest.
        #expect(backdrops.all == [added[0], added[1], added[2], first.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == Backdrops.most)
        // The next time they are all there again, in the same order.
        let again = Backdrops(folder: folder)
        #expect(again.all == backdrops.all && again.picture(first.id) == nil)
        #expect(await again.opened(first.id)?.hasHardPixels == true && again.picture(first.id) != nil)
        await again.readSample(of: first.id)
        #expect(again.samples[first.id]?.size.width == 16)
        again.remove(first.id)
        #expect(again.picture(first.id) == nil && again.samples.isEmpty && !FileManager.default.fileExists(atPath: folder.appending(path: first.id.uuidString).path))
        // One that has been damaged goes away, and nobody tries it again and again.
        try Data("Not a picture".utf8).write(to: folder.appending(path: added[1].uuidString))
        #expect(await again.opened(added[1]) == nil && again.all == [added[0], added[2]] && again.picture(added[1]) == nil)
        // When memory gets short, a picture goes, and comes back for whoever still draws it.
        #expect(await again.opened(added[0]) != nil && again.picture(added[0]) != nil)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(again.picture(added[0]) == nil)
        #expect(await again.opened(added[0]) != nil && again.picture(added[0]) != nil)
    }

    /// Neither of these files knows anything see-through.
    @Test(arguments: [VideoFormat.mp4, .gif]) func filmsHaveThePicture(format: VideoFormat) async throws {
        let editor = Editor(document: ProjectDocument(project: Look.cube())), export = editor.export!
        editor.mode = .export
        export.render = RenderSettings()
        (export.render.background, export.render.videoFormat, export.render.videoSide, export.render.gifSide, export.render.turnSeconds) = (.picture, format, 240, 240, 2)
        export.kind = .video
        export.place(CGRect(x: 40, y: 90, width: 512, height: 512), in: CGSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(450))
        await export.addBackdrop(drawing(2, 1) { x, _ in x == 0 ? Self.red : Self.blue })
        export.render.tilesBackdrop = false
        defer { if let id = export.render.backdrop { Backdrops.shared.remove(id) } }
        export.start(named: "Test")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        let file = try #require(export.sharedFile).url, image: CGImage
        if format == .gif {
            image = try #require(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        } else {
            image = try await AVAssetImageGenerator(asset: AVURLAsset(url: file)).image(at: .zero).image
        }
        let shown = PixelImage(image), right = shown.width - 6
        #expect(isClose(shown[5, 5], Self.red, 24) && isClose(shown[right, 5], Self.blue, 24), "\(shown[5, 5]) \(shown[right, 5])")
    }

    /// Whoever exports right away does not get a picture without its background.
    @Test func filesWaitForThePicture() async throws {
        let editor = Editor(document: ProjectDocument(project: Look.cube())), export = editor.export!, area = CGRect(x: 40, y: 90, width: 512, height: 512)
        editor.mode = .export
        export.render = RenderSettings()
        (export.render.pictureSide, export.render.background) = (256, .picture)
        export.kind = .picture
        export.place(area, in: CGSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(450))
        // Large enough to take a moment.
        await export.addBackdrop(drawing(1200, 1200) { x, y in RGBA(r: 200, g: UInt8((x + y) % 40), b: 30, a: 255) })
        let id = try #require(export.render.backdrop)
        defer { Backdrops.shared.remove(id) }
        #expect(!export.render.tilesBackdrop)
        export.start(named: "Test")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        let file = try #require(export.sharedFile), image = try #require(PixelImage(data: Data(contentsOf: file.url)))
        #expect(image[4, 4].r > 180 && image[4, 4].g < 60 && image[251, 4].b < 60)
        // Nobody waits for a picture that is none, or for a photo that did not load.
        for data in [Data("Not a picture".utf8), nil] {
            editor.problem = nil
            await export.addBackdrop(data)
            #expect(editor.problem != nil && export.render.backdrop == id)
        }
        // Whoever comes back to pictures has the last one again.
        export.render.backdrop = nil
        export.setBackground(.gradient)
        #expect(export.render.backdrop == nil)
        export.setBackground(.picture)
        #expect(export.render.backdrop == id && export.plan.backgroundKind == .picture)
    }
}
