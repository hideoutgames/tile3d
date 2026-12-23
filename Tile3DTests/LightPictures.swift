import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// Renders with lights of their own, for looking at them closely.
@MainActor
@Suite(.enabled(if: Look.folder != nil), .serialized)
struct LightPictures {
    /// A few blocks on a floor with a wall behind them.
    static func stage() -> Project {
        var project = Look.cube()
        let sheet = project.sheets[0].id, face = project.layers[0].mesh.faces[0]
        project.layers[0].mesh = Mesh()
        func block(_ place: SIMD3<Float>) { project.layers[0].mesh.addBlock(at: place, size: 1, uv: { _ in (0..<4).map { face.uv(at: $0) } }, sheet: sheet) }
        for x in -4..<4 {
            for z in -3..<4 { block(SIMD3(Float(x), -1, Float(z))) }
            for y in 0..<4 { block(SIMD3(Float(x), Float(y), -4)) }
        }
        for place in [SIMD3<Float>(-2, 0, -1), SIMD3(-2, 1, -1), SIMD3(1, 0, 0), SIMD3(2, 0, 2)] { block(place) }
        return project
    }

    @Test func lights() throws {
        let house = Look.lit(try #require(StarterScene.cottage.open())), room = Look.lit(try #require(StarterScene.room.open())), stage = Self.stage()
        func save(_ project: Project, _ name: String, yaw: Float = 0.6, pitch: Float = 0.42, _ lights: [RenderLight], _ change: (inout RenderSettings) -> Void = { _ in }) throws {
            var project = project
            project.lights = lights
            for night in [false, true] {
                let subject = DepthPictures.Subject(name: name, project: project, yaw: yaw, pitch: pitch)
                try Look.save(DepthPictures.picture(subject, night: night, side: 640, change), "light-\(name)-\(night ? "night" : "day")")
            }
        }
        let warm = RenderLight.colors[0], cool = RenderLight.colors[1]
        let point = RenderLight(name: "", place: SIMD3(0.5, 2.2, 1.5), color: warm, reach: 3)
        var spot = RenderLight(name: "", place: SIMD3(3, 4.5, 4), cone: 45, color: .white, reach: 6)
        spot.aim(at: SIMD3(-1.5, 1, -0.5))
        try save(stage, "stage-point", [point])
        try save(stage, "stage-spot", [spot])
        try save(stage, "stage-two", [RenderLight(name: "", place: SIMD3(3, 3, 2), color: warm, reach: 3.5), RenderLight(name: "", place: SIMD3(-3.5, 2, 2.5), color: cool, reach: 3)])
        try save(stage, "stage-pixels", [point]) { $0.isPixelated = true }
        try save(stage, "stage-none", [])
        let size = try #require(house.sceneBounds), middle = (size.min + size.max) / 2, reach = simd_length(size.max - size.min) / 2
        try save(house, "house", [RenderLight(name: "", place: middle + SIMD3(0.7, 0.5, 0.7) * reach, color: warm, reach: reach)])
        let inside = try #require(room.sceneBounds), heart = (inside.min + inside.max) / 2, span = simd_length(inside.max - inside.min) / 2
        try save(room, "room", yaw: 0.785, pitch: 0.6, [RenderLight(name: "", place: heart + SIMD3(0.1, 0.25, 0.1) * span, color: warm, reach: span * 0.6)])
    }
}

/// What lights cost with a large model, for an image that moves and for one that stays. Set TILE3D_SPEED to measure.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil), .serialized)
struct LightSpeed {
    @Test func speed() throws {
        var project = Look.hills(tiles: 20_000)
        let bounds = try #require(project.sceneBounds), middle = (bounds.min + bounds.max) / 2, size = simd_length(bounds.max - bounds.min) / 2, renderer = try #require(Renderer())
        var camera = OrbitCamera(yaw: 0.6, pitch: 0.6)
        camera.frame(bounds)
        for count in [0, 1, 3, 8] {
            project.lights = (0..<count).map { index in
                let angle = Float(index) * 0.8
                return RenderLight(name: "", place: middle + SIMD3(cos(angle), 0.6, sin(angle)) * size * 0.6, reach: size * 0.5)
            }
            for (name, isFine, movesLight) in [("still", true, false), ("moving view", false, false), ("moving light", false, true)] {
                var times: [Double] = []
                for step in 0..<9 {
                    var settings = RenderSettings()
                    settings.isNight = true
                    let plan = RenderPlan(kind: .picture, settings: settings, leader: project.activeObjectID)
                    var frame = Look.frame(project, camera)
                    frame.night = 1
                    plan.apply(plan.still, to: &frame)
                    frame.camera.yaw += Float(step) * 0.01
                    if movesLight, !frame.lights.isEmpty { frame.lights[0].place.x += Float(step) * 0.05 }
                    let result = try #require(renderer.compose(frame, plan.style, width: 1000, height: 1000, detail: 1, isFine: isFine))
                    result.commands.waitUntilCompleted()
                    times.append((result.commands.gpuEndTime - result.commands.gpuStartTime) * 1000)
                }
                print("LIGHTS \(count) \(name): \(times.sorted()[4].formatted(.number.precision(.fractionLength(1)))) ms")
            }
        }
    }
}
