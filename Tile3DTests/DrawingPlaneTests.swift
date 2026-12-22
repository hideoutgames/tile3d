import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// The plane that things are drawn on follows the view without ever getting in the way.
@MainActor struct DrawingPlaneTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let drawing = DrawingPlane()

    private func camera(yaw: Float = 0, pitch: Float) -> OrbitCamera {
        OrbitCamera(target: SIMD3(0.2, 1.4, 2.3), yaw: yaw * .pi / 180, pitch: pitch * .pi / 180, distance: 12)
    }

    private func look(_ camera: OrbitCamera, fingers: Int = 0, isBusy: Bool = false) {
        drawing.follow(camera, size: Self.size, tile: 1, fingers: { fingers }, isBusy: { isBusy })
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
        // A place that is out of sight is of no use.
        look(camera(pitch: 40))
        drawing.lastPlace = SIMD3(90, 0, -3.8)
        look(camera(pitch: 2))
        #expect(drawing.plane.height == 2)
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
        drawing.choose(.side, camera(pitch: 40), size: Self.size, tile: 1)
        #expect(drawing.plane.orientation == .side)
        for pitch in [Float(80), 2, 40] { look(camera(pitch: pitch)) }
        try await rest()
        #expect(drawing.plane.orientation == .side)
        drawing.choose(.automatic, camera(pitch: 40), size: Self.size, tile: 1)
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
        drawing.settle(on: wall)
        #expect(drawing.plane == wall)
    }
}
