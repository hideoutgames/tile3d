import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// The starter models are built here and saved into the app.
///
/// To change one, edit its code and run this suite with `TEST_RUNNER_STARTER_RESOURCES` set to the `Starters` folder in
/// the resources. Set `TEST_RUNNER_STARTER_PICTURES` to a folder to get a picture of each model as well.
@MainActor
struct StarterTests {
    nonisolated private static let resources = folder("STARTER_RESOURCES")
    nonisolated private static let pictures = folder("STARTER_PICTURES")

    nonisolated private static func folder(_ name: String) -> URL? {
        ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
    }

    private func build(_ scene: StarterScene) -> Project {
        switch scene {
        case .cottage: Cottage.project()
        case .tower: Tower.project()
        case .island: Island.project()
        case .room: Room.project()
        case .hero: Hero.project()
        }
    }

    // MARK: Checks

    @Test(arguments: StarterScene.allCases) func sceneIsClean(_ scene: StarterScene) throws {
        try check(build(scene), scene.rawValue)
        try save(build(scene), scene.rawValue)
    }

    @Test(arguments: SamplePiece.allCases) func sampleIsClean(_ sample: SamplePiece) throws {
        try check(sample.project, sample.rawValue)
        if sample == .cloud { try save(sample.project, sample.rawValue) }
    }

    private func save(_ project: Project, _ name: String) throws {
        guard let folder = Self.resources else { return }
        try StarterFile.write(project).write(to: folder.appending(path: "\(name).\(StarterFile.pathExtension)"))
    }

    private func check(_ project: Project, _ name: String) throws {
        let sheets = Dictionary(uniqueKeysWithValues: project.sheets.map { ($0.id, $0) })
        #expect(Set(project.objects.map(\.name)).count == project.objects.count)
        for object in project.objects {
            let bounds = try #require(object.bounds), origin = object.origin
            #expect(origin.x >= bounds.min.x && origin.x <= bounds.max.x && origin.z >= bounds.min.z && origin.z <= bounds.max.z, "\(name) \(object.name) stands beside itself")
        }
        #expect(project.allLayers.reduce(0) { $0 + $1.mesh.faces.count } < 2500, "\(name) has too many tiles for an iPad")
        for object in project.objects {
            for layer in object.layers {
                let uneven = layer.mesh.faces.indices.filter { !PixelShape(layer.mesh, $0).isSquare }
                // Every pixel is a square of the same size.
                #expect(uneven.isEmpty, "\(uneven.count) of \(layer.mesh.faces.count) tiles have pixels that are not square: \(name), \(object.name), \(layer.name)")
            }
        }
        for layer in project.allLayers {
            let mesh = layer.mesh
            #expect(!mesh.isEmpty)
            var seen: Set<Set<Int>> = []
            for (index, face) in mesh.faces.enumerated() {
                let sheet = try #require(sheets[face.sheet])
                #expect(seen.insert(Set(face.indices)).inserted, "\(name) \(layer.name) shows a tile twice")
                #expect(mesh.normal(of: index) != .zero, "\(name) \(layer.name) has a tile without a surface")
                let area = face.uvBounds
                #expect(area.min.min() >= 0 && area.max.x <= Float(sheet.width) && area.max.y <= Float(sheet.height))
                // Texture that crosses into the next tile would show a seam there.
                let tile = Float(sheet.tileSize), first = ((area.min + 0.01) / tile).rounded(.down), last = ((area.max - 0.01) / tile).rounded(.down)
                #expect(first == last, "\(name) \(layer.name) shows two tiles on one face, from \(area.min) to \(area.max)")
            }
        }
        if Self.pictures != nil { try draw(project, name) }
    }

    /// Whoever looks at a floating island from below must not see its grass between two pieces of earth.
    @Test(arguments: [(StarterScene.cottage, ["Earth", "Grass"]), (.tower, ["Earth", "Grass"]), (.island, ["Edge"])])
    func groundHasNoCracks(_ scene: StarterScene, _ parts: [String]) {
        let layers = build(scene).allLayers.filter { parts.contains($0.name) }
        #expect(layers.count >= parts.count)
        // Things that stand in the ground are open below, and may end right beside one of its edges.
        let cracks = layers.map(\.mesh).cracks.filter { simd_distance($0.a, $0.b) < 3 * Sculptor.pixel }
        #expect(cracks.map { "\($0.a * 16) \($0.b * 16)" } == [])
    }

    /// A loop ends where it starts, so that nobody can tell where that is.
    @Test(arguments: StarterScene.allCases) func loopsClose(_ scene: StarterScene) {
        for object in build(scene).objects {
            for clip in object.clips where clip.loops {
                for layer in object.layers {
                    // Pixel flames jump from one picture to the next on purpose.
                    guard clip.tracks.first(where: { $0.target == .layer(layer.id) })?.keys.contains(where: { $0.easing == .hold }) != true else { continue }
                    let end = clip.pose(of: .layer(layer.id), at: Double(clip.frameCount) - 0.01), start = clip.pose(of: .layer(layer.id), at: 0)
                    // Whatever is too small to be seen may jump back to where it came from.
                    guard max(end.scale.max(), start.scale.max()) > 0.05 else { continue }
                    #expect(simd_distance(end.translation, start.translation) < 0.02 && simd_distance(end.scale, start.scale) < 0.02, "\(scene.rawValue) \(object.name) \(clip.name) \(layer.name)")
                    #expect((end.rotation.inverse * start.rotation).angle < 0.02, "\(scene.rawValue) \(object.name) \(clip.name) \(layer.name)")
                }
            }
        }
    }

    @Test func filesAreUpToDate() throws {
        guard Self.resources == nil else { return }
        for scene in StarterScene.allCases {
            let saved = try #require(scene.open(), "\(scene.rawValue) is missing")
            expectSame(saved, build(scene), scene.rawValue)
        }
        expectSame(try #require(StarterFile.open("cloud"), "The cloud is missing"), SamplePiece.cloud.project, "cloud")
    }

    private func expectSame(_ saved: Project, _ built: Project, _ name: String) {
        #expect(saved.objects.map(\.name) == built.objects.map(\.name) && saved.objects.map(\.origin) == built.objects.map(\.origin), "\(name) has changed")
        #expect(saved.allLayers.map(\.mesh.faces) == built.allLayers.map(\.mesh.faces), "\(name) has changed")
        #expect(saved.objects.map { $0.clips.map { $0.tracks.map(\.keys) } } == built.objects.map { $0.clips.map { $0.tracks.map(\.keys) } }, "\(name) moves differently")
    }

    // MARK: Pictures

    /// The picture at the top of the README, with the same sky as in the app.
    @Test(.enabled(if: StarterTests.pictures != nil)) func drawBanner() throws {
        let size = CGSize(width: 1000, height: 430)
        let sky = Sky(worlds: [
            .init(scene: .cottage, center: CGPoint(x: 505, y: 232), size: 318), .init(scene: .island, center: CGPoint(x: 178, y: 226), size: 268),
            .init(scene: .tower, center: CGPoint(x: 822, y: 214), size: 292)
        ], clouds: [
            .init(start: CGPoint(x: 330, y: 66), size: 130, speed: 0, depth: 2.4), .init(start: CGPoint(x: 60, y: 62), size: 100, speed: 0, depth: 3),
            .init(start: CGPoint(x: 950, y: 92), size: 150, speed: 0, depth: 2.2), .init(start: CGPoint(x: 676, y: 372), size: 170, speed: 0, depth: 1.8),
            .init(start: CGPoint(x: 330, y: 392), size: 130, speed: 0, depth: 2.6), .init(start: CGPoint(x: 672, y: 62), size: 96, speed: 0, depth: 3.4)
        ])
        let frame = SkyScene().frame(of: sky, size: size, time: 0, turn: 0, colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 1600, height: 688)), height = picture.height, width = picture.width
        var banner = PixelImage(width: width, height: height)
        banner.edit { pixels in
            for y in 0..<height {
                let color = simd_mix(SIMD3<Float>(0.70, 0.85, 0.96), SIMD3(0.93, 0.96, 0.98), SIMD3(repeating: Float(y) / Float(height))) * 255
                let ground = RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255)
                for x in 0..<width { pixels[y * width + x] = picture[x, y].over(ground) }
            }
        }
        try banner.pngData.write(to: Self.pictures!.appending(path: "Banner.png"))
    }

    /// All templates in a row, for the README as well.
    @Test(.enabled(if: StarterTests.pictures != nil)) func drawTemplates() throws {
        let side = 320, scenes = StarterScene.allCases, width = side * scenes.count
        var row = PixelImage(width: width, height: side)
        for (index, scene) in scenes.enumerated() {
            let picture = try #require(Renderer.thumbnail(of: build(scene), size: side))
            row.edit { pixels in
                for y in 0..<side { for x in 0..<side { pixels[y * width + index * side + x] = picture[x, y] } }
            }
        }
        try row.pngData.write(to: Self.pictures!.appending(path: "Templates.png"))
    }

    /// What moves in a clip, at eight moments.
    private func draw(_ clip: Clip, of object: SceneObject, in project: Project, _ name: String) throws {
        let moments = (0..<8).map { Double(clip.frameCount) * Double($0) / 8 }, square = CGSize(width: 400, height: 400)
        var moving = project
        moving.objects = [object]
        moving.activeObjectID = object.id
        moving.layers.removeAll { layer in moments.allSatisfy { clip.pose(of: .layer(layer.id), at: $0).isRest } }
        guard let folder = Self.pictures, let bounds = moving.bounds else { return }
        var camera = OrbitCamera()
        camera.fit(moving.outerPoints(moments.map { moment in { clip.pose(of: $0, at: moment) } }), around: (bounds.min + bounds.max) / 2, into: CGRect(x: 40, y: 40, width: 320, height: 320), of: square)
        for (index, moment) in moments.enumerated() {
            var frame = SceneFrame(project: project.merged(), camera: camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
            frame.apply { clip.pose(of: $0, at: moment) }
            let image = Renderer.pictures?.picture(of: frame, width: 400, height: 400, background: RGBA(r: 222, g: 224, b: 230, a: 255))
            try image?.pngData.write(to: folder.appending(path: "motion-\(name)-\(object.name)-\(clip.name)-\(index).png".replacing(" ", with: "")))
        }
    }

    /// From the front, the back and above, with a list of what everything costs.
    private func draw(_ project: Project, _ name: String) throws {
        if let folder = Self.pictures {
            let lines = project.objects.map { object in "\(object.name): " + object.layers.map { "\($0.name) \($0.mesh.faces.count)" }.joined(separator: ", ") }
            try lines.joined(separator: "\n").write(to: folder.appending(path: "\(name).txt"), atomically: true, encoding: .utf8)
        }
        for object in project.objects { for clip in object.clips { try draw(clip, of: object, in: project, name) } }
        let project = project.merged()
        guard let folder = Self.pictures, let bounds = project.bounds else { return }
        try Renderer.thumbnail(of: project, size: 480)?.pngData.write(to: folder.appending(path: "\(name)-card.png"))
        let side = StarterScene(rawValue: name) == nil ? 480 : 1400
        let square = CGSize(width: side, height: side), area = CGRect(origin: .zero, size: square).insetBy(dx: CGFloat(side) * 0.05, dy: CGFloat(side) * 0.05)
        for (suffix, yaw, pitch) in [("", Float(0.6), Float(0.4)), ("-back", 3.75, 0.35), ("-above", 0.6, 1.2)] {
            var camera = OrbitCamera()
            (camera.yaw, camera.pitch) = (yaw, pitch)
            camera.fit(project.outerPoints([{ _ in .rest }]), around: (bounds.min + bounds.max) / 2, into: area, of: square)
            let frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
            let image = Renderer.pictures?.picture(of: frame, width: side, height: side, background: RGBA(r: 222, g: 224, b: 230, a: 255))
            try image?.pngData.write(to: folder.appending(path: "\(name)\(suffix).png"))
        }
    }
}
