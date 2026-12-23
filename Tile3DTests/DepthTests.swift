import CoreGraphics
import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// Blur and fog in finished pictures.
@MainActor
struct DepthTests {
    private static let red = RGBA(r: 200, g: 40, b: 40, a: 255), white = RGBA(r: 240, g: 240, b: 240, a: 255), black = RGBA(r: 24, g: 24, b: 28, a: 255)

    /// Upright boards that face the camera, one behind the other. Each has a color, a distance from the middle and a place across.
    private static func boards(_ boards: [(color: RGBA, z: Float, x: ClosedRange<Float>)], height: Float = 2) -> Project {
        var sheet = Sheet(name: "", width: 16 * boards.count, height: 16, tileSize: 16)
        for (index, board) in boards.enumerated() { sheet.layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: board.color), x: index * 16, y: 0) }
        var project = Project(layers: [ModelLayer(name: "")], sheets: [sheet], palette: [])
        for (index, board) in boards.enumerated() {
            let (left, right, z) = (board.x.lowerBound, board.x.upperBound, board.z), uv = Waterside.uv(PixelRect(x: index * 16, y: 0, width: 16, height: 16))
            project.layers[0].mesh.setFace([SIMD3(left, 0, z), SIMD3(right, 0, z), SIMD3(right, height, z), SIMD3(left, height, z)], uv: uv, sheet: sheet.id)
        }
        return project
    }

    /// Looks at the boards from the front, with nothing but their own colors.
    private func picture(
        _ project: Project, blur: Float = 0, fog: Float = 0, focus: SIMD3<Float>? = nil, side: Int = 512, detail: Int = 2, _ change: (inout RenderSettings) -> Void = { _ in }
    ) throws -> PixelImage {
        var settings = RenderSettings()
        (settings.isLit, settings.background, settings.blur, settings.fog) = (false, .none, blur, fog)
        change(&settings)
        var plan = RenderPlan(kind: .picture, settings: settings, leader: project.activeObjectID)
        plan.focus = focus.map { PictureFocus(place: $0) }
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8))
        plan.apply(plan.still, to: &frame)
        let result = try #require(Renderer.pictures?.compose(frame, plan.style, width: side, height: side, detail: detail))
        result.commands.waitUntilCompleted()
        #expect(result.commands.error == nil)
        return Renderer.image(from: result.texture)
    }

    /// How many pixels it takes from one side of an edge to the other, along the middle row.
    private func softness(_ image: PixelImage, around x: Int) -> Int {
        let y = image.height / 2, values = (x - 18...x + 18).map { Int(image[$0, y].a) }
        return values.count { $0 > 12 && $0 < 243 }
    }

    // MARK: Settings

    @Test func oldSettingsHaveNeither() throws {
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(RenderSettings())) as? [String: Any])
        for key in ["blurStrength", "fogStrength", "fogColor"] { old[key] = nil }
        let settings = try JSONDecoder().decode(RenderSettings.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(settings == RenderSettings() && settings.blur == 0 && settings.fog == 0 && settings.fogColor == nil)
        var other = RenderSettings()
        (other.blur, other.fog, other.fogColor) = (0.4, 0.7, Self.red)
        #expect(try JSONDecoder().decode(RenderSettings.self, from: JSONEncoder().encode(other)) == other)
    }

    /// Bright fog in a dark night would look like snow, so each time of day keeps its own.
    @Test func dayAndNightHaveTheirOwnFog() {
        var settings = RenderSettings()
        (settings.fog, settings.fogColor) = (0.5, Self.white)
        settings.isNight = true
        #expect(settings.fogColor == nil && settings.fog == 0.5)
        settings.fogColor = Self.black
        settings.isNight = false
        #expect(settings.fogColor == Self.white)
        settings.isNight = true
        #expect(settings.fogColor == Self.black)
    }

    @Test func onlyPicturesAndVideosHaveDepth() {
        var settings = RenderSettings()
        (settings.blur, settings.fog) = (0.6, 0.6)
        func depth(_ kind: ExportKind, _ change: (inout RenderSettings) -> Void = { _ in }) -> [Bool] {
            var settings = settings
            change(&settings)
            let plan = RenderPlan(kind: kind, settings: settings)
            var frame = Look.frame(Look.cube(), OrbitCamera())
            plan.apply(plan.still, to: &frame)
            #expect((frame.depth?.blur ?? 0) == plan.blur && (frame.depth?.fog ?? 0) == plan.fog && frame.fog == nil)
            return [plan.blur > 0, plan.fog > 0]
        }
        #expect(depth(.picture) == [true, true] && depth(.video) == [true, true])
        #expect(depth(.sprites) == [false, false] && depth(.model) == [false, false])
        // Pixel art has neither, and the pixels of a GIF without a background cannot fade.
        #expect(depth(.picture) { $0.isPixelated = true } == [false, false])
        #expect(depth(.video) { ($0.videoFormat, $0.background) = (.gif, .none) } == [true, false])
        #expect(depth(.picture) { $0.background = .none } == [true, true])
    }

    // MARK: Blur

    /// The place that is sharp stays exactly as it is, and everything else gets softer the farther away it is.
    @Test func onlyOnePlaceIsSharp() throws {
        let project = Self.boards([(Self.red, 2, -2 ... -1.2), (Self.red, 0, -0.4 ... 0.4), (Self.red, -2, 1.2 ... 2)])
        let sharp = try picture(project), soft = try picture(project, blur: 1, focus: SIMD3(0, 1, 0)), camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8)
        func edge(_ x: Float, _ z: Float) -> Int { Int(camera.project(SIMD3(x, 1, z), in: CGSize(width: 512, height: 512))!.x) }
        for (x, z) in [(Float(-1.2), Float(2)), (0.4, 0), (1.2, -2)] { #expect(softness(sharp, around: edge(x, z)) <= 2) }
        #expect(softness(soft, around: edge(0.4, 0)) <= 2)
        #expect(softness(soft, around: edge(-1.2, 2)) > 8 && softness(soft, around: edge(1.2, -2)) > 8)
        let middle = PixelRect(x: edge(-0.4, 0) - 4, y: 200, width: edge(0.4, 0) - edge(-0.4, 0) + 8, height: 100)
        #expect(soft.cropped(to: middle).pixels == sharp.cropped(to: middle).pixels)
        // Half as much blur is less, and none at all is the picture as it was.
        let half = try picture(project, blur: 0.5, focus: SIMD3(0, 1, 0))
        #expect((2..<softness(soft, around: edge(-1.2, 2))).contains(softness(half, around: edge(-1.2, 2))))
        #expect(try picture(project, blur: 0).pixels == sharp.pixels)
        // Another place gets sharp when somebody chooses it.
        let other = try picture(project, blur: 1, focus: SIMD3(1.6, 1, -2))
        #expect(softness(other, around: edge(1.2, -2)) <= 2 && softness(other, around: edge(0.4, 0)) > 4)
    }

    /// Something sharp in front of something blurred keeps its edge, and none of its color gets into what is behind it.
    @Test(arguments: [false, true]) func sharpEdgesHaveNoHalo(isDark: Bool) throws {
        let wall = isDark ? Self.white : Self.black, post = isDark ? Self.black : Self.white
        let alone = try picture(Self.boards([(wall, -3, -4...4)], height: 4), blur: 1, focus: SIMD3(0, 1, 1))
        let both = try picture(Self.boards([(wall, -3, -4...4), (post, 1, -0.5...0.5)], height: 4), blur: 1, focus: SIMD3(0, 1, 1))
        let camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8), edge = Int(camera.project(SIMD3(0.5, 1, 1), in: CGSize(width: 512, height: 512))!.x)
        func distance(_ a: RGBA, _ b: RGBA) -> Int { max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)), abs(Int(a.a) - Int(b.a))) }
        for y in stride(from: 200, to: 300, by: 7) {
            for x in 2..<40 { #expect(distance(both[edge + x, y], alone[edge + x, y]) <= 2, "\(x) pixels beside the edge") }
            for x in 2..<20 { #expect(distance(both[edge - x, y], post) <= 1) }
        }
    }

    /// What is closer than the sharp place spreads over it, and lets it shine through at its own edge.
    @Test func thingsInFrontSpreadOverTheRest() throws {
        let project = Self.boards([(Self.white, -1, -4...4), (Self.black, 3, -0.6...0.6)], height: 4), image = try picture(project, blur: 1, focus: SIMD3(0, 1, -1))
        let camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8), edge = Int(camera.project(SIMD3(0.6, 1, 3), in: CGSize(width: 512, height: 512))!.x)
        let row = (edge - 30...edge + 30).map { Int(image[$0, 256].r) }
        #expect(row.first! < 60 && row.last! > 230 && row.allSatisfy { $0 >= 0 })
        // It gets brighter step by step, without a line where the edge was.
        for (a, b) in zip(row, row.dropFirst()) { #expect(b >= a - 1 && b - a < 40) }
        #expect((90...215).contains(row[30]) && row.count { $0 > 60 && $0 < 220 } > 6)
    }

    /// Lamps become bright discs instead of vanishing, because they are brighter than any color.
    @Test func lampsStayBright() throws {
        var project = Self.boards([(Self.black, -2, -4...4), (RGBA(r: 255, g: 200, b: 90, a: 255), -1.9, 0.96...1.04), (Self.red, 2, -2 ... -1)], height: 4)
        func brightest(_ project: Project) throws -> Int {
            let image = try picture(project, blur: 1, focus: SIMD3(-1.5, 1, 2)) { ($0.isLit, $0.hasShadow, $0.isNight) = (true, false, true) }
            return image.pixels.map { (Int($0.r) + Int($0.g)) * Int($0.a) / 255 }.max()!
        }
        let dark = try brightest(project)
        project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 16, y: 0, width: 16, height: 16)))
        #expect(try brightest(project) > dark + 120)
    }

    /// In a video, a lamp out of focus moves by fractions of a pixel from one image to the next. Even a sharp one is never quite the same, because
    /// its edges fall on other pixels. Blur must not add anything to that, and a lamp of a usual size stays calm.
    @Test(arguments: [(Float(0.02), 0.1), (0.08, 0.03)]) func movingLightsStayCalm(size: Float, most: Double) throws {
        var project = Self.boards([(Self.black, -2, -4...4), (RGBA(r: 255, g: 200, b: 90, a: 255), -1.9, 1 - size...1 + size), (Self.red, 2, -2 ... -1)], height: 4)
        project.sheets[0].setGlow(60, of: PixelMask(PixelRect(x: 16, y: 0, width: 16, height: 16)))
        /// All light in the row where the lamp is.
        func light(_ step: Int, blur: Float) throws -> Double {
            var settings = RenderSettings()
            (settings.background, settings.hasShadow, settings.isNight, settings.blur) = (.none, false, true, blur)
            var plan = RenderPlan(kind: .video, settings: settings, leader: project.activeObjectID)
            plan.focus = PictureFocus(place: SIMD3(-1.5, 1, 2))
            // About a third of a pixel per image, so that it crosses the borders of all smaller copies.
            var frame = Look.frame(project, OrbitCamera(target: SIMD3(Float(step) * 0.004, 1, 0), yaw: 0, pitch: 0.001, distance: 8))
            frame.night = 1
            plan.apply(plan.still, to: &frame)
            let result = try #require(Renderer.pictures?.compose(frame, plan.style, width: 512, height: 512))
            result.commands.waitUntilCompleted()
            let image = Renderer.image(from: result.texture)
            return (280..<410).reduce(0) { $0 + pow(Double(image[$1, 256].r) / 255, 2.2) }
        }
        func jump(_ values: [Double]) -> Double { zip(values, values.dropFirst()).map { abs($0 - $1) }.max()! / values.max()! }
        let sharp = jump(try (0..<40).map { try light($0, blur: 0) }), soft = jump(try (0..<40).map { try light($0, blur: 1) })
        #expect(soft < sharp && soft < most, "\(soft) with blur, \(sharp) without")
    }

    /// Large pictures are drawn in pieces. Every pixel is the same as if the whole picture had been drawn in one go.
    @Test func piecesFitTogether() throws {
        let project = Look.lit(try #require(StarterScene.cottage.open())), side = 1300
        func draw(_ largest: Int, isNight: Bool) throws -> PixelImage {
            var settings = RenderSettings()
            (settings.blur, settings.fog, settings.hasOutline, settings.isNight) = (1, 0.4, true, isNight)
            var plan = RenderPlan(kind: .picture, settings: settings, leader: project.activeObjectID)
            plan.focus = FocusFinder().focus(of: project)
            var camera = OrbitCamera(yaw: 0.6, pitch: 0.42)
            camera.frame(try #require(project.sceneBounds))
            camera.distance /= 1.5
            var frame = Look.frame(project, camera)
            frame.night = isNight ? 1 : 0
            plan.apply(plan.still, to: &frame)
            let result = try #require(Renderer.pictures?.compose(frame, plan.style, width: side, height: side, largestBlurredPiece: largest))
            result.commands.waitUntilCompleted()
            return Renderer.image(from: result.texture)
        }
        for isNight in [false, true] {
            // One piece, and then sixteen.
            let whole = try draw(3072, isNight: isNight).pixels, pieces = try draw(1024, isNight: isNight).pixels
            func distance(_ a: RGBA, _ b: RGBA) -> Int { max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b))) }
            let distances = zip(whole, pieces).map(distance)
            // Rounding decides about a few pixels at the edges of tiles.
            #expect(distances.count { $0 > 2 } < distances.count / 2000 && distances.reduce(0, +) < distances.count / 20)
        }
    }

    /// While a model turns, its blur and its fog stay as strong as they are.
    @Test func turningChangesNothing() throws {
        let project = Look.cube(), bounds = try #require(project.sceneBounds), middle = (bounds.min + bounds.max) / 2
        var frames: [(PictureDepth, OrbitCamera)] = []
        for turn in 0..<12 {
            var settings = RenderSettings()
            (settings.blur, settings.fog) = (0.7, 0.7)
            let plan = RenderPlan(kind: .video, settings: settings)
            var frame = Look.frame(project, OrbitCamera(target: middle, yaw: 0.3, pitch: 0.4, distance: 7))
            plan.apply(.init(turn: Float(turn) / 12 * 2 * .pi), to: &frame)
            frames.append((try #require(frame.depth), frame.camera))
        }
        let first = frames[0].0.range(frames[0].1)
        for (depth, camera) in frames {
            #expect(abs(depth.range(camera).middle - first.middle) < 1e-3 && abs(depth.range(camera).reach - first.reach) < 1e-4)
            #expect(abs(depth.focusDistance(camera) - frames[0].0.focusDistance(frames[0].1)) < 1e-3)
        }
    }

    // MARK: Fog

    @Test func farPartsTurnIntoTheBackground() throws {
        let project = Self.boards([(Self.red, 2, -2 ... -1.2), (Self.red, 0, -0.4 ... 0.4), (Self.red, -2, 1.2 ... 2)]), sky = RGBA(r: 120, g: 180, b: 240, a: 255)
        let camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8)
        func colors(_ fog: Float, _ change: (inout RenderSettings) -> Void) throws -> [RGBA] {
            let image = try picture(project, fog: fog, change)
            return [(Float(-1.6), Float(2)), (0, 0), (1.6, -2)].map { x, z in
                let place = camera.project(SIMD3(x, 1, z), in: CGSize(width: 512, height: 512))!
                return image[Int(place.x), Int(place.y)]
            }
        }
        func plain(_ settings: inout RenderSettings) { (settings.background, settings.plainColor) = (.color, sky) }
        #expect(try colors(0, plain) == [Self.red, Self.red, Self.red])
        let full = try colors(1, plain)
        #expect(full[0] == Self.red && full[1].b > Self.red.b + 20 && full[1].b < 200 && abs(Int(full[2].b) - 240) < 24 && abs(Int(full[2].r) - 120) < 24)
        #expect(try colors(0.5, plain)[2].b < full[2].b)
        // With a color of its own, both the model and the background get lost in it.
        let own = try colors(1) { settings in
            plain(&settings)
            settings.fogColor = RGBA(r: 250, g: 160, b: 80, a: 255)
        }
        #expect(own[0] == Self.red && abs(Int(own[2].r) - 250) < 12 && abs(Int(own[2].g) - 160) < 20)
        // Where nothing is behind the model, it fades away.
        let clear = try colors(1) { ($0.background, $0.fogColor) = (.none, Self.white) }
        #expect(clear[0] == Self.red && (90...230).contains(clear[1].a) && clear[2].a < 32)
        #expect(abs(Int(clear[1].r) - Int(Self.red.r)) < 4)
    }

    /// Fog takes the outline away where the model is nearly gone as well, and nowhere else.
    @Test func theOutlineStaysAsLongAsTheModel() throws {
        let project = Self.boards([(Self.red, 2, -2 ... -1.2), (Self.red, 0, -0.4 ... 0.4), (Self.red, -2, 1.2 ... 2)]), green = RGBA(r: 20, g: 220, b: 60, a: 255)
        /// How much of the outline is there, for each of the boards.
        func outlines(_ fog: Float) throws -> [Int] {
            let image = try picture(project, fog: fog) { ($0.background, $0.plainColor, $0.hasOutline, $0.outlineColor) = (.color, Self.white, true, green) }
            return [0..<190, 190..<322, 322..<512].map { columns in
                columns.reduce(0) { sum, x in
                    sum + (0..<512).count { abs(Int(image[x, $0].r) - 20) < 40 && abs(Int(image[x, $0].g) - 220) < 40 && abs(Int(image[x, $0].b) - 60) < 40 }
                }
            }
        }
        let clear = try outlines(0), half = try outlines(0.5), full = try outlines(1)
        #expect(clear.allSatisfy { $0 > 300 })
        #expect(zip(half, clear).allSatisfy { Double($0) > Double($1) * 0.95 })
        #expect(full[0] == clear[0] && Double(full[1]) > Double(clear[1]) * 0.95 && full[2] < clear[2] / 4)
    }

    /// The background itself stays as it is, as long as nobody chooses a color for the fog.
    @Test func fogLeavesTheBackgroundAlone() throws {
        let project = Self.boards([(Self.red, 0, -0.4 ... 0.4)])
        let without = try picture(project) { $0.background = .gradient }, with = try picture(project, fog: 1) { $0.background = .gradient }
        #expect((0..<512).allSatisfy { without[10, $0] == with[10, $0] })
        let own = try picture(project, fog: 1) { ($0.background, $0.fogColor) = (.gradient, Self.black) }
        #expect(own[10, 100] != without[10, 100])
    }

    // MARK: The sharp place

    /// The surface that people see, not the inside of a model or the air of a room.
    @Test func theSharpPlaceIsOnTheSurface() throws {
        let cube = try #require(FocusFinder().focus(of: Look.cube())), bounds = try #require(Look.cube().sceneBounds), size = bounds.max - bounds.min
        #expect(simd_distance(cube.place, (bounds.min + bounds.max) / 2) < 1e-3)
        #expect(cube.front > size.x * 0.4 && cube.front < size.x * 0.8)
        // A single floor is its own surface.
        let floor = Self.boards([(Self.red, 0, -2...2)])
        #expect(abs(try #require(FocusFinder().focus(of: floor)).front) < 0.6)
        #expect(FocusFinder().focus(of: Project(layers: [ModelLayer(name: "")], sheets: [], palette: [])) == nil)
    }

    private func editor(_ project: Project) async throws -> (Editor, ExportController) {
        let editor = Editor(document: ProjectDocument(project: project)), export = editor.export!
        editor.mode = .export
        export.render = RenderSettings()
        export.render.blur = 1
        export.kind = .picture
        export.place(CGRect(x: 60, y: 80, width: 600, height: 600), in: CGSize(width: 1000, height: 760))
        try await Task.sleep(for: .milliseconds(450))
        return (editor, export)
    }

    @Test func aTapChoosesTheSharpPlace() async throws {
        let (editor, export) = try await editor(Self.boards([(Self.red, 2, -2 ... -1.2), (Self.red, 0, -0.4 ... 0.4), (Self.red, -2, 1.2 ... 2)])), size = CGSize(width: 1000, height: 760)
        func tap(_ place: SIMD3<Float>) throws {
            export.tap(CanvasTouch(location: try #require(editor.camera.project(place, in: size)), size: size, camera: editor.camera))
        }
        #expect(export.focus == nil && export.focusMark == nil)
        try tap(SIMD3(1.6, 1, -2))
        let place = try #require(export.focus)
        #expect(simd_distance(place, SIMD3(1.6, 1, -2)) < 0.02 && export.plan.focus == PictureFocus(place: place) && export.focusMark != nil)
        let point = try #require(export.focusPoint), expected = try #require(editor.camera.project(place, in: size))
        #expect(abs(point.x - expected.x) < 0.5 && abs(point.y - expected.y) < 0.5)
        // It comes back with the project, and undo has nothing to do with it.
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        #expect(memory.focus == place && !editor.canUndo)
        export.focus = nil
        editor.toolMemory = memory
        #expect(export.focus == place)
        // Beside the model, the choice is up to the app again. Outside of the picture, nothing happens.
        export.tap(CanvasTouch(location: CGPoint(x: 900, y: 700), size: size, camera: editor.camera))
        #expect(export.focus == place)
        export.tap(CanvasTouch(location: CGPoint(x: 70, y: 90), size: size, camera: editor.camera))
        #expect(export.focus == nil && export.focusMark != nil && export.plan.focus != nil)
        // Without any blur, there is nothing to choose.
        export.render.blur = 0
        try tap(SIMD3(1.6, 1, -2))
        #expect(export.focus == nil)
    }

    @Test func oldFilesHaveNoSharpPlace() throws {
        let editor = Editor(document: ProjectDocument(project: Look.cube()))
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(editor.toolMemory)) as? [String: Any])
        #expect(old["focus"] == nil)
        old["focus"] = nil
        #expect(try JSONDecoder().decode(ToolMemory.self, from: JSONSerialization.data(withJSONObject: old)).focus == nil)
    }

    /// Through a hole, somebody taps on what is behind it.
    @Test func tapsGoThroughHoles() throws {
        var project = Self.boards([(Self.red, 1, -1...1), (Self.white, -1, -1...1)])
        project.sheets[0].layers[0].image.clear(PixelRect(x: 4, y: 4, width: 8, height: 8))
        let frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0.001, distance: 8)), size = CGSize(width: 400, height: 400)
        #expect(abs(try #require(frame.place(at: CGPoint(x: 200, y: 200), in: size)).z + 1) < 0.01)
        #expect(abs(try #require(frame.place(at: CGPoint(x: 140, y: 200), in: size)).z - 1) < 0.01)
        #expect(frame.place(at: CGPoint(x: 5, y: 5), in: size) == nil)
        // Something that has moved is where it is now.
        var moved = frame
        moved.layerTransforms[project.layers[0].id] = simd_float4x4(translation: SIMD3(0, 0, 0.5))
        #expect(abs(try #require(moved.place(at: CGPoint(x: 140, y: 200), in: size)).z - 1.5) < 0.01)
    }
}
