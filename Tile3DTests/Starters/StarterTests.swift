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
        case .island: Scene.island()
        case .tower: Scene.tower()
        case .market: Scene.market()
        case .room: Scene.room()
        case .treasure: Treasure.project()
        case .forest: Scene.forest()
        case .hero: Hero.project()
        }
    }

    private func build(_ object: StarterObject) -> Project {
        Scene.project(object.rawValue, [(String(localized: object.title), Piece.object(object))])
    }

    // MARK: Checks

    @Test(arguments: StarterScene.allCases) func sceneIsClean(_ scene: StarterScene) throws { try check(build(scene), scene.rawValue) }

    @Test(arguments: StarterObject.allCases) func objectIsClean(_ object: StarterObject) throws { try check(build(object), object.rawValue) }

    private func check(_ project: Project, _ name: String) throws {
        let sheet = Sheet.tileSet
        for layer in project.layers {
            let mesh = layer.mesh
            #expect(!mesh.isEmpty)
            var seen: Set<Set<Int>> = []
            for (index, face) in mesh.faces.enumerated() {
                #expect(face.sheet == sheet.id)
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
            #expect(saved.layers.map(\.mesh.faces) == build(scene).layers.map(\.mesh.faces), "\(scene.rawValue) has changed")
        }
        for object in StarterObject.allCases {
            let saved = try #require(object.open(), "\(object.rawValue) is missing")
            #expect(saved.layers.map(\.mesh.faces) == build(object).layers.map(\.mesh.faces), "\(object.rawValue) has changed")
        }
    }

    // MARK: Pictures

    private func draw(_ project: Project, _ name: String) throws {
        guard let folder = Self.pictures, let bounds = project.bounds else { return }
        var camera = OrbitCamera()
        camera.frame(bounds)
        camera.distance = simd_distance(bounds.min, bounds.max) / 2 / sin(OrbitCamera.fieldOfView / 2) * 0.95
        for (suffix, yaw, pitch) in [("", Float(0.6), Float(0.4)), ("-back", 3.8, 0.3)] {
            camera.yaw = yaw
            camera.pitch = pitch
            let frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
            let image = Renderer.pictures?.picture(of: frame, width: 480, height: 480, background: RGBA(r: 222, g: 224, b: 230, a: 255))
            try image?.pngData.write(to: folder.appending(path: "\(name)\(suffix).png"))
        }
    }
}
