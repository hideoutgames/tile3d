import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

extension Look {
    /// The places on the tile set that look as if they gave off light, tile by tile.
    private static let lights: [PixelRect] = [
        PixelRect(x: 50, y: 178, width: 12, height: 12), PixelRect(x: 66, y: 98, width: 12, height: 8), PixelRect(x: 36, y: 338, width: 8, height: 12),
        PixelRect(x: 104, y: 296, width: 8, height: 8), PixelRect(x: 112, y: 336, width: 16, height: 16), PixelRect(x: 0, y: 384, width: 48, height: 16),
        PixelRect(x: 32, y: 432, width: 16, height: 9), PixelRect(x: 112, y: 432, width: 4, height: 6), PixelRect(x: 0, y: 480, width: 24, height: 8),
        PixelRect(x: 80, y: 208, width: 16, height: 16)
    ]

    /// Lets lamps, lit windows, fire and lava of a template shine.
    static func lit(_ project: Project, _ strength: UInt8 = 255) -> Project {
        var project = project
        for index in project.sheets.indices where project.sheets[index].width == 128 && project.sheets[index].height == 512 {
            let colors = project.sheets[index].composite
            project.sheets[index].updateGlow { glow in
                for area in lights {
                    for y in area.y..<area.maxY {
                        for x in area.x..<area.maxX {
                            let lab = colors[x, y].lab
                            if colors[x, y].a > 0, lab.x > 0.66, lab.z > 0.05 || lab.x > 0.93 { glow[x, y] = .glow(strength) }
                        }
                    }
                }
            }
        }
        return project
    }

    /// Two lava pools between stones, with a bridge.
    static func lava() -> Project {
        var project = Project.tileSet()
        project.layers = [ModelLayer(name: "Lava")]
        let sheet = project.sheets[0].id
        func block(_ x: Int, _ y: Int, _ z: Int, _ column: Int, _ row: Int) {
            project.layers[0].mesh.addBlock(at: SIMD3(Float(x), Float(y), Float(z)), size: 1, uv: { _ in tile(column, row) }, sheet: sheet)
        }
        for x in -5..<6 {
            for z in -5..<6 {
                let isPool = abs(x) < 4 && abs(z) < 4 && z != 0
                block(x, 0, z, isPool ? 5 : 4, isPool ? 13 : 0)
                if !isPool { block(x, 1, z, 4, 0) }
            }
        }
        for (x, z, height) in [(-5, -5, 3), (5, -5, 4), (-5, 5, 1), (4, -5, 2), (-2, -5, 1), (5, 2, 1)] { for y in 2...height + 1 { block(x, y, z, 4, 0) } }
        return project
    }

    /// A lantern on a plain floor, with a wall and a few blocks around it.
    static func lantern() -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        func block(_ corner: SIMD3<Float>, _ size: Float, _ column: Int, _ row: Int) {
            project.layers[0].mesh.addBlock(at: corner, size: size, uv: { _ in tile(column, row) }, sheet: sheet)
        }
        for x in -4..<4 { for y in 0..<3 { block(SIMD3(Float(x), Float(y), -3), 1, 1, 6) } }
        block(SIMD3(-0.25, 0.75, -0.25), 0.5, 5, 1)
        block(SIMD3(-0.125, 0.5, -0.125), 0.25, 4, 6)
        block(SIMD3(-0.125, 0.25, -0.125), 0.25, 4, 6)
        block(SIMD3(-0.125, 0, -0.125), 0.25, 4, 6)
        block(SIMD3(1.5, 0, 0.5), 1, 2, 2)
        block(SIMD3(-2.75, 0, -0.5), 1, 7, 1)
        block(SIMD3(-1.5, 0, 1.75), 0.75, 0, 2)
        project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 80, y: 16, width: 16, height: 16)))
        return project
    }
}

extension Look {
    /// The corner of a cellar with two torches. Their fire flickers, and gives off light when it is `lit`.
    static func torches(lit: Bool) -> Project {
        var project = Project.tileSet()
        project.layers = [ModelLayer(name: "Cellar")]
        let sheet = project.sheets[0].id, fire = Waterside.fire
        func block(_ corner: SIMD3<Float>, _ column: Int, _ row: Int, size: SIMD3<Float> = SIMD3(1, 1, 1)) {
            var part = Mesh()
            part.addBlock(at: .zero, size: 1, uv: { _ in tile(column, row) }, sheet: sheet)
            part.updateVertices(part.vertices.indices) { $1.position = $1.position * size + corner }
            project.layers[0].mesh.append(part)
        }
        for x in -4..<3 { for z in -3..<4 { block(SIMD3(Float(x), -1, Float(z)), 4, 0) } }
        for y in 0..<3 {
            for x in -4..<3 { block(SIMD3(Float(x), Float(y), -4), 4, 0) }
            for z in -4..<4 where !(z == 1 && y < 2) { block(SIMD3(-5, Float(y), Float(z)), 4, 0) }
        }
        block(SIMD3(1, 0, -3), 2, 2)
        block(SIMD3(-4, 0, 2.5), 2, 2)
        for place in [SIMD3<Float>(-1, 0, -1.5), SIMD3(-3.2, 0, 0.4)] {
            block(place - SIMD3(0.09, 0, 0.09), 4, 6, size: SIMD3(0.18, 1.1, 0.18))
            for (dx, dz) in [(Float(0.4), Float(0.4)), (0.4, -0.4)] {
                let low = place + SIMD3(0, 1.05, 0)
                project.layers[0].mesh.setFace(
                    [low + SIMD3(-dx, 0, -dz), low + SIMD3(dx, 0, dz), low + SIMD3(dx, 0.95, dz), low + SIMD3(-dx, 0.95, -dz)], uv: Waterside.uv(fire), sheet: sheet)
            }
        }
        if lit {
            let colors = project.sheets[0].composite
            project.sheets[0].updateGlow { glow in
                for y in fire.y..<fire.maxY { for x in fire.x..<fire.maxX where colors[x, y].a > 0 { glow[x, y] = .glow(255) } }
            }
        }
        project.animate(fire, onSheet: 0, with: .flicker)
        return project
    }
}

@MainActor
@Suite(.enabled(if: Look.folder != nil), .serialized)
struct GlowPictures {
    private func scene(_ scene: StarterScene) throws -> Project { try #require(scene.open()) }

    private func camera(_ project: Project, yaw: Float = 0.6, pitch: Float = 0.4, closer: Float = 1.5) -> OrbitCamera {
        var camera = OrbitCamera(yaw: yaw, pitch: pitch)
        if let bounds = project.sceneBounds { camera.frame(bounds) }
        camera.distance /= closer
        return camera
    }

    private func canvas(_ project: Project, _ camera: OrbitCamera, night: Float, dark: Bool = false, grid: Bool = true, _ name: String) throws {
        var frame = Look.frame(project, camera, dark: dark)
        frame.colors = CanvasColors(UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).at(night: night)
        frame.night = night
        frame.overlay.showsGrid = grid
        try Look.save(Look.canvas(frame), "glow-\(name)")
    }

    @Test func cottage() throws {
        let plain = try scene(.cottage), lit = Look.lit(plain), camera = camera(plain)
        try canvas(plain, camera, night: 0, "cottage-day-plain")
        try canvas(lit, camera, night: 0, "cottage-day")
        try canvas(lit, camera, night: 0, dark: true, "cottage-day-dark")
        try canvas(plain, camera, night: 1, "cottage-night-plain")
        try canvas(lit, camera, night: 1, "cottage-night")
        var close = camera
        close.target = SIMD3(-1.2, 1.6, 1)
        close.distance = 7
        try canvas(lit, close, night: 1, "cottage-night-close")
        close.distance = 2.4
        close.target = SIMD3(1.4, 1.8, -0.2)
        try canvas(lit, close, night: 1, "cottage-night-window")
    }

    @Test func others() throws {
        for (name, scene, yaw, pitch) in [("room", StarterScene.room, Float(0.785), Float(0.6)), ("tower", .tower, 0.6, 0.35), ("island", .island, 0.6, 0.4)] {
            let lit = Look.lit(try self.scene(scene))
            try canvas(lit, camera(lit, yaw: yaw, pitch: pitch), night: 1, "\(name)-night")
            try canvas(lit, camera(lit, yaw: yaw, pitch: pitch), night: 0, "\(name)-day")
        }
    }

    /// Projects to open in the simulator: the cottage with everything dark, and the same with its lights on.
    @Test func projects() throws {
        let cottage = try scene(.cottage)
        for (name, project) in [("Glow Cottage", cottage), ("Glow Cottage Lit", Look.lit(cottage)), ("Glow Room", Look.lit(try scene(.room))), ("Glow Lava", Look.lit(Look.lava())), ("Glow Torch", Look.torches(lit: false))] {
            try ProjectPackage.write(project).write(to: #require(Look.folder).appending(path: "\(name).tile3d"), options: .atomic, originalContentsURL: nil)
        }
    }

    /// Fire that flickers and shines: some moments on the canvas, and in the pictures of a GIF.
    @Test func torches() throws {
        let project = Look.torches(lit: true), camera = camera(project, yaw: 0.6, pitch: 0.42, closer: 1.55), sheet = project.sheets[0].id
        for picture in [0, 2, 5] {
            var frame = Look.frame(project, camera)
            frame.colors = CanvasColors(UITraitCollection(userInterfaceStyle: .light)).at(night: 1)
            (frame.night, frame.pictures) = (1, [sheet: [picture]])
            try Look.save(Look.canvas(frame), "glow-torch-\(picture)")
        }
        var close = camera
        (close.target, close.distance) = (SIMD3(-1, 1.3, -1.5), 3.2)
        for picture in [1, 4] {
            var frame = Look.frame(project, close)
            (frame.night, frame.pictures) = (1, [sheet: [picture]])
            try Look.save(try #require(Renderer.pictures?.picture(of: frame, width: 600, height: 600, background: RGBA(r: 24, g: 28, b: 48, a: 255))), "glow-torch-close-\(picture)")
        }
    }

    /// What light costs in a large model and in a small one with many lamps, next to the same scene without any.
    @Test func speed() throws {
        var lines: [String] = []
        func measure(_ name: String, _ project: Project, night: Float, camera: OrbitCamera, _ change: (inout SceneFrame) -> Void) throws {
            var frame = Look.frame(project, camera), gpu: [Double] = [], cpu: [Double] = []
            frame.night = night
            frame.overlay.showsGrid = true
            for _ in 0..<40 {
                change(&frame)
                let start = ContinuousClock.now
                let commands = try Look.encode(frame, detail: ImageDetail(isFine: false)).commands
                cpu.append((ContinuousClock.now - start) / .milliseconds(1))
                commands.commit()
                commands.waitUntilCompleted()
                gpu.append((commands.gpuEndTime - commands.gpuStartTime) * 1000)
            }
            func text(_ values: [Double]) -> String { values.sorted()[values.count / 2].formatted(.number.precision(.fractionLength(2))) }
            lines.append("\(name): graphics \(text(gpu)) ms, processor \(text(cpu)) ms")
        }
        let hills = Look.hills(tiles: 20_000), room = try scene(.room)
        var field = hills
        // One tile of the sheet, which shows on every sixteenth tile of the ground.
        field.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 22, y: 22, width: 6, height: 6)))
        for (name, project, camera) in [("20000 tiles", hills, Look.camera(hills)), ("room", room, camera(room))] {
            let lit = name == "room" ? Look.lit(project) : field
            try measure("\(name), turning, dark sheet", project, night: 0, camera: camera) { $0.camera.yaw += 0.03 }
            try measure("\(name), turning, by day", lit, night: 0, camera: camera) { $0.camera.yaw += 0.03 }
            try measure("\(name), turning, at night", lit, night: 1, camera: camera) { $0.camera.yaw += 0.03 }
            try measure("\(name), moving a point, dark sheet", project, night: 0, camera: camera) { $0.project.objects[0].layers[0].mesh.updateVertices([0]) { $1.position.y += 0.01 } }
            try measure("\(name), moving a point, at night", lit, night: 1, camera: camera) { $0.project.objects[0].layers[0].mesh.updateVertices([0]) { $1.position.y += 0.01 } }
            var strength: UInt8 = 100
            try measure("\(name), painting light, at night", lit, night: 1, camera: camera) { frame in
                strength += 1
                frame.project.sheets[0].setGlow(strength, of: PixelMask(PixelRect(x: 22, y: 22, width: 6, height: 6)))
            }
        }
        try lines.joined(separator: "\n").write(to: #require(Look.folder).appending(path: "glow-speed.txt"), atomically: true, encoding: .utf8)
    }

    /// The picture of the night in the README, with the sky that the app has in dark mode.
    @Test func night() throws {
        let size = CGSize(width: 1000, height: 430), scene = SkyScene()
        scene.isDark = true
        let sky = Sky(worlds: [
            .init(scene: .cottage, center: CGPoint(x: 505, y: 232), size: 318), .init(scene: .island, center: CGPoint(x: 178, y: 226), size: 268),
            .init(scene: .tower, center: CGPoint(x: 822, y: 214), size: 292)
        ], clouds: [
            .init(start: CGPoint(x: 330, y: 66), size: 130, speed: 0, depth: 2.4), .init(start: CGPoint(x: 950, y: 92), size: 150, speed: 0, depth: 2.2),
            .init(start: CGPoint(x: 676, y: 372), size: 170, speed: 0, depth: 1.8), .init(start: CGPoint(x: 330, y: 392), size: 130, speed: 0, depth: 2.6)
        ])
        var frame = scene.frame(of: sky, size: size, time: 0, turn: 0, colors: Look.colors())
        frame.project = Look.lit(frame.project)
        frame.night = 1
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 1600, height: 688)), height = picture.height
        var night = picture
        night.recolor(PixelMask(picture.bounds)) { _, y, old in
            let color = simd_mix(SIMD3<Float>(0.03, 0.045, 0.13), SIMD3(0.17, 0.21, 0.38), SIMD3(repeating: Float(y) / Float(height))) * 255
            return old.over(RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255))
        }
        try Look.save(night, "Night")
    }

    /// Everything that helps with the work has to be easy to see at night: the grid, collisions, handles and the outline of what is selected.
    @Test func helpers() throws {
        let settings = CanvasSettings.shared, size = CGSize(width: 1210, height: 834)
        defer { (settings.isNight, settings.showsVerticalGrid) = (false, false) }
        settings.showsCollisions = true
        for name in ["handles", "collision", "edges"] {
            let editor = Editor(document: ProjectDocument(project: Look.lit(try scene(.cottage))))
            editor.mode = .model
            editor.camera = camera(editor.project, closer: 1.3)
            editor.addCollision(.automatic, to: editor.project.activeObjectID)
            editor.modeling.tool = .select
            switch name {
            case "handles": editor.modeling.select(layers: [editor.project.layers.first { $0.name == "Roof" }!.id])
            case "edges": (settings.showsVerticalGrid, editor.activeLayerID) = (true, editor.project.layers.first { $0.name == "House" }?.id)
            default: break
            }
            for night in [false, true] {
                settings.isNight = night
                let frame = editor.sceneFrame(camera: editor.camera, colors: Look.colors(dark: night), size: size, isPreview: false)
                try Look.save(Look.canvas(frame), "glow-helpers-\(name)-\(night ? "night" : "day")")
            }
        }
    }

    /// What Export shows for a picture without a background and for pixel art.
    @Test func frames() async throws {
        let size = CGSize(width: 1210, height: 834)
        for isPixelated in [false, true] {
            let editor = Editor(document: ProjectDocument(project: Look.lit(try scene(.cottage)))), export = editor.export!
            editor.mode = .export
            editor.camera = camera(editor.project, closer: 1.2)
            export.kind = .picture
            (export.render.background, export.render.isNight, export.render.isPixelated) = (.none, true, isPixelated)
            export.place(CGRect(x: 60, y: 90, width: 700, height: 700), in: size)
            try await Task.sleep(for: .milliseconds(450))
            try Look.save(Look.canvas(editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: size, isPreview: false)), "glow-frame-\(isPixelated ? "pixels" : "smooth")")
        }
    }

    /// Pictures and animations without a background, on top of a dark and a bright one.
    @Test func clear() async throws {
        let renderer = try #require(Renderer.pictures), lit = Look.lit(try scene(.cottage))
        var frame = Look.frame(lit, camera(lit, closer: 1.15))
        frame.night = 1
        func save(_ image: PixelImage, _ name: String) throws {
            for (place, color) in [("dark", RGBA(r: 30, g: 34, b: 62, a: 255)), ("bright", RGBA(r: 236, g: 236, b: 240, a: 255))] {
                var shown = image
                shown.recolor(PixelMask(image.bounds)) { _, _, old in old.over(color) }
                try Look.save(shown, "glow-clear-\(name)-\(place)")
            }
        }
        for (name, style, side, scale) in [
            ("smooth", PictureStyle(fadesShadows: true), 768, 1), ("pixels", PictureStyle(isPixelated: true, fadesShadows: true), 128, 6),
            ("hard", PictureStyle(isPixelated: true, fadesShadows: true, hasHardEdges: true), 128, 6),
            ("filled", PictureStyle(background: .gradient(RGBA(r: 9, g: 14, b: 38, a: 255), RGBA(r: 45, g: 60, b: 104, a: 255)), isPixelated: true), 128, 6)
        ] {
            let image = Renderer.image(from: try await renderer.texture(of: frame, style: style, width: side, height: side, scale: scale))
            try save(image, name)
        }
        // The same on a floor.
        var lantern = Look.frame(Look.lantern(), camera(Look.lantern(), yaw: 0.5, pitch: 0.55, closer: 1.2))
        lantern.night = 1
        let style = PictureStyle(background: .color(RGBA(r: 24, g: 28, b: 48, a: 255)), isPixelated: true)
        try save(Renderer.image(from: try await renderer.texture(of: lantern, style: style, width: 128, height: 128, scale: 6)), "lantern")
        for (name, style, side, scale) in [
            ("gif", PictureStyle(fadesShadows: true), 480, 1), ("gif-hard", PictureStyle(fadesShadows: true, hasHardEdges: true), 480, 1),
            ("gif-pixels", PictureStyle(isPixelated: true, fadesShadows: true), 120, 4), ("gif-pixels-hard", PictureStyle(isPixelated: true, fadesShadows: true, hasHardEdges: true), 120, 4)
        ] {
            let image = Renderer.image(from: try await renderer.texture(of: frame, style: style, width: side, height: side))
            var writer = GIFWriter(size: PixelSize(width: side, height: side), scale: scale, palette: GIFPalette(samples: [image]), hasClearPixels: true)
            writer.add(image, hundredths: 7)
            let source = try #require(CGImageSourceCreateWithData(writer.finish() as CFData, nil)), read = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            try save(try #require(UIImage(cgImage: read).pngData().flatMap(PixelImage.init(data:))), name)
        }
    }

    @Test func lamps() throws {
        for (name, project) in [("lava", Look.lava()), ("lantern", Look.lantern())] {
            let lit = name == "lava" ? Look.lit(project) : project
            for night in [Float(0), 1] { try canvas(lit, camera(lit, yaw: 0.5, pitch: 0.55, closer: 1.4), night: night, "\(name)-\(night > 0 ? "night" : "day")") }
        }
    }
}
