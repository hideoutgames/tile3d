import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Tiles that belong together leave nothing open between them, and nothing flickers while the view turns.
@MainActor
struct SeamTests {
    private static let pink = RGBA(r: 255, g: 0, b: 255, a: 255)

    private func image(_ project: Project, _ camera: OrbitCamera, isLit: Bool = false, pixels: Float = 1) throws -> PixelImage {
        var frame = Look.frame(project, camera)
        frame.isLit = isLit
        return try Look.canvas(frame, width: 590, height: 410, detail: ImageDetail(pixels: pixels, isFine: false))
    }

    /// Pink pixels with nothing but black around them.
    private func holes(in image: PixelImage) -> Int {
        let ways = [(10, 0), (-10, 0), (0, 10), (0, -10), (7, 7), (-7, 7), (7, -7), (-7, -7)]
        var count = 0
        for y in 10..<image.height - 10 {
            for x in 10..<image.width - 10 where Int(image[x, y].r) + Int(image[x, y].b) > 20 {
                if ways.allSatisfy({ image[x + $0.0, y + $0.1].g < 8 && image[x + $0.0, y + $0.1].r < 8 }) { count += 1 }
            }
        }
        return count
    }

    /// In a wall of bricks, the corners of one row lie in the middle of the edges of the next one.
    @Test func cornersMayMeetEdges() throws {
        var project = Project.tileSet(), wall = Mesh(), behind = Mesh()
        let turn = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3(1, 2, 3))), sheet = project.sheets[0].id
        let uv = [SIMD2<Float>(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)]
        func add(_ low: SIMD2<Float>, _ high: SIMD2<Float>, z: Float, to mesh: inout Mesh) {
            mesh.setFace([SIMD3(low.x, low.y, z), SIMD3(high.x, low.y, z), SIMD3(high.x, high.y, z), SIMD3(low.x, high.y, z)].map(turn.act), uv: uv, sheet: sheet)
        }
        for row in -12..<12 {
            for column in -9..<9 {
                let left = Float(column) + Float((row + 12) * 7 % 17) / 17
                add(SIMD2(left, Float(row) * 0.45), SIMD2(left + 1, Float(row + 1) * 0.45), z: 0, to: &wall)
            }
        }
        add(SIMD2(-20, -20), SIMD2(20, 20), z: -0.5, to: &behind)
        wall.updateFaces { _, face in for corner in 0..<4 { face.setTint(.black, at: corner) } }
        behind.updateFaces { _, face in for corner in 0..<4 { face.setTint(Self.pink, at: corner) } }
        project.layers = [ModelLayer(name: "Behind", mesh: behind), ModelLayer(name: "Wall", mesh: wall)]
        let out = turn.act(SIMD3(0, 0, 1))
        for step in 0..<8 {
            var camera = OrbitCamera(target: .zero, distance: 9 + Float(step))
            (camera.yaw, camera.pitch) = (atan2(out.x, out.z) + Float(step) * 0.09 - 0.3, asin(out.y) + Float(step % 3) * 0.1)
            #expect(try holes(in: image(project, camera, pixels: step % 2 == 0 ? 1 : 0.6)) == 0, "\(step)")
        }
    }

    /// Grass must not shine through the earth below it.
    @Test(arguments: [StarterScene.cottage, .tower, .island]) func islandsAreClosed(scene: StarterScene) throws {
        var project = try #require(scene.open())
        let land = try #require(project.objects.first { ["Land", "Sea"].contains($0.name) }?.id)
        for object in project.objects.indices {
            for layer in project.objects[object].layers.indices {
                let mesh = project.objects[object].layers[layer].mesh, isEarth = project.objects[object].id == land && project.objects[object].layers[layer].name != "Plants"
                project.objects[object].layers[layer].mesh.updateFaces { index, face in
                    let color = isEarth && mesh.normal(of: index).y < 0.3 ? .black : Self.pink
                    for corner in 0..<face.count { face.setTint(color, at: corner) }
                }
            }
        }
        var camera = OrbitCamera()
        camera.frame(try #require(project.sceneBounds))
        camera.distance *= 0.55
        let count = try (0..<8).reduce(0) { count, step in
            (camera.yaw, camera.pitch) = (Float(step) * 0.83, -0.6 - Float(step % 4) * 0.22)
            return try count + holes(in: image(project, camera))
        }
        // The far side of a stone may show in a single sample at its corner.
        #expect(count <= 2, "\(count)")
    }

    /// From below, the floor used to change its tone at random right beside whatever is in front of it.
    @Test(arguments: [Float(-0.3), -0.12, 0.4]) func shadowsHoldStill(pitch: Float) throws {
        var project = Project.tileSet(), block = Sculptor()
        block.box(SIMD3(-24, 0, -24), SIMD3(48, 24, 48), Tile.planks)
        block.box(SIMD3(-6, -20, -6), SIMD3(12, 20, 12), Tile.stoneBrick)
        project.layers[0].mesh = block.mesh
        var camera = OrbitCamera(target: SIMD3(0, 0.3, 0), yaw: 0.4, pitch: pitch, distance: pitch < 0 ? 4 : 6), images: [PixelImage] = [], flashes = 0
        // Low above the floor, which is at the lowest point of the model.
        if pitch < 0 { camera.target.y = -0.6 - camera.back.y * camera.distance }
        for step in 0..<12 {
            camera.yaw = 0.4 + Float(step) * 0.0003
            images.append(try image(project, camera, isLit: true))
            guard images.count > 2 else { continue }
            let before = images[images.count - 3], now = images[images.count - 2], after = images[images.count - 1]
            func gap(_ a: RGBA, _ b: RGBA) -> Int { abs(Int(a.g) - Int(b.g)) }
            for y in 0..<now.height {
                for x in 0..<now.width {
                    let away = min(gap(before[x, y], now[x, y]), gap(now[x, y], after[x, y]))
                    if away > 10, gap(before[x, y], after[x, y]) * 3 < away { flashes += 1 }
                }
            }
        }
        // A few samples at the edges of the model change on every movement.
        #expect(flashes < 60, "\(flashes)")
    }
}
