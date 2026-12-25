import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// The plane that things are drawn on follows the view without ever getting in the way.
@MainActor struct DrawingPlaneTests {
    private let drawing = DrawingPlane()

    private func camera(yaw: Float = 0, pitch: Float, moved: SIMD3<Float> = .zero, distance: Float = 12) -> OrbitCamera {
        OrbitCamera(target: SIMD3(0.2, 1.4, 2.3) + moved, yaw: yaw * .pi / 180, pitch: pitch * .pi / 180, distance: distance)
    }

    private func look(_ camera: OrbitCamera, fingers: Int = 0, isBusy: Bool = false) {
        drawing.follow(camera, tile: 1, fingers: { fingers }, isBusy: { isBusy })
    }

    private func rest(_ milliseconds: Int = 400) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    @Test func theFloorIsChosenFromAbove() {
        #expect(DrawingPlane.choice(for: camera(pitch: 30), insteadOf: .floor).orientation == .floor)
        #expect(DrawingPlane.choice(for: camera(pitch: -30), insteadOf: .front).orientation == .floor)
        #expect(DrawingPlane.choice(for: camera(pitch: 5), insteadOf: .floor).orientation == .front)
        #expect(DrawingPlane.choice(for: camera(yaw: 80, pitch: 5), insteadOf: .floor).orientation == .side)
        #expect(DrawingPlane.choice(for: camera(yaw: 185, pitch: 5), insteadOf: .side).orientation == .front)
    }

    @Test func nothingChangesNearTheBorder() async throws {
        look(camera(pitch: 25))
        for pitch in [Float(22), 19, 21, 18, 20, 17.5] { look(camera(pitch: pitch)) }
        try await rest()
        #expect(drawing.plane.isFloor)
    }

    @Test func itWaitsUntilTheViewRests() async throws {
        look(camera(pitch: 25))
        look(camera(pitch: 12), fingers: 1)
        #expect(drawing.plane.isFloor)
        look(camera(pitch: 13))
        #expect(drawing.plane.isFloor)
        try await rest()
        #expect(drawing.plane.orientation == .front)
        // Far past the border there is no doubt.
        look(camera(pitch: 40), fingers: 1)
        #expect(drawing.plane.isFloor)
    }

    @Test func twoFingersAndStrokesKeepIt() async throws {
        look(camera(pitch: 25))
        look(camera(pitch: 2), fingers: 2)
        look(camera(pitch: 1), isBusy: true)
        #expect(drawing.plane.isFloor)
        try await rest()
        #expect(drawing.plane.isFloor)
    }

    @Test func standingPlanesGoThroughAPlaceThatMakesSense() {
        look(camera(pitch: 2))
        #expect(drawing.plane.orientation == .front)
        // The middle of the view, on a whole tile.
        #expect(drawing.plane.height == 2)
        look(camera(pitch: 40))
        drawing.lastPlace = SIMD3(1, 0, -3.8)
        look(camera(pitch: 2))
        #expect(drawing.plane.height == -4)
        // One behind the viewer, or far away in another part of the scene, is of no use.
        for far in [Float(40), -60] {
            look(camera(pitch: 40))
            drawing.lastPlace = SIMD3(0, 0, far)
            look(camera(pitch: 2))
            #expect(drawing.plane.height == 2)
        }
    }

    /// What the camera shows, and from how close, moves no grid.
    private static let views: [(moved: SIMD3<Float>, distance: Float)] = [(.zero, 12), (SIMD3(9, 4, 0.4), 5), (SIMD3(-30, 0, -1.6), 12), (SIMD3(0, 2, 6), 60)]

    @Test func standingPlanesStayWhereTheyAre() {
        for drawn in [SIMD3<Float>?.none, SIMD3(0.5, 1.5, 3)] {
            drawing.reset()
            drawing.lastPlace = drawn
            look(camera(pitch: 2))
            let height = drawing.plane.height
            #expect(height == (drawn?.z ?? 2))
            for view in Self.views {
                look(camera(pitch: 40, moved: view.moved, distance: view.distance))
                #expect(drawing.plane == WorkPlane())
                look(camera(pitch: 2, moved: view.moved, distance: view.distance))
                #expect(drawing.plane.orientation == .front && drawing.plane.height == height, "\(view)")
            }
        }
    }

    /// Somebody moves a grid, looks at the result from all around, and goes on.
    @Test func aMovedGridIsStillThere() {
        look(camera(pitch: 2))
        drawing.move(by: 3)
        look(camera(pitch: 40))
        drawing.move(by: 4)
        look(camera(yaw: 90, pitch: 2))
        drawing.move(by: -7)
        // Something else that is touched meanwhile makes no difference.
        drawing.lastPlace = SIMD3(1, 0, -1)
        for view in Self.views + [(SIMD3(0, 0, -50), 12)] {
            for (yaw, pitch, height) in [(Float(0), Float(2), Float(5)), (180, 40, 4), (270, 5, -7), (180, 2, 5)] {
                look(camera(yaw: yaw, pitch: pitch, moved: view.0, distance: view.1))
                #expect(drawing.plane.height == height, "\(view) \(yaw) \(pitch)")
            }
        }
        // Choosing one by hand brings the same ones.
        for (direction, height) in [(DrawingPlane.Direction.floor, Float(4)), (.side, -7), (.front, 5)] {
            drawing.choose(direction, camera(pitch: 30), tile: 1)
            #expect(drawing.plane.height == height && drawing.direction == direction)
        }
        // Whoever draws in front of it takes it along.
        var wall = WorkPlane(.front)
        wall.move(to: SIMD3(0, 0, 8))
        drawing.visit(wall)
        drawing.settle(on: wall)
        drawing.choose(.floor, camera(pitch: 30), tile: 1)
        drawing.choose(.front, camera(pitch: 30), tile: 1)
        #expect(drawing.plane == wall)
        drawing.reset()
        #expect(drawing.plane == WorkPlane() && drawing.direction == .automatic && drawing.places.isEmpty)
        look(camera(pitch: 2))
        #expect(drawing.plane.height == -1)
    }

    @Test func movedGridsAreSavedWithTheProject() throws {
        let editor = Editor(document: ProjectDocument(project: .starter())), drawing = editor.modeling.drawingPlane
        drawing.move(by: 2)
        drawing.choose(.front, editor.camera, tile: 1)
        drawing.move(by: -3.5 - drawing.plane.height)
        for direction in [DrawingPlane.Direction.automatic, .front] {
            drawing.choose(direction, camera(pitch: 40), tile: 1)
            let next = Editor(document: editor.document), saved = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
            next.toolMemory = saved
            let plane = next.modeling.drawingPlane
            #expect(plane.direction == direction && plane.plane == drawing.plane && plane.places == [.floor: SIMD3(0, 2, 0), .front: SIMD3(0, 0, -3.5)])
        }
        // Files from before know nothing about it.
        let data = try JSONEncoder().encode(editor.toolMemory)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]), tools = try #require(old["modeling"] as? [String: Any])
        #expect(tools.removeValue(forKey: "grids") != nil)
        old["modeling"] = tools
        let next = Editor(document: editor.document)
        next.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(next.modeling.drawingPlane.places.isEmpty)
    }

    /// The middle of what is shown of a grid lies on it, and in the view.
    @Test func gridsAreInTheMiddleOfTheView() {
        let size = CGSize(width: 1194, height: 834)
        for view in Self.views {
            for (yaw, pitch) in [(Float(0), Float(10)), (35, 20), (80, 5), (200, 60), (315, 35)] {
                for isFlat in [false, true] {
                    var camera = camera(yaw: yaw, pitch: pitch, moved: view.moved, distance: view.distance)
                    camera.isOrthographic = isFlat
                    for orientation in [WorkPlane.Orientation.floor, .front, .side] {
                        for gap in [Float(-0.8), 0, 0.5] {
                            var plane = WorkPlane(orientation)
                            let slope = dot(camera.back, plane.normal)
                            plane.move(to: camera.target + plane.normal * gap * view.distance * (slope < 0 ? -1 : 1))
                            let middle = plane.middle(of: camera), place = camera.project(middle, in: size)
                            #expect(abs(dot(middle - plane.origin, plane.normal)) < view.distance * 1e-3)
                            // One that is seen from its edge, or runs past the viewer, is only at the side of the view.
                            guard gap / abs(slope) < 0.55, gap / abs(slope) > -2 else { continue }
                            #expect(place.map { hypot($0.x - size.width / 2, $0.y - size.height / 2) < 1 } == true, "\(view) \(yaw) \(pitch) \(orientation) \(gap)")
                        }
                    }
                }
            }
        }
    }

    @Test func gridsFadeIntoEachOther() async throws {
        look(camera(pitch: 2))
        #expect(drawing.leaving == WorkPlane())
        #expect(drawing.opacity == 0)
        try await rest(100)
        #expect(drawing.opacity > 0 && drawing.opacity < 1)
        try await rest()
        #expect(drawing.opacity == 1)
        #expect(drawing.leaving == nil)
    }

    @Test func aChoiceStays() async throws {
        drawing.choose(.side, camera(pitch: 40), tile: 1)
        #expect(drawing.plane.orientation == .side)
        for pitch in [Float(80), 2, 40] { look(camera(pitch: pitch)) }
        try await rest()
        #expect(drawing.plane.orientation == .side)
        drawing.choose(.automatic, camera(pitch: 40), tile: 1)
        #expect(drawing.plane.isFloor)
    }

    @Test func aStrokeOnASurfaceIsOnlyAVisit() {
        let wall = WorkPlane(facing: .forward, through: SIMD3(0, 0, 5))
        drawing.visit(wall)
        #expect(drawing.plane == wall)
        drawing.settle(on: wall)
        #expect(drawing.plane.isFloor)
        // A standing plane goes along to where it is used.
        look(camera(pitch: 2))
        let before = drawing.plane
        drawing.visit(wall)
        drawing.settle()
        #expect(drawing.plane == before)
        drawing.settle(on: wall)
        #expect(drawing.plane == wall)
    }
}
