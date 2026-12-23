import Foundation
import simd
import Testing
@testable import Tile3D

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil))
struct MirrorSpeedTests {
    @Test func aMirrorInALargeModel() {
        let editor = Editor(document: ProjectDocument(project: .starter())), size = CGSize(width: 1194, height: 834)
        editor.changeMesh { mesh in
            var builder = MeshBuilder()
            for x in 0..<50 { for z in 0..<50 { builder.addBlocks(at: SIMD3(Float(x) - 25, 0, Float(z) - 25), count: SIMD3(1, 1 + (min(x, 49 - x) * z) % 4, 1), size: 1, uv: { _, _ in [.zero, .zero, .zero, .zero] }, sheet: editor.activeSheet!.id) } }
            mesh = builder.mesh
        }
        let mesh = editor.activeLayer!.mesh, clock = ContinuousClock()
        print("SPEED faces \(mesh.faces.count)")
        func measure(_ name: String, _ count: Int = 5, _ body: () -> Void) {
            let time = clock.measure { for _ in 0..<count { body() } } / count
            print("SPEED \(name): \(time.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2))))")
        }
        measure("middle", 2) { _ = editor.project.activeObject.middle(along: 0, step: 0.5) }
        editor.mirror.axes = [0]
        editor.mirror.isOn = true
        let mirror = editor.mirror.current!
        measure("section") { _ = mesh.section(across: 0, at: mirror.place.x) }
        measure("twins") { _ = Twins(mesh, mirror) }
        let modeling = editor.modeling!
        modeling.tool = .select
        modeling.elementKind = .face
        let top = mesh.faces.indices.max { mesh.center(of: $0).x + mesh.center(of: $0).y < mesh.center(of: $1).x + mesh.center(of: $1).y }!
        modeling.selection = ModelSelection(faces: [top])
        let pull = MirroredPull(mesh, faces: [top], edges: [], along: .up, tile: 1, mirror: mirror), plain = MirroredPull(mesh, faces: [top], edges: [], along: .up, tile: 1, mirror: nil)
        measure("pull step with mirror") { _ = pull.moved(by: SIMD3(0, 0.5, 0)) }
        measure("pull step without") { _ = plain.moved(by: SIMD3(0, 0.5, 0)) }
        let sideways = MirroredPull(mesh, faces: [top], edges: [], along: .right, tile: 1, mirror: mirror)
        measure("pull step in opposite ways") { _ = sideways.moved(by: SIMD3(0.5, 0, 0)) }
        let move = PointMove(mesh, [0], keepsShape: true, mirror: mirror)
        measure("move step") { _ = move.moved { $0 + SIMD3(0, 0.1, 0) } }
        measure("frame") { _ = editor.sceneFrame(camera: editor.camera, colors: Look.colors(dark: false), size: size, isPreview: false) }
    }
}
