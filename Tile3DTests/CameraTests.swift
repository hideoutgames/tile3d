import CoreGraphics
import simd
import Testing
@testable import Tile3D

struct CameraTests {
    private let size = CGSize(width: 1180, height: 820)

    @Test func zoomingKeepsTheOrbitPoint() {
        var camera = OrbitCamera()
        let target = camera.target, direction = camera.back
        camera.zoom(by: 2)
        #expect(camera.target == target && camera.back == direction)
        #expect(camera.distance == 6)
    }

    @Test(arguments: [Float(0.3), 0.6, 1.2, 1.5]) func movingSlidesTheOrbitPointAlongTheFloor(pitch: Float) throws {
        var camera = OrbitCamera()
        camera.pitch = pitch
        let height = camera.target.y, distance = camera.distance
        camera.pan(by: CGPoint(x: 60, y: -90), in: size)
        #expect(abs(camera.target.y - height) < 1e-5)
        #expect(camera.distance == distance)
        // The orbit point stays in the middle of the screen.
        let place = try #require(camera.project(camera.target, in: size))
        #expect(abs(place.x - size.width / 2) < 0.01 && abs(place.y - size.height / 2) < 0.01)
    }

    /// The largest level has 4096 cells from side to side. All of it can be seen from far away, and what is under a finger is still the right place.
    @Test(arguments: [false, true]) func theLargestLevelFitsIntoTheView(isOrthographic: Bool) throws {
        let half = Float(LevelMap.limit), size = CGSize(width: 1210, height: 834)
        let corners = [SIMD3(-half, 0, -half), SIMD3(half, 0, -half), SIMD3(half, 0, half), SIMD3(-half, 0, half)]
        var camera = OrbitCamera(target: .zero, yaw: 0.4, pitch: 0.9, isOrthographic: isOrthographic)
        camera.frame((corners[0], corners[2]))
        for corner in corners {
            let place = try #require(camera.project(corner, in: size))
            #expect(CGRect(origin: .zero, size: size).contains(place))
            let ray = camera.ray(through: place, in: size), distance = try #require(ray.distance(toPlaneAt: .zero, normal: .up))
            #expect(simd_distance(ray.point(at: distance), corner) < camera.unitsPerPoint(at: corner, in: size))
        }
        // People get much farther than that with their fingers, and back to where they were.
        camera = OrbitCamera(isOrthographic: isOrthographic)
        for _ in 0..<10 { camera.zoom(by: 0.5) }
        #expect(camera.distance > 12_000)
        for _ in 0..<10 { camera.zoom(by: 2) }
        #expect(abs(camera.distance - 12) < 1e-3)
    }

    @Test func contentFollowsTheFingers() throws {
        var camera = OrbitCamera()
        let point = camera.target
        camera.pan(by: CGPoint(x: 40, y: 0), in: size)
        let place = try #require(camera.project(point, in: size))
        #expect(abs(place.x - (size.width / 2 + 40)) < 0.5)
        camera = OrbitCamera()
        camera.pan(by: CGPoint(x: 0, y: 6), in: size)
        let next = try #require(camera.project(point, in: size))
        #expect(abs(next.y - (size.height / 2 + 6)) < 0.5)
    }
}
