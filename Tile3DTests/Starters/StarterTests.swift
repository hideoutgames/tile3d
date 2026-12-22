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
        case .cottage: Scene.cottage()
        case .tower: Scene.tower()
        case .island: Scene.island()
        case .room: Room.project()
        case .hero: Hero.project()
        }
    }

    private func build(_ object: StarterObject) -> Project {
        var project = Scene.project(object.rawValue, [Thing(String(localized: object.title), Piece.object(object))])
        project.objects[0].origin = project.objects[0].foot ?? .zero
        return project
    }

    // MARK: Checks

    /// Every pixel is a square of the same size. These are not done yet.
    private static let uneven: Set<String> = [
        "cottage Barrel", "cottage Blossom Tree", "cottage Bush", "cottage Bush 2", "cottage Cottage", "cottage Fence", "cottage Lamp", "cottage Land", "cottage Rock", "cottage Tree",
        "tower Barrel", "tower Lamp", "tower Land", "tower Pine", "tower Rock", "tower Rock 2", "tower Tower",
        "island Boat", "island Chest", "island Island", "island Palm", "island Palm 2", "island Rock", "island Rock 2",
        "room Chest", "room Fireplace", "room Plant",
        "barrel Barrel", "blossomTree Blossom Tree", "bush Bush", "campfire Campfire", "chest Chest", "cloud Cloud", "fence Fence", "lamp Lamp",
        "log Log", "mushroom Mushroom", "pine Pine", "pot Plant", "pumpkin Pumpkin", "rock Rock", "tree Tree"
    ]

    @Test(arguments: StarterScene.allCases) func sceneIsClean(_ scene: StarterScene) throws { try check(build(scene), scene.rawValue) }

    @Test(arguments: StarterObject.allCases) func objectIsClean(_ object: StarterObject) throws { try check(build(object), object.rawValue) }

    private func check(_ project: Project, _ name: String) throws {
        let sheets = Dictionary(uniqueKeysWithValues: project.sheets.map { ($0.id, $0) })
        #expect(Set(project.objects.map(\.name)).count == project.objects.count)
        for object in project.objects {
            let bounds = try #require(object.bounds), origin = object.origin
            #expect(origin.x >= bounds.min.x && origin.x <= bounds.max.x && origin.z >= bounds.min.z && origin.z <= bounds.max.z, "\(name) \(object.name) stands beside itself")
        }
        #expect(project.allLayers.reduce(0) { $0 + $1.mesh.faces.count } < 2500, "\(name) has too many tiles for an iPad")
        for object in project.objects where !Self.uneven.contains("\(name) \(object.name)") {
            for layer in object.layers {
                let uneven = layer.mesh.faces.indices.filter { !PixelShape(layer.mesh, $0).isSquare }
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
        if let folder = Self.resources { try StarterFile.write(project).write(to: folder.appending(path: "\(name).\(StarterFile.pathExtension)")) }
        if Self.pictures != nil { try draw(project, name) }
    }

    @Test func filesAreUpToDate() throws {
        guard Self.resources == nil else { return }
        for scene in StarterScene.allCases {
            let saved = try #require(scene.open(), "\(scene.rawValue) is missing")
            expectSame(saved, build(scene), scene.rawValue)
        }
        for object in StarterObject.allCases {
            let saved = try #require(object.open(), "\(object.rawValue) is missing")
            expectSame(saved, build(object), object.rawValue)
        }
    }

    private func expectSame(_ saved: Project, _ built: Project, _ name: String) {
        #expect(saved.objects.map(\.name) == built.objects.map(\.name) && saved.objects.map(\.origin) == built.objects.map(\.origin), "\(name) has changed")
        #expect(saved.allLayers.map(\.mesh.faces) == built.allLayers.map(\.mesh.faces), "\(name) has changed")
    }

    // MARK: Pictures

    /// The picture at the top of the README.
    @Test(.enabled(if: StarterTests.pictures != nil)) func drawBanner() throws {
        let size = CGSize(width: 1000, height: 420)
        let sky = Sky(worlds: [
            .init(scene: .cottage, center: CGPoint(x: 500, y: 205), size: 330), .init(scene: .island, center: CGPoint(x: 190, y: 250), size: 220),
            .init(scene: .tower, center: CGPoint(x: 815, y: 225), size: 270)
        ], clouds: [
            .init(start: CGPoint(x: 300, y: 70), size: 150, speed: 0, depth: 2.4), .init(start: CGPoint(x: 70, y: 80), size: 110, speed: 0, depth: 3),
            .init(start: CGPoint(x: 930, y: 60), size: 170, speed: 0, depth: 2.2), .init(start: CGPoint(x: 665, y: 345), size: 190, speed: 0, depth: 1.8),
            .init(start: CGPoint(x: 330, y: 385), size: 140, speed: 0, depth: 2.6), .init(start: CGPoint(x: 690, y: 50), size: 90, speed: 0, depth: 3.4)
        ])
        let frame = SkyScene().frame(of: sky, size: size, time: 0, turn: 0, colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 2000, height: 840))
        // The same sky as in the app, from top to bottom.
        var banner = PixelImage(width: picture.width, height: picture.height)
        banner.edit { pixels in
            for y in 0..<picture.height {
                let t = Float(y) / Float(picture.height), color = simd_mix(SIMD3<Float>(0.70, 0.85, 0.96), SIMD3(0.93, 0.96, 0.98), SIMD3(repeating: t)) * 255
                let ground = RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255)
                for x in 0..<picture.width { pixels[y * picture.width + x] = picture[x, y].over(ground) }
            }
        }
        try banner.pngData.write(to: Self.pictures!.appending(path: "banner.png"))
    }

    /// From the front, the back and above.
    private func draw(_ project: Project, _ name: String) throws {
        let project = project.merged()
        guard let folder = Self.pictures, let bounds = project.bounds else { return }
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
