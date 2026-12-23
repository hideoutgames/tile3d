import CoreGraphics
import Foundation
import ImageIO
import simd
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Tile3D

/// Pictures to build from: reading them, their place on the canvas and in the scene, and taking colors from them.
@MainActor
struct ReferenceTests {
    private static let red = RGBA(r: 220, g: 30, b: 40, a: 255), green = RGBA(r: 20, g: 200, b: 60, a: 255), blue = RGBA(r: 30, g: 60, b: 230, a: 255)

    /// Red, green, blue and clear, in quarters.
    private static func quarters(_ width: Int, _ height: Int) -> PixelImage {
        var image = PixelImage(width: width, height: height)
        image.edit { out in
            for y in 0..<height {
                for x in 0..<width { out[y * width + x] = y * 2 < height ? (x * 2 < width ? red : green) : (x * 2 < width ? blue : .clear) }
            }
        }
        return image
    }

    private static func encoded(_ image: PixelImage, _ type: UTType, orientation: Int = 1, place: [CFString: Any]? = nil) throws -> Data {
        let data = NSMutableData(), target = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.95]
        properties[kCGImagePropertyGPSDictionary] = place
        CGImageDestinationAddImage(target, image.cgImage, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        return data as Data
    }

    private func isClose(_ a: RGBA, _ b: RGBA, by limit: Int = 12) -> Bool {
        max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)), abs(Int(a.a) - Int(b.a))) <= limit
    }

    private func editor() -> Editor {
        let editor = Editor(document: ProjectDocument(project: Look.cube()))
        editor.canvasFrame = CGRect(origin: .zero, size: layout.window)
        editor.references.layout = layout
        return editor
    }

    private func add(_ image: PixelImage, to editor: Editor) async throws -> Reference {
        let count = editor.references.all.count, data = image.pngData
        editor.references.add([{ data }])
        while editor.references.all.count == count { try await Task.sleep(for: .milliseconds(2)) }
        return try #require(editor.references.all.last)
    }

    // MARK: Reading

    @Test func smallPicturesStayExactlyAsTheyAre() async throws {
        let image = Self.quarters(40, 24), data = image.pngData
        let (reference, picture) = try #require(await Reference.make(from: data))
        #expect(reference.picture == data && reference.width == 40 && reference.height == 24)
        #expect(picture.hasHardPixels && picture.hasHoles)
        #expect(picture.colors(around: 3.5, 2.5, step: 1, count: 1) == [Self.red] && picture.colors(around: 39.9, 0.1, step: 0.2, count: 1) == [Self.green])
        #expect(picture.colors(around: 30, 20, step: 1, count: 1) == [.clear] && picture.colors(around: -3, 5, step: 1, count: 1) == [.clear])
        // The magnifier shows what is around, and nothing beside the picture.
        let around = picture.colors(around: 0.5, 11.5, step: 1, count: 3)
        #expect(around == [.clear, Self.red, Self.red, .clear, Self.red, Self.red, .clear, Self.blue, Self.blue])
    }

    /// Cameras save most pictures lying on their side, with a note that says how to turn them.
    @Test func largePhotosGetSmallerAndStandUpright() async throws {
        var image = PixelImage(width: 3000, height: 2000, fill: Self.green)
        image.edit(in: PixelRect(x: 0, y: 0, width: 3000, height: 1000)) { out in for index in 0..<3000 * 1000 { out[index] = Self.red } }
        let data = try Self.encoded(image, .jpeg, orientation: 6)
        let (reference, picture) = try #require(await Reference.make(from: data))
        #expect(reference.width == 1365 && reference.height == 2048 && reference.picture.count < 1_000_000)
        #expect(!picture.hasHardPixels && !picture.hasHoles)
        let saved = try #require(await ReferencePicture.open(reference.picture))
        #expect(saved.width == 1365 && saved.height == 2048)
        // What was the top is now at the right.
        for picture in [picture, saved] {
            #expect(isClose(picture.colors(around: 1200, 1000, step: 4, count: 1)[0], Self.red) && isClose(picture.colors(around: 100, 1000, step: 4, count: 1)[0], Self.green))
        }
    }

    @Test func smallPhotosAreTurnedTooAndStaySmooth() async throws {
        var noise = PixelImage(width: 200, height: 120), state: UInt64 = 7
        noise.edit { out in
            for index in out.indices {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                out[index] = RGBA(r: UInt8(state >> 40 & 0x7F), g: UInt8(state >> 48 & 0x7F), b: UInt8(index % 200), a: 255)
            }
        }
        let data = try Self.encoded(noise, .jpeg, orientation: 8)
        let (reference, picture) = try #require(await Reference.make(from: data))
        #expect(reference.width == 120 && reference.height == 200 && reference.picture == data && picture.width == 120)
        #expect(!picture.hasHardPixels)
        // Drawings with few colors are recognized whatever format they come in.
        #expect(try #require(await Reference.make(from: Self.encoded(Self.quarters(64, 64), .jpeg))).picture.hasHardPixels)
    }

    @Test func otherFilesAreRefused() async throws {
        #expect(await Reference.make(from: Data("Not a picture".utf8)) == nil)
        let editor = editor()
        editor.references.add([{ Data([1, 2, 3]) }, { nil }])
        while editor.problem == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(editor.references.all.isEmpty)
    }

    // MARK: Files

    /// Pictures from before they had a place, and from a version that knows more than this one.
    @Test func unknownFilesKeepTheirPictures() throws {
        let id = UUID(), old = Data(#"[{"id": "\#(id)", "width": 4, "height": 3}]"#.utf8)
        let reference = try #require(JSONDecoder().decode([Reference].self, from: old).first)
        #expect(reference == Reference(id: id, width: 4, height: 3) && reference.stand == nil && reference.opacity == 1 && reference.isTwoSided)
        let new = Data(#"[{"id": "\#(id)", "width": 4, "height": 3, "place": "left", "size": 0.5, "opacity": 0.4, "stand": {"curve": 3}, "tint": 1}]"#.utf8)
        let next = try #require(JSONDecoder().decode([Reference].self, from: new).first)
        #expect(next.size == 0.5 && next.opacity == 0.4 && next.stand == nil && next.place == .zero)
    }

    @Test func everythingAboutAPictureIsSaved() throws {
        var reference = Reference(width: 40, height: 24, picture: Self.quarters(40, 24).pngData)
        (reference.place, reference.size, reference.opacity) = (SIMD2(1, 0.25), 0.5, 0.6)
        reference.stand = PictureStand(right: -.right, up: .up, foot: SIMD3(1, 0, -2), size: SIMD2(4, 2))
        reference.isTwoSided = false
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).tile3d", directoryHint: .isDirectory)
        _ = try ProjectPackage.write(SavedProject(project: Look.cube(), references: [reference]), to: url)
        let saved = try #require(ProjectPackage.open(url).saved.references.first)
        #expect(saved == reference && saved.picture == reference.picture)
        for change in [{ $0.place.x = 0 }, { $0.size = 1 }, { $0.opacity = 1 }, { $0.stand = nil }, { $0.stand?.foot.y = 1 }, { $0.isTwoSided = true }] as [(inout Reference) -> Void] {
            var other = reference
            change(&other)
            #expect(other != reference)
        }
    }

    /// Projects are shared, and nobody thinks of what a photo tells besides its picture.
    @Test(arguments: [UTType.jpeg, .png, .heic]) func photosDoNotTellWhereTheyWereTaken(type: UTType) async throws {
        func properties(_ data: Data) throws -> [CFString: Any] {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        }
        let place: [CFString: Any] = [kCGImagePropertyGPSLatitude: 59.91, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 10.75, kCGImagePropertyGPSLongitudeRef: "E"]
        let photo = try Self.encoded(Self.quarters(64, 48), type, orientation: 6, place: place)
        try #require(properties(photo)[kCGImagePropertyGPSDictionary] != nil)
        let (reference, picture) = try #require(await Reference.make(from: photo))
        #expect(try properties(reference.picture)[kCGImagePropertyGPSDictionary] == nil)
        #expect(reference.width == 48 && reference.height == 64)
        // It still looks the same.
        let saved = try #require(await ReferencePicture.open(reference.picture))
        #expect(saved.width == 48 && saved.height == 64)
        for (x, y) in [(10.0, 14.0), (38, 14), (10, 50), (38, 50)] {
            let (now, before) = (saved.colors(around: x, y, step: 1, count: 1)[0], picture.colors(around: x, y, step: 1, count: 1)[0])
            #expect(type == .png ? now == before : isClose(now, before))
        }
    }

    /// What people choose in Files, and what they get to hear when it is gone by then.
    @Test func picturesComeFromFiles() async throws {
        let editor = editor(), references = editor.references!, data = Self.quarters(30, 20).pngData
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).png"), missing = URL.temporaryDirectory.appending(path: "\(UUID()).png")
        try data.write(to: file)
        references.add([{ await file.contents() }, { await missing.contents() }])
        while editor.problem == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(references.all.map(\.picture) == [data] && references.waiting == 0)
    }

    /// Encoding a shot from the camera takes long enough to notice.
    @Test func picturesAreReadInTheBackground() async throws {
        let editor = editor(), references = editor.references!, data = Self.quarters(8, 8).pngData
        references.add([{ pthread_main_np() == 0 ? data : nil }])
        while references.all.isEmpty, editor.problem == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(references.all.count == 1)
    }

    /// A picture from iCloud may take longer than people stay in the project.
    @Test func picturesMayComeTooLate() async throws {
        let (answers, answer) = AsyncStream.makeStream(of: Data.self)
        weak var closed: Editor?
        do {
            let editor = editor()
            closed = editor
            editor.references.add([{ await answers.first { _ in true } }])
        }
        try #require(closed == nil)
        answer.yield(Self.quarters(8, 8).pngData)
        try await Task.sleep(for: .milliseconds(200))
    }

    /// Somebody has thought better of replacing a picture, and later adds another one.
    @Test func onlyTheNextPictureReplacesAnother() async throws {
        let editor = editor(), references = editor.references!, first = try await add(Self.quarters(8, 8), to: editor)
        references.ask(.photos, replacing: first.id)
        #expect(references.question == .photos && references.replaced == first.id)
        references.question = nil
        references.ask(.files)
        #expect(references.question == .files && references.replaced == nil)
    }

    /// Nothing about a picture is a step for undo, so nobody else notes that there is something to save.
    @Test func picturesStayWhereTheyWerePut() async throws {
        let folder = URL.temporaryDirectory.appending(path: "ReferenceTests-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: folder.lastPathComponent)), item = try store.create(Look.cube(), name: "Pictures")
        func open() async -> ProjectSession {
            let file = ProjectFile(item.url)
            #expect(await file.openProject())
            let session = ProjectSession(file: file, item: item, store: store)
            session.editor.references.layout = layout
            return session
        }
        var session = await open()
        let card = try await add(Self.quarters(40, 24), to: session.editor), second = try await add(Self.quarters(30, 30), to: session.editor)
        #expect(await session.file.closeProject())

        // Only the places change this time.
        session = await open()
        var references = session.editor.references!
        #expect(references.all.map(\.id) == [card.id, second.id] && !session.file.hasUnsavedChanges)
        references.hold(card.id, at: CGRect(x: 700, y: 400, width: 300, height: 180))
        references.letGo()
        references.placeInScene(second.id)
        references.isHidden = true
        let place = references.frame(of: try #require(references[card.id])), stand = try #require(references[second.id]?.stand)
        #expect(await session.file.closeProject())

        session = await open()
        references = session.editor.references!
        #expect(isSame(references.frame(of: try #require(references[card.id])), place) && isSame(place, CGRect(x: 700, y: 400, width: 300, height: 180)))
        #expect(references[second.id]?.stand == stand && references.isHidden && references.all.map(\.id) == [second.id, card.id])
        #expect(await ReferencePicture.open(try #require(references[card.id]).picture)?.width == 40)
        #expect(await session.file.closeProject())
    }

    /// References are neither a part of the model nor of any picture of it.
    @Test func picturesStayOutOfTheModel() async throws {
        let editor = editor(), before = try #require(Renderer.thumbnail(of: editor.project, size: 64)).pixels
        let reference = try await add(Self.quarters(40, 24), to: editor)
        editor.references.placeInScene(reference.id)
        #expect(Renderer.thumbnail(of: editor.project, size: 64)?.pixels == before && !editor.canUndo && editor.changeCount == 0)
        for mode in EditorMode.allCases {
            editor.mode = mode
            #expect(editor.references.standing.isEmpty == (mode == .export || mode == .pixel))
        }
        // In Pixel mode they show together with the model.
        editor.mode = .pixel
        editor.pixels.paintsOnModel = true
        #expect(editor.references.standing.count == 1)
        editor.references.isHidden = true
        #expect(editor.references.standing.isEmpty && editor.references.listed.count == 1)
        editor.references.toggle(reference.id)
        #expect(editor.references.standing.count == 1 && !editor.references.isHidden)
        editor.references.toggle(reference.id)
        #expect(editor.references.standing.isEmpty && editor.references[reference.id]?.isVisible == false)
    }

    // MARK: Cards

    private let layout = CardLayout(window: CGSize(width: 1210, height: 834), area: CGRect(x: 16, y: 94, width: 1178, height: 704))
    private let panel = CGRect(x: 922, y: 94, width: 272, height: 360), tools = CGRect(x: 16, y: 280, width: 54, height: 340)

    private func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)) < 0.01
    }

    @Test func cardsKeepTheirPlaceInAnyWindow() {
        var card = Reference(width: 400, height: 300)
        layout.put(&card, at: CGRect(x: 994, y: 648, width: 200, height: 150))
        #expect(card.place == SIMD2(1, 1) && isSame(layout.frame(of: card), CGRect(x: 994, y: 648, width: 200, height: 150)))
        let upright = CardLayout(window: CGSize(width: 834, height: 1210), area: CGRect(x: 16, y: 152, width: 802, height: 1022))
        #expect(isSame(upright.frame(of: card), CGRect(x: 618, y: 1024, width: 200, height: 150)))
        // One in the middle stays in the middle.
        layout.put(&card, at: CGRect(x: 505, y: 371, width: 200, height: 150))
        #expect(isSame(upright.frame(of: card), CGRect(x: 317, y: 588, width: 200, height: 150)))
    }

    @Test func cardsAlwaysFitIntoTheWindow() {
        for (width, height) in [(4000, 100), (100, 4000), (300, 300), (1, 1), (16, 9)] {
            for length in [1.0, 100, 5000] {
                let card = Reference(width: width, height: height), size = layout.size(length, for: card)
                #expect(size.width <= 1178.01 && size.height <= 704.01 && min(size.width, size.height) > 15 && max(size.width, size.height) >= 79.9)
                #expect(abs(size.width / size.height / (Double(width) / Double(height)) - 1) < 0.001)
            }
        }
        var small = layout
        small.area = CGRect(x: 16, y: 90, width: 300, height: 200)
        var card = Reference(width: 100, height: 100)
        card.size = 2
        #expect(small.frame(of: card) == CGRect(x: 16, y: 90, width: 200, height: 200))
    }

    @Test func cardsMakeWayForPanels() {
        var layout = layout, card = Reference(width: 400, height: 300)
        layout.put(&card, at: CGRect(x: 900, y: 100, width: 200, height: 150))
        let free = layout.frame(of: card)
        layout.covers = [panel, tools]
        let moved = layout.frame(of: card)
        #expect(moved.maxX <= panel.minX - 12 && moved.minY == free.minY && moved.size == free.size)
        // It comes back as soon as the panel is gone.
        layout.covers = [tools]
        #expect(layout.frame(of: card) == free)
        // Without room for all of it, it stays in the window at least.
        layout.covers = [panel, tools]
        card.size = 5
        #expect(layout.area.contains(layout.frame(of: card).insetBy(dx: 0.01, dy: 0.01)))
    }

    @Test func newCardsDoNotCoverEachOther() {
        var layout = layout, frames: [CGRect] = []
        layout.covers = [panel, tools]
        for _ in 0..<4 { frames.append(layout.first(for: Reference(width: 400, height: 300), around: frames)) }
        #expect(frames[0].origin == CGPoint(x: 82, y: 94) || frames[0].origin == CGPoint(x: 16, y: 94))
        for (index, frame) in frames.enumerated() {
            #expect(layout.area.contains(frame.insetBy(dx: 0.01, dy: 0.01)) && !frame.intersects(panel) && !frame.intersects(tools))
            for other in frames[..<index] { #expect(!frame.intersects(other)) }
        }
        // Even a hundred find a place.
        for _ in 0..<100 { frames.append(layout.first(for: Reference(width: 400, height: 300), around: frames)) }
        #expect(frames.allSatisfy { layout.area.contains($0.insetBy(dx: 0.01, dy: 0.01)) })
    }

    @Test func controlsStayNextToTheirCard() {
        let size = CGSize(width: 360, height: 50), upper = layout.bar(size, for: CGRect(x: 16, y: 94, width: 200, height: 150))
        #expect(upper == CGRect(x: 16, y: 256, width: 360, height: 50))
        let lower = layout.bar(size, for: CGRect(x: 600, y: 600, width: 200, height: 150))
        #expect(lower == CGRect(x: 520, y: 538, width: 360, height: 50))
        // It slides to the side to stay clear of the tools.
        var narrow = layout
        narrow.covers = [tools]
        #expect(narrow.bar(size, for: CGRect(x: 82, y: 94, width: 225, height: 300)) == CGRect(x: 82, y: 406, width: 360, height: 50))
        let whole = layout.bar(size, for: layout.area)
        #expect(layout.area.contains(whole) && whole.maxY <= layout.area.maxY - 62)
        #expect(layout.bottomBar(size) == CGRect(x: 425, y: 748, width: 360, height: 50))
    }

    @Test func aCardThatIsLetGoMovesOutOfTheWay() async throws {
        let editor = editor(), references = editor.references!
        references.layout.covers = [panel]
        let card = try await add(Self.quarters(40, 30), to: editor)
        #expect(references.selection == card.id)
        references.hold(card.id, at: CGRect(x: 1000, y: 200, width: 200, height: 150))
        #expect(references.frame(of: card).minX == 1000)
        references.letGo()
        let place = references.frame(of: try #require(references[card.id]))
        #expect(references.held == nil && !place.intersects(panel) && abs(place.width - 200) < 0.01)
        // From now on this is its place, also without the panel.
        references.layout.covers = []
        #expect(abs(references.frame(of: try #require(references[card.id])).minX - place.minX) < 0.01)
    }

    @Test func picturesAreReplacedAndRemoved() async throws {
        let editor = editor(), references = editor.references!
        let first = try await add(Self.quarters(40, 24), to: editor), second = try await add(Self.quarters(20, 20), to: editor)
        references.tapCard(first.id)
        // The one that was touched last is on top.
        #expect(references.all.map(\.id) == [second.id, first.id])
        references.update(first.id) { ($0.opacity, $0.size) = (0.5, 0.7) }
        references.placeInScene(first.id)
        let stand = try #require(references[first.id]?.stand), data = Self.quarters(30, 60).pngData
        references.add([{ data }], replacing: first.id)
        while references[first.id] != nil { try await Task.sleep(for: .milliseconds(2)) }
        let next = try #require(references.all.last)
        #expect(next.id != first.id && next.width == 30 && next.opacity == 0.5 && next.size == 0.7 && references.selection == next.id && references.all.count == 2)
        #expect(next.stand?.size == SIMD2(stand.size.x, stand.size.x * 2) && next.stand?.foot == stand.foot)
        references.removeSelected()
        #expect(references.all.map(\.id) == [second.id] && references.selection == nil)
    }

    // MARK: In the scene

    @Test func picturesFaceTheView() {
        func stand(_ yaw: Float, _ pitch: Float) -> PictureStand { PictureStand(facing: OrbitCamera(yaw: yaw, pitch: pitch)) }
        #expect(stand(0.6, 0.5).normal == .forward && stand(0.6, 0.5).right == .right)
        #expect(stand(1.5, 0.2).normal == .right && stand(1.5, 0.2).right == -.forward)
        #expect(stand(.pi, 0.5).normal == -.forward && stand(-1.4, 0.4).normal == -.right)
        #expect(stand(0.1, 1.4).normal == .up && stand(0.1, 1.4).up == -.forward && stand(1.5, 1.4).right == -.forward)
        #expect(stand(0.1, -1.4).normal == -.up)
        // Right and up are where people see them.
        for yaw in stride(from: Float(-3), to: 3, by: 0.4) {
            for pitch in [Float(-1.5), -0.6, 0, 0.6, 1.5] {
                let camera = OrbitCamera(yaw: yaw, pitch: pitch), stand = PictureStand(facing: camera)
                #expect(dot(stand.right, camera.right) > 0.5 && dot(stand.up, camera.up) > 0.3 && dot(stand.normal, camera.back) > 0.3)
            }
        }
    }

    /// Whatever side is chosen, the camera goes the shortest way to see it.
    @Test func picturesShowOtherSidesOfTheModel() async throws {
        let editor = editor(), references = editor.references!, reference = try await add(Self.quarters(400, 300), to: editor)
        editor.camera = OrbitCamera(yaw: 0.4, pitch: 0.4)
        references.placeInScene(reference.id)
        let size = try #require(references[reference.id]?.stand?.size)
        for (direction, normal) in [(PictureStand.Direction.side, SIMD3<Float>.right), (.floor, .up), (.front, .forward), (.floor, .up)] {
            references.turn(reference.id, to: direction)
            let stand = try #require(references[reference.id]?.stand)
            #expect(stand.direction == direction && stand.size == size && simd_distance(stand.normal, normal) < 1e-5)
            #expect(dot(editor.settledCamera.back, normal) > 0.9999 && dot(editor.settledCamera.right, stand.right) > 0.9999)
            try await Task.sleep(for: .milliseconds(400))
        }
        #expect(PictureStand(.side, facing: OrbitCamera(yaw: -1, pitch: 0.4)).normal == -.right)
        #expect(PictureStand(.front, facing: OrbitCamera(yaw: 2.8, pitch: 0.4)).normal == -.forward)
    }

    /// The camera looks the same way as before, and circles the picture from then on. The first one is behind the camera.
    @Test(arguments: [PictureStand(foot: SIMD3(30, 2, 40), size: SIMD2(3, 9)), PictureStand(.floor, facing: OrbitCamera(yaw: 0, pitch: 0.5))])
    func focusGoesToAPicture(stand: PictureStand) async throws {
        let editor = editor(), references = editor.references!, reference = try await add(Self.quarters(40, 30), to: editor)
        references.update(reference.id) { $0.stand = stand }
        references.select(reference.id)
        (editor.camera.yaw, editor.camera.pitch, editor.camera.distance) = (0.6, 0.3, 7.5)
        references.focus(on: reference.id)
        let camera = editor.settledCamera
        #expect(simd_distance(camera.target, stand.middle) < 1e-4 && camera.yaw == 0.6 && camera.pitch == 0.3 && camera.distance == 7.5)
        #expect(references.selection == reference.id)

        // From the side, there would be nothing to see.
        try await Task.sleep(for: .milliseconds(400))
        (editor.camera.yaw, editor.camera.pitch) = (stand.isFlat ? 0.6 : .pi / 2, 0)
        references.focus(on: reference.id)
        #expect(dot(editor.settledCamera.back, stand.normal) > 0.999)
    }

    /// Behind a large model, nobody would see a small picture. Its pixels still lie on those of the tiles.
    @Test func smallPicturesStandNextToALargeModel() async throws {
        let model = (min: SIMD3<Float>(-2, 0, -1), max: SIMD3<Float>(2, 3, 1))
        var stand = PictureStand(size: SIMD2(1.5, 2))
        stand.settle(behind: model)
        #expect(stand.foot == SIMD3(-3.75, 0, -1))
        // It only has to look over the model at one end.
        stand.size = SIMD2(1.5, 3.5)
        stand.settle(behind: model)
        #expect(stand.foot == SIMD3(0, 0, -1))
        var flat = PictureStand(.floor, facing: OrbitCamera(yaw: 0, pitch: 1))
        flat.size = SIMD2(1, 1)
        flat.settle(behind: model, gap: 0.5)
        #expect(simd_distance(flat.middle, SIMD3(-3, 0, 0)) < 1e-5)

        let editor = editor(), references = editor.references!
        editor.camera = OrbitCamera(yaw: 0.2, pitch: 0.3)
        let sprite = try await add(Self.quarters(13, 9), to: editor), pixels = Float(editor.project.pixelsPerUnit)
        references.placeInScene(sprite.id)
        let placed = try #require(references[sprite.id]?.stand), bounds = try #require(editor.project.sceneBounds), left = placed.bounds.min.x * pixels
        #expect(placed.size == SIMD2(13, 9) / pixels && abs(left - left.rounded()) < 1e-3)
        #expect(placed.bounds.max.x < bounds.min.x)
    }

    @Test func picturesStandBehindTheModel() {
        let model = (min: SIMD3<Float>(1, 0, -2), max: SIMD3<Float>(5, 3, 2))
        var front = PictureStand(facing: OrbitCamera(yaw: 0, pitch: 0))
        front.size = SIMD2(6, 4)
        front.settle(behind: model)
        #expect(front.foot == SIMD3(3, 0, -2) && front.corners[0] == SIMD3(0, 0, -2) && front.corners[2] == SIMD3(6, 4, -2))
        var side = PictureStand(facing: OrbitCamera(yaw: .pi / 2, pitch: 0))
        side.size = SIMD2(6, 4)
        side.settle(behind: model)
        #expect(side.foot == SIMD3(1, 0, 0))
        var top = PictureStand(facing: OrbitCamera(yaw: 0, pitch: 1.5))
        top.size = SIMD2(6, 4)
        top.settle(behind: model)
        #expect(top.middle == SIMD3(3, 0, 0) && top.isFlat)
        front.settle(behind: nil)
        #expect(front.foot == .zero)
    }

    @Test func placingLooksStraightAtThePicture() async throws {
        let editor = editor(), references = editor.references!
        for (yaw, pitch) in [(Float(0.5), Float(0.4)), (1.4, 0.3), (2.9, 0.2), (0.2, 1.5), (1.7, 1.5)] {
            editor.camera = OrbitCamera(yaw: yaw, pitch: pitch)
            let reference = try await add(Self.quarters(400, 300), to: editor)
            references.placeInScene(reference.id)
            let stand = try #require(references[reference.id]?.stand), camera = editor.settledCamera
            #expect(dot(camera.back, stand.normal) > 0.9999 && dot(camera.right, stand.right) > 0.9999)
            let places = stand.corners.compactMap { camera.project($0, in: editor.canvasFrame.size) }
            #expect(places.count == 4 && places.allSatisfy(editor.canvasFrame.contains))
            // Nothing is lost on the way back.
            references.takeOut(reference.id)
            #expect(references[reference.id]?.stand == nil && references.cards.contains { $0.id == reference.id })
        }
    }

    /// One pixel of a small drawing is as large as one on a tile, so that it can be traced pixel by pixel.
    @Test func smallDrawingsMatchThePixelsOfTiles() async throws {
        let editor = editor(), references = editor.references!
        let drawing = try await add(Self.quarters(48, 32), to: editor), large = try await add(Self.quarters(1000, 500), to: editor)
        references.placeInScene(drawing.id)
        #expect(references[drawing.id]?.stand?.size == SIMD2(3, 2))
        references.placeInScene(large.id)
        let size = try #require(references[large.id]?.stand?.size)
        #expect(abs(size.x - 4) < 1e-4 && abs(size.y - 2) < 1e-4)
    }

    private func grip(_ handle: PictureGrip.Handle, _ stand: PictureStand, from start: CGPoint, camera: OrbitCamera) -> PictureGrip {
        PictureGrip(handle: handle, start: camera.ray(through: start, in: CGSize(width: 1000, height: 1000)), stand: stand, pixel: 1 / 16, tile: 1)
    }

    @Test func aFingerMovesAPictureInItsPlane() throws {
        let size = CGSize(width: 1000, height: 1000), camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.4, pitch: 0.2, distance: 12)
        let stand = PictureStand(foot: SIMD3(2, 1, -1), size: SIMD2(3, 2)), start = try #require(camera.project(stand.middle, in: size))
        let goal = SIMD3<Float>(4.03, 3.52, -1), end = try #require(camera.project(goal, in: size))
        let moved = grip(.picture, stand, from: start, camera: camera).moved(to: camera.ray(through: end, in: size), reach: 0.05)
        // In whole pixels, as close to the finger as they get.
        #expect(simd_distance(moved.middle, goal) < 0.05 && moved.size == stand.size && moved.foot.z == -1)
        let left = dot(moved.corners[0], .right) * 16
        #expect(abs(left - left.rounded()) < 1e-3)
        // The floor and the middle hold on to it.
        let near = try #require(camera.project(SIMD3(0.04, 1.03, -1), in: size))
        #expect(simd_distance(grip(.picture, stand, from: start, camera: camera).moved(to: camera.ray(through: near, in: size), reach: 0.1).foot, SIMD3(0, 0, -1)) < 1e-4)
    }

    @Test func aFingerMovesAPictureAway() throws {
        let size = CGSize(width: 1000, height: 1000), camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.8, pitch: 0.3, distance: 12)
        let stand = PictureStand(foot: SIMD3(0, 0, -1), size: SIMD2(3, 2)), start = try #require(camera.project(stand.handle, in: size))
        let end = try #require(camera.project(SIMD3(0, 0, -2.5), in: size))
        let moved = grip(.depth, stand, from: start, camera: camera).moved(to: camera.ray(through: end, in: size), reach: 0.05)
        #expect(simd_distance(moved.foot, SIMD3(0, 0, -2.5)) < 0.07 && moved.foot.x == 0 && moved.foot.y == 0)
    }

    @Test func aCornerScalesAPicture() throws {
        let size = CGSize(width: 1000, height: 1000), camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.1, pitch: 0.1, distance: 14)
        let stand = PictureStand(foot: SIMD3(1, 0, 0), size: SIMD2(3, 2)), start = try #require(camera.project(stand.corners[2], in: size))
        func scaled(by factor: Float, exact: Float? = nil, reach: Float = 0) throws -> PictureStand {
            let end = try #require(camera.project(stand.foot + (stand.corners[2] - stand.foot) * factor, in: size))
            var grip = grip(.corner(2), stand, from: start, camera: camera)
            grip.exactWidth = exact
            return grip.moved(to: camera.ray(through: end, in: size), reach: reach)
        }
        let larger = try scaled(by: 1.62)
        #expect(simd_distance(larger.size, SIMD2(4.86, 3.24)) < 0.01 && larger.foot == stand.foot)
        // Whole tiles, or pixels that match those on tiles.
        #expect(abs(try scaled(by: 1.53, reach: 0.2).size.y - 3) < 1e-4)
        #expect(abs(try scaled(by: 1.95, exact: 3, reach: 0.3).size.x - 6) < 1e-4)
        #expect(try scaled(by: -4).size.min() > 0)
        var flat = PictureStand(right: .right, up: -.forward, foot: SIMD3(0, 0, 1), size: SIMD2(2, 2))
        flat = PictureGrip(
            handle: .corner(2), start: Ray(origin: SIMD3(1, 5, -1), direction: -.up), stand: flat, pixel: 1 / 16, tile: 1
        ).moved(to: Ray(origin: SIMD3(2, 5, -2), direction: -.up), reach: 0)
        #expect(simd_distance(flat.middle, .zero) < 1e-5 && simd_distance(flat.size, SIMD2(4, 4)) < 1e-4)
    }

    /// The canvas moves the picture whose controls show, and nothing else.
    @Test func touchesReachThePictureOnlyWhileItIsAdjusted() async throws {
        let editor = editor(), references = editor.references!, reference = try await add(Self.quarters(400, 300), to: editor)
        references.placeInScene(reference.id)
        try await Task.sleep(for: .milliseconds(450))
        let size = editor.canvasFrame.size
        func touch(_ place: SIMD3<Float>) throws -> CanvasTouch {
            CanvasTouch(location: try #require(editor.camera.project(place, in: size)), size: size, camera: editor.camera)
        }
        let stand = try #require(references.adjusted?.stand), start = try touch(stand.middle + .right * 0.4)
        #expect(references.canGrab(start))
        references.beginStroke(start)
        references.moveStroke(try touch(stand.middle + SIMD3(1.4, 1, 0)))
        #expect(references.adjusted?.stand.foot.y == 1)
        references.cancelStroke()
        #expect(references.adjusted?.stand == stand && references[reference.id]?.stand == stand)
        references.beginStroke(try touch(stand.corners[1]))
        references.moveStroke(try touch(stand.corners[1] + .right))
        #expect(references.dragLabel != nil)
        references.endStroke()
        #expect(references.dragLabel == nil && references[reference.id]!.stand!.size.x > stand.size.x + 1)
        references.tap(start)
        #expect(references.adjusted == nil && !references.canGrab(start) && references[reference.id]?.stand != nil)
        // Nothing of this can be undone, because it is no part of the model.
        #expect(!editor.canUndo)
    }

    // MARK: Drawing

    @Test func theModelHidesWhatIsBehindIt() async throws {
        let editor = editor(), references = editor.references!, reference = try await add(Self.quarters(64, 64), to: editor)
        references.update(reference.id) { $0.stand = PictureStand(foot: SIMD3(0, -1, -0.5), size: SIMD2(4, 4)) }
        references.selection = nil
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0, distance: 12)
        let size = CGSize(width: 400, height: 400)
        func image(_ camera: OrbitCamera, opacity: Double = 1, plain: Bool = false) async throws -> PixelImage {
            references.update(reference.id) { $0.opacity = opacity }
            func frame() -> SceneFrame {
                var frame = editor.sceneFrame(camera: camera, colors: Look.colors(), size: size, isPreview: plain)
                (frame.isLit, frame.edgeOpacity, frame.overlay) = (false, 0, SceneOverlay())
                return frame
            }
            if !plain { while frame().references.isEmpty { try await Task.sleep(for: .milliseconds(5)) } }
            return try Look.canvas(frame(), width: 400, height: 400, scale: 1)
        }
        func color(_ image: PixelImage, _ place: SIMD3<Float>, _ camera: OrbitCamera) throws -> RGBA {
            let place = try #require(camera.project(place, in: size))
            return image[Int(place.x), Int(place.y)]
        }
        let camera = editor.camera, whole = try await image(camera), empty = try await image(camera, plain: true)
        let upperLeft = SIMD3<Float>(-1, 2, -0.5), upperRight = SIMD3<Float>(1, 2, -0.5), lowerLeft = SIMD3<Float>(-1, 0.5, -0.5), lowerRight = SIMD3<Float>(1, 0.5, -0.5)
        for (place, wanted) in [(upperLeft, Self.red), (upperRight, Self.green), (lowerLeft, Self.blue), (lowerRight, try color(empty, lowerRight, camera))] {
            #expect(try isClose(color(whole, place, camera), wanted, by: 2))
        }
        // The cube stands right in front of it, with its back in the same plane.
        #expect(try color(whole, SIMD3(-0.3, 0.5, 0.5), camera) == color(empty, SIMD3(-0.3, 0.5, 0.5), camera))
        let faded = try await image(camera, opacity: 0.5), behind = try color(empty, upperLeft, camera), mixed = try color(faded, upperLeft, camera)
        #expect(abs(Int(mixed.r) - (Int(Self.red.r) + Int(behind.r)) / 2) < 4 && abs(Int(mixed.g) - (Int(Self.red.g) + Int(behind.g)) / 2) < 4)
        // From behind it is the other way around, and it hides the model there.
        var back = camera
        back.yaw = .pi
        references.update(reference.id) { $0.stand?.foot.z = -1 }
        let mirrored = try await image(back)
        for (x, y, wanted) in [(-1, 2, Self.red), (1, 2, Self.green), (-1, 0.5, Self.blue), (-0.3, 0.5, Self.blue)] as [(Float, Float, RGBA)] {
            #expect(try isClose(color(mirrored, SIMD3(x, y, -1), back), wanted, by: 2))
        }
        // Whoever wants it to stay out of the way there only sees its outline, no matter whether it is in hand.
        references.update(reference.id) { $0.isTwoSided = false }
        for selection in [nil, reference.id] {
            references.selection = selection
            let frame = editor.sceneFrame(camera: back, colors: Look.colors(), size: size, isPreview: false)
            #expect(frame.references.isEmpty && !frame.overlay.lines.isEmpty)
            #expect(editor.sceneFrame(camera: camera, colors: Look.colors(), size: size, isPreview: false).references.count == 1)
        }
    }

    // MARK: Colors

    @Test func colorsComeFromCards() async throws {
        let editor = editor(), references = editor.references!
        editor.mode = .pixel
        var card = try await add(Self.quarters(400, 300), to: editor)
        references.hold(card.id, at: CGRect(x: 100, y: 100, width: 200, height: 150))
        references.letGo()
        card = try #require(references[card.id])
        #expect(references.loupe(on: card, at: CGPoint(x: 120, y: 120))?.color == Self.red && references.loupe(on: card, at: CGPoint(x: 280, y: 120))?.color == Self.green)
        // However see-through the card is, its colors stay the same.
        references.update(card.id) { $0.opacity = 0.3 }
        let loupe = try #require(references.loupe(on: references[card.id]!, at: CGPoint(x: 120, y: 240)))
        #expect(loupe.color == Self.blue && loupe.picture?.count == 81 && references.loupe(on: card, at: CGPoint(x: 280, y: 240))?.color == nil)
        editor.pixels.loupe = loupe
        editor.pixels.isPicking = true
        editor.pixels.endPicking(keeping: true)
        #expect(editor.pixels.color == Self.blue && editor.pixels.tool == .pencil && !editor.pixels.isPicking)
    }

    @Test func colorsComeFromPicturesInTheScene() async throws {
        let editor = editor(), references = editor.references!, reference = try await add(Self.quarters(400, 400), to: editor), size = editor.canvasFrame.size
        editor.mode = .pixel
        references.update(reference.id) { $0.stand = PictureStand(foot: SIMD3(0, -1, -0.5), size: SIMD2(4, 4)) }
        references.selection = nil
        editor.pixels.paintsOnModel = true
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.2, pitch: 0.1, distance: 12)
        func touch(_ place: SIMD3<Float>) throws -> CanvasTouch {
            CanvasTouch(location: try #require(editor.camera.project(place, in: size)), size: size, camera: editor.camera)
        }
        let green = try touch(SIMD3(1, 2, -0.5)), cube = try touch(SIMD3(0, 0.5, 0.5)), pixels = editor.pixels!
        // A finger that moves turns the view, unless a color is being picked. One that rests picks.
        #expect(!pixels.canGrab(green) && references.canPick(green) && !references.canPick(cube))
        pixels.beginStroke(green)
        #expect(pixels.isPicking && pixels.loupe?.color == Self.green)
        pixels.cancelStroke()
        _ = pixels.menu(green)
        #expect(pixels.color == Self.green && !pixels.isPicking)
        pixels.isPicking = true
        #expect(pixels.canGrab(green))
        pixels.tap(try touch(SIMD3(-1, 2, -0.5)))
        #expect(pixels.color == Self.red)
    }

    // MARK: Views

    /// Looks again at the very moment that a change is announced, and so still sees what was there before.
    private final class HastyView {
        private let references: ReferenceController
        private(set) var cards = 0

        init(_ references: ReferenceController) {
            self.references = references
            look()
        }

        private func look() {
            withObservationTracking {
                MainActor.assumeIsolated {
                    _ = references.waiting
                    cards = references.cards.count
                }
            } onChange: { [weak self] in MainActor.assumeIsolated { self?.look() } }
        }
    }

    /// SwiftUI does that when something else has changed before an animation. Nobody would ever see the first card then, if it was the
    /// last thing to change.
    @Test func theFirstCardIsNeverMissed() async throws {
        let editor = editor(), view = HastyView(editor.references)
        _ = try await add(Self.quarters(4, 4), to: editor)
        #expect(view.cards == 1)
    }

    // MARK: Speed

    /// What pictures cost: opening a project with ten large ones, reading a photo from a phone, and drawing with them. Set TILE3D_SPEED to measure.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil)) func speed() async throws {
        func report(_ what: String, _ time: Duration) { print("SPEED | \(what): \((time / .milliseconds(1)).formatted(.number.precision(.fractionLength(1)))) ms") }
        func measure(_ what: String, _ work: () async throws -> Void) async rethrows {
            var times: [Duration] = []
            for _ in 0..<9 {
                let start = ContinuousClock.now
                try await work()
                times.append(ContinuousClock.now - start)
            }
            report(what, times.sorted()[4])
        }
        var photo = PixelImage(width: 8064, height: 6048, fill: Self.green), state: UInt64 = 7
        photo.edit { out in
            for index in stride(from: 0, to: out.count, by: 3) {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                out[index] = RGBA(r: UInt8(state >> 40 & 0x3F), g: UInt8(index / 200_000), b: UInt8(state >> 48 & 0x3F), a: 255)
            }
        }
        let data = try Self.encoded(photo, .jpeg, orientation: 6), project = Look.hills(tiles: 20_000)
        let (reference, picture) = try #require(await Reference.make(from: data))
        await measure("reading a photo with 48 megapixels") { _ = await Reference.make(from: data) }
        await measure("unpacking the saved one of \(reference.picture.count / 1000) KB") { _ = await ReferencePicture.open(reference.picture) }
        for count in [0, 10] {
            let references = (0..<count).map { _ in Reference(width: reference.width, height: reference.height, picture: reference.picture) }
            let url = URL.temporaryDirectory.appending(path: "\(UUID()).tile3d", directoryHint: .isDirectory)
            _ = try ProjectPackage.write(SavedProject(project: project, references: references), to: url)
            await measure("opening a project with \(count) pictures") {
                let file = ProjectFile(url)
                #expect(await file.openProject())
                let session = ProjectSession(file: file, item: ProjectItem(url: url, modified: .now))
                #expect(session.file.document.references.count == count)
            }
        }
        var frame = Look.frame(project, Look.camera(project))
        frame.overlay.showsGrid = true
        let device = try #require(RenderPipelines.shared?.device), texture = try #require(await picture.texture(on: device))
        for count in [0, 1, 4] {
            frame.references = (0..<count).map { StandingPicture(stand: PictureStand(foot: SIMD3(0, 0, Float(-$0 * 8)), size: SIMD2(80, 60)), texture: texture, opacity: 0.8, hasHardPixels: false) }
            try await measure("turning 20000 tiles with \(count) pictures in the scene") {
                frame.camera.yaw += 0.03
                let commands = try Look.encode(frame, detail: ImageDetail(isFine: false)).commands
                commands.commit()
                await commands.completed()
            }
        }
        await measure("colors for the magnifier") { _ = picture.colors(around: 700, 900, step: 7, count: 9) }
    }
}
