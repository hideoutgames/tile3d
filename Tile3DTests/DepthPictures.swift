import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// Pictures with blur and fog, for looking at them closely.
@MainActor
@Suite(.enabled(if: Look.folder != nil), .serialized)
struct DepthPictures {
    /// A model with the view that Export would show it in.
    struct Subject {
        var name: String
        var project: Project
        var yaw: Float = 0.6
        var pitch: Float = 0.42
        var closer: Float = 1.3
    }

    static func subjects() throws -> [Subject] {
        func open(_ scene: StarterScene) throws -> Project { Look.lit(try #require(scene.open())) }
        return [
            Subject(name: "cottage", project: try open(.cottage)), Subject(name: "island", project: try open(.island)),
            Subject(name: "room", project: try open(.room), yaw: 0.785, pitch: 0.6), Subject(name: "hero", project: try open(.hero), yaw: 0.45, pitch: 0.15)
        ]
    }

    static func picture(
        _ subject: Subject, blur: Float = 0, fog: Float = 0, night: Bool = false, side: Int = 1024, focus: PictureFocus? = nil, isFlat: Bool = false,
        _ change: (inout RenderSettings) -> Void = { _ in }
    ) throws -> PixelImage {
        var settings = RenderSettings()
        settings.isNight = night
        (settings.blur, settings.fog) = (blur, fog)
        change(&settings)
        var plan = RenderPlan(kind: .picture, settings: settings, leader: subject.project.activeObjectID)
        plan.focus = focus ?? FocusFinder().focus(of: subject.project)
        var camera = OrbitCamera(yaw: subject.yaw, pitch: subject.pitch)
        camera.frame(try #require(subject.project.sceneBounds))
        camera.distance /= subject.closer
        camera.isOrthographic = isFlat
        var frame = Look.frame(subject.project, camera)
        frame.night = plan.isNight ? 1 : 0
        plan.apply(plan.still, to: &frame)
        let result = try #require(Renderer.pictures?.compose(frame, plan.style, width: plan.settings.isPixelated ? 128 : side, height: plan.settings.isPixelated ? 128 : side, scale: plan.settings.isPixelated ? 8 : 1))
        result.commands.waitUntilCompleted()
        #expect(result.commands.error == nil)
        return Renderer.image(from: result.texture)
    }

    @Test func blur() throws {
        for subject in try Self.subjects() {
            for (name, amount) in [("none", Float(0)), ("half", 0.5), ("full", 1)] { try Look.save(Self.picture(subject, blur: amount), "depth-blur-\(subject.name)-\(name)") }
        }
    }

    @Test func fog() throws {
        for subject in try Self.subjects() {
            for (name, amount) in [("none", Float(0)), ("half", 0.5), ("full", 1)] { try Look.save(Self.picture(subject, fog: amount), "depth-fog-\(subject.name)-\(name)") }
        }
    }

    /// Everything together with the other settings.
    @Test func looks() throws {
        let subjects = try Self.subjects(), orange = RGBA(r: 255, g: 176, b: 120, a: 255), white = RGBA(r: 236, g: 240, b: 246, a: 255)
        func save(_ image: PixelImage, _ name: String) throws {
            var shown = image
            shown.recolor(PixelMask(image.bounds)) { x, y, old in old.over((x / 16 + y / 16) & 1 == 0 ? .white : RGBA(r: 214, g: 214, b: 220, a: 255)) }
            try Look.save(shown, "depth-look-\(name)")
        }
        for subject in [subjects[0], subjects[2], subjects[3]] {
            let name = subject.name
            try save(Self.picture(subject, blur: 1) { $0.hasOutline = true }, "\(name)-outline-blur")
            try save(Self.picture(subject, fog: 1) { $0.hasOutline = true }, "\(name)-outline-fog")
            try save(Self.picture(subject, fog: 1) { $0.fogColor = orange }, "\(name)-orange")
            try save(Self.picture(subject, fog: 0.5) { $0.fogColor = white }, "\(name)-white")
            try save(Self.picture(subject, blur: 1) { $0.background = .none }, "\(name)-clear-blur")
            try save(Self.picture(subject, fog: 1) { $0.background = .none }, "\(name)-clear-fog")
            try save(Self.picture(subject, fog: 1) { $0.isPixelated = true }, "\(name)-pixels-fog")
            try save(Self.picture(subject, fog: 1) { ($0.isPixelated, $0.hasOutline, $0.background) = (true, true, .none) }, "\(name)-pixels-clear")
            try save(Self.picture(subject, blur: 1, isFlat: true), "\(name)-flat-blur")
            try save(Self.picture(subject, fog: 1, isFlat: true) { $0.fogColor = orange }, "\(name)-flat-orange")
            try save(Self.picture(subject, blur: 0.7, fog: 0.7, night: true) { $0.fogColor = RGBA(r: 90, g: 104, b: 150, a: 255) }, "\(name)-mist")
            try save(Self.picture(subject, blur: 1, night: true) { ($0.background, $0.hasOutline) = (.none, true) }, "\(name)-clear-night")
        }
    }

    @Test func night() throws {
        for subject in try Self.subjects() {
            for (name, blur, fog) in [("none", Float(0), Float(0)), ("blur", 1, 0), ("fog", 0, 1), ("both", 0.6, 0.6)] {
                try Look.save(Self.picture(subject, blur: blur, fog: fog, night: true), "depth-night-\(subject.name)-\(name)")
            }
        }
    }
}

/// How long blurring takes in the preview and in files, on a model with 20,000 tiles.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil))
struct DepthSpeedTests {
    @Test func previewsStayFluent() throws {
        let project = Look.hills(tiles: 20_000), renderer = try #require(Renderer.pictures), clock = ContinuousClock()
        func milliseconds(_ duration: Duration) -> String { duration.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2))) }
        let finder = FocusFinder()
        print("SPEED finding the sharp place: \(milliseconds(clock.measure { _ = finder.focus(of: project) }))")
        print("SPEED finding it again: \(milliseconds(clock.measure { _ = finder.focus(of: project) }))")
        let focus = finder.focus(of: project)
        for (name, blur, fog, isFine) in [("nothing", Float(0), Float(0), true), ("fog", 0, 1, true), ("blur while turning", 1, 0, false), ("blur at rest", 1, 0, true)] {
            for side in [1000, 1500] {
                var settings = RenderSettings(), graphics: [Double] = [], whole: [Double] = []
                (settings.blur, settings.fog) = (blur, fog)
                var plan = RenderPlan(kind: .picture, settings: settings, leader: project.activeObjectID)
                plan.focus = focus
                let target = try #require(renderer.pipelines.texture(Renderer.colorFormat, width: side, height: side))
                for step in 0..<24 {
                    var camera = OrbitCamera(yaw: 0.6 + Float(step) * 0.01, pitch: 0.5)
                    camera.frame(try #require(project.sceneBounds))
                    var frame = Look.frame(project, camera)
                    plan.apply(plan.still, to: &frame)
                    let start = clock.now, result = try #require(renderer.compose(frame, plan.style, width: side, height: side, detail: 1, isFine: isFine, into: target))
                    result.commands.waitUntilCompleted()
                    graphics.append((result.commands.gpuEndTime - result.commands.gpuStartTime) * 1000)
                    whole.append(Double((clock.now - start).components.attoseconds) / 1e15)
                }
                func middle(_ values: [Double]) -> String { values.sorted()[values.count / 2].formatted(.number.precision(.fractionLength(2))) }
                print("SPEED \(name) at \(side): graphics \(middle(graphics)) ms, everything \(middle(whole)) ms")
            }
        }
        // One image of a video, the way it is written into a file.
        let cottage = Look.lit(try #require(StarterScene.cottage.open()))
        for (name, project) in [("20,000 tiles", project), ("the cottage", cottage)] {
            for (look, blur, fog, isNight) in [("nothing", Float(0), Float(0), false), ("blur", 1, 0, false), ("blur and fog at night", 1, 1, true)] {
                for (width, height) in [(1920, 1080), (3840, 2160)] {
                    var settings = RenderSettings(), whole: [Double] = []
                    (settings.blur, settings.fog, settings.isNight) = (blur, fog, isNight)
                    var plan = RenderPlan(kind: .video, settings: settings, leader: project.activeObjectID)
                    plan.focus = finder.focus(of: project)
                    for step in 0..<9 {
                        var camera = OrbitCamera(yaw: 0.6 + Float(step) * 0.05, pitch: 0.5)
                        camera.frame(try #require(project.sceneBounds))
                        var frame = Look.frame(project, camera)
                        frame.night = isNight ? 1 : 0
                        plan.apply(plan.still, to: &frame)
                        let start = clock.now, result = try #require(renderer.compose(frame, plan.style, width: width, height: height))
                        result.commands.waitUntilCompleted()
                        whole.append(Double((clock.now - start).components.attoseconds) / 1e15)
                    }
                    print("SPEED a video of \(name) with \(look) at \(width) x \(height): \(whole.sorted()[4].formatted(.number.precision(.fractionLength(1)))) ms per image")
                }
            }
        }
        var frame = Look.frame(project, OrbitCamera())
        frame.camera.frame(try #require(project.sceneBounds))
        print("SPEED a tap: \(milliseconds(clock.measure { _ = frame.place(at: CGPoint(x: 500, y: 500), in: CGSize(width: 1000, height: 1000)) }))")
    }
}
