import CoreGraphics
import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// Lights that are only there for renders.
@MainActor
struct LightTests {
    private func editor() -> Editor {
        let editor = Editor(document: ProjectDocument(project: LightPictures.stage()))
        editor.canvasFrame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        return editor
    }

    // MARK: Files

    @Test func lightsAreSavedWithTheProject() throws {
        var project = Look.cube(), light = RenderLight(name: "Lamp", place: SIMD3(1, 2, 3), cone: 40, color: RGBA(r: 1, g: 2, b: 3, a: 255), reach: 7)
        light.aim(at: .zero)
        light.isVisible = false
        project.lights = [light, RenderLight(name: "Other", place: .zero)]
        let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(copy.lights == project.lights)
        // Files without any stay as they were.
        let plain = try JSONEncoder().encode(Look.cube()), opened = try JSONDecoder().decode(Project.self, from: plain)
        #expect(!String(decoding: plain, as: UTF8.self).contains("lights") && opened.lights.isEmpty)
    }

    /// Something that a newer version has added or changed does not cost the light.
    @Test func lightsFromOtherVersionsStillShine() throws {
        let id = UUID()
        let few = try JSONDecoder().decode(RenderLight.self, from: Data(#"{"id": "\#(id)", "name": "A", "place": [1, 2, 3]}"#.utf8))
        #expect(few == RenderLight(id: id, name: "A", place: SIMD3(1, 2, 3)) && few.isVisible)
        let odd = try JSONDecoder().decode(
            RenderLight.self, from: Data(#"{"id": "\#(id)", "name": "A", "place": [1, 2, 3], "direction": [0, 0, 0], "cone": 900, "reach": -3, "color": "red", "glow": 2}"#.utf8))
        #expect(odd.direction == SIMD3(0, -1, 0) && odd.cone == RenderLight.cones.upperBound && odd.reach == RenderLight.reaches.lowerBound && odd.color == RenderLight.colors[0])
    }

    // MARK: Working with them

    @Test func aLightIsAddedAndTakenInHand() throws {
        let editor = editor(), lights = editor.lights!
        editor.inOneStep { lights.add() }
        let light = try #require(lights.adjusted), bounds = try #require(editor.project.sceneBounds)
        #expect(editor.project.lights.count == 1 && light.place.y > bounds.max.y * 0.5 && light.reach > 1)
        // It is in sight and in reach of a finger.
        #expect(editor.settledCamera.project(light.place, in: editor.canvasFrame.size).map(CGRect(x: 0, y: 0, width: 1180, height: 820).contains) == true)
        #expect(editor.isNight && editor.canvasController === editor.modeling)
        editor.inOneStep { lights.add() }
        #expect(Set(editor.project.lights.map(\.name)).count == 2 && editor.project.lights[0].color != editor.project.lights[1].color && lights.selection == editor.project.lights[1].id)
        editor.undo()
        #expect(editor.project.lights == [light] && lights.adjusted == nil && !editor.isNight)
        editor.inOneStep { lights.duplicate(light.id) }
        #expect(editor.project.lights.count == 2 && lights.adjusted?.color == light.color && lights.adjusted?.place != light.place)
        lights.toggle(light.id)
        #expect(!editor.project.lights[0].isVisible && lights.adjusted != nil)
        lights.adjust(light.id)
        #expect(editor.project.lights[0].isVisible && lights.selection == light.id)
        lights.delete(light.id)
        #expect(editor.project.lights.count == 1 && lights.adjusted == nil)
    }

    @Test func fingersMoveAndAimALight() throws {
        let editor = editor(), lights = editor.lights!, size = editor.canvasFrame.size
        editor.inOneStep { lights.add() }
        let light = try #require(lights.adjusted), camera = editor.settledCamera
        func touch(_ place: SIMD3<Float>, x: CGFloat = 0, y: CGFloat = 0) throws -> CanvasTouch {
            let point = try #require(camera.project(place, in: size))
            return CanvasTouch(location: CGPoint(x: point.x + x, y: point.y + y), size: size, camera: camera)
        }
        let start = try touch(light.place)
        let beside = try touch(light.place, x: -200, y: 160)
        #expect(lights.canGrab(start) && !lights.canGrab(beside))
        lights.beginStroke(start)
        lights.moveStroke(try touch(light.place, x: 60, y: -40))
        #expect(lights.dragLabel != nil && lights.adjusted?.place != light.place)
        lights.cancelStroke()
        #expect(lights.adjusted == light)
        let next = try touch(light.place, x: 60, y: -40)
        editor.inOneStep {
            lights.beginStroke(start)
            lights.moveStroke(next)
            lights.endStroke()
        }
        let moved = try #require(lights.adjusted), steps = moved.place * 16
        #expect(simd_distance(steps, steps.rounded(.toNearestOrAwayFromZero)) < 1e-3 && simd_distance(moved.place, light.place) > 0.2)
        editor.undo()
        #expect(lights.adjusted == light)

        // A cone points at the model at first, and then at whatever is under the finger. It keeps doing that while the light moves.
        editor.inOneStep { lights.setCone(light.id, true) }
        let spot = try #require(lights.adjusted), target = lights.target(of: spot), goal = SIMD3<Float>(-1.5, 2, -0.5)
        #expect(spot.cone != nil && target.y >= 0)
        lights.beginStroke(try touch(target))
        lights.moveStroke(try touch(goal))
        lights.endStroke()
        let aimed = try #require(lights.adjusted), found = lights.target(of: aimed)
        #expect(aimed.place == spot.place && simd_distance(found, goal) < 0.15)
        lights.beginStroke(try touch(aimed.place))
        lights.moveStroke(try touch(aimed.place, x: -30, y: -30))
        lights.endStroke()
        let last = try #require(lights.adjusted)
        #expect(last.place != aimed.place && simd_distance(simd_normalize(found - last.place), last.direction) < 1e-3)
        // A tap somewhere else puts it away, and one on its mark takes it in hand again.
        lights.tap(try touch(aimed.place, x: -300, y: 250))
        #expect(lights.adjusted == nil)
        let mark = try touch(last.place)
        #expect(lights.takes(mark) && lights.adjusted?.id == light.id)
    }

    /// Every place that a finger passes in the color picker belongs to the same step.
    @Test func choosingAColorIsOneStep() throws {
        let editor = editor(), lights = editor.lights!
        editor.inOneStep { lights.add() }
        let light = try #require(lights.adjusted), count = editor.changeCount
        for red in UInt8(1)...20 { lights.recolor(light.id, RGBA(r: red, g: 0, b: 0, a: 255)) }
        #expect(lights.putAway() && editor.project.lights[0].color.r == 20)
        editor.endMoment()
        #expect(editor.changeCount == count + 1)
        editor.undo()
        #expect(editor.project.lights[0].color == light.color)
    }

    @Test func onlyRendersHaveThem() throws {
        let editor = editor(), lights = editor.lights!, colors = Look.colors(), size = editor.canvasFrame.size
        func frame() -> SceneFrame { editor.sceneFrame(camera: editor.camera, colors: colors, size: size, isPreview: false) }
        lights.add()
        #expect(frame().lights.count == 1)
        // On the canvas, only for as long as one is in hand.
        #expect(lights.putAway() && frame().lights.isEmpty && !frame().overlay.topPoints.isEmpty)
        editor.mode = .rig
        #expect(frame().lights.isEmpty && frame().overlay.topPoints.isEmpty)
        editor.mode = .export
        editor.export.kind = .model
        #expect(lights.listed.isEmpty && frame().lights.isEmpty)
        editor.export.kind = .picture
        editor.export.place(CGRect(x: 100, y: 100, width: 500, height: 500), in: size)
        #expect(lights.listed.count == 1 && frame().lights.count == 1 && frame().night == 0)
        lights.toggle(editor.project.lights[0].id)
        #expect(lights.listed.count == 1 && frame().lights.isEmpty)
    }

    // MARK: Light

    /// A render of the stage at night, and how bright it is at a place.
    private func picture(_ lights: [RenderLight], isLit: Bool = true) throws -> (SIMD3<Float>) throws -> Float {
        var project = LightPictures.stage()
        project.lights = lights
        var settings = RenderSettings()
        (settings.isNight, settings.isLit) = (true, isLit)
        let camera = OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 0.6, pitch: 0.6, distance: 16), plan = RenderPlan(kind: .picture, settings: settings, leader: project.activeObjectID)
        var frame = Look.frame(project, camera)
        frame.night = plan.isNight ? 1 : 0
        plan.apply(plan.still, to: &frame)
        frame.camera = camera
        let result = try #require(Renderer.pictures?.compose(frame, plan.style, width: 512, height: 512))
        result.commands.waitUntilCompleted()
        let image = Renderer.image(from: result.texture)
        return { place in
            let point = try #require(camera.project(place, in: CGSize(width: 512, height: 512))), color = image[Int(point.x), Int(point.y)]
            return (Float(color.r) + Float(color.g) + Float(color.b)) / 3
        }
    }

    @Test func lightsShineAndCastShadows() throws {
        // The stage has a floor, a wall at the back, and a tower of two blocks at the left with a lamp in front of it.
        let dark = try picture([]), lit = try picture([RenderLight(name: "", place: SIMD3(-1.5, 1, 2.5), color: .white, reach: 3)])
        let floor = SIMD3<Float>(-1.5, 0, 1), behind = SIMD3<Float>(-1.5, 0.5, -3), beside = SIMD3<Float>(0.8, 1.5, -3), front = SIMD3<Float>(-1.5, 1, 0)
        for place in [floor, beside, front] {
            let (after, before) = (try lit(place), try dark(place))
            #expect(after > before + 25)
        }
        // Nothing gets through the tower.
        let (after, before) = (try lit(behind), try dark(behind))
        #expect(abs(after - before) < 4)
        let hidden = try picture([RenderLight(name: "", isVisible: false, place: SIMD3(-1.5, 1, 2.5), reach: 3)]), flat = try picture([], isLit: false)
        let flatWithLight = try picture([RenderLight(name: "", place: SIMD3(-1.5, 1, 2.5), reach: 3)], isLit: false)
        let (unlit, unseen, plain, flatFloor) = (try dark(floor), try hidden(floor), try flat(floor), try flatWithLight(floor))
        #expect(unseen == unlit && flatFloor == plain)
    }

    @Test func aConeOnlyShinesWhereItPoints() throws {
        var spot = RenderLight(name: "", place: SIMD3(2, 4, 2), cone: 30, color: .white, reach: 5)
        spot.aim(at: SIMD3(-0.5, 0, 1.5))
        let dark = try picture([]), lit = try picture([spot]), wide = try picture([RenderLight(name: "", place: spot.place, color: .white, reach: 5)])
        let middle = SIMD3<Float>(-0.5, 0, 1.5), corner = SIMD3<Float>(3.5, 0, -1.5)
        let (inside, before) = (try lit(middle), try dark(middle)), (outside, night, everywhere) = (try lit(corner), try dark(corner), try wide(corner))
        #expect(inside > before + 25 && abs(outside - night) < 3 && everywhere > night + 25)
    }

    /// No surface shades itself, whatever the angle is that the light comes from.
    @Test func nothingShadesItself() throws {
        for height in [Float(0.3), 1, 3] {
            let lit = try picture([RenderLight(name: "", place: SIMD3(0, height, 3.2), color: .white, reach: 5)])
            let row = try stride(from: Float(-0.8), through: 0.4, by: 0.05).map { try lit(SIMD3($0, 0, 2.2)) }
            // Along the floor, the light only changes slowly.
            #expect(zip(row, row.dropFirst()).allSatisfy { abs($0 - $1) < 7 } && row.allSatisfy { $0 > 60 })
        }
    }
}
