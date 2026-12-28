import Foundation
import simd
import Testing
@testable import Tile3D

/// Lights that flicker, pulse and blink by themselves.
@MainActor struct LightMotionTests {
    private static let flicker = LightMotion(kind: .flicker), blink = LightMotion(kind: .blink)
    private static let lit = PixelRect(x: 20, y: 36, width: 8, height: 8)

    /// A cube whose tiles have a lamp in the middle.
    private static func lamp(_ motion: LightMotion?, strength: UInt8 = 255) -> Project {
        var project = Look.cube()
        project.sheets[0].setGlow(strength, motion, of: PixelMask(lit))
        return project
    }

    private func frame(_ project: Project, _ levels: LightLevels) -> SceneFrame {
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 0.6, pitch: 0.4, distance: 5))
        (frame.night, frame.levels) = (1, levels)
        return frame
    }

    private func brightness(_ image: PixelImage) -> Int { image.pixels.reduce(0) { $0 + Int($1.r) + Int($1.g) + Int($1.b) } }

    // MARK: Time

    @Test func everyMotionBeginsWithAllOfItsLightAndComesBack() {
        #expect(LightMotion.all.count == 9 && LightMotion.all.map(\.number) == Array(1...9) && LightMotion(number: 0) == nil && LightMotion(number: 10) == nil)
        for motion in LightMotion.all {
            #expect(LightMotion(number: motion.number) == motion && motion.level(at: 0) == 1 && motion.level(at: 1) == 1)
            let levels = (0..<motion.steps).map { motion.level(at: Double($0) / Double(motion.steps)) }
            #expect(levels.allSatisfy { 0...1 ~= $0 } && levels.min()! < 0.6, "\(motion)")
            // Nothing jumps except for what blinks.
            let jumps = zip(levels, levels.dropFirst() + [levels[0]]).map { abs($0 - $1) }
            #expect(motion.isStepped ? jumps.max() == 1 : jumps.max()! < 0.5, "\(motion)")
            #expect(motion.keys.first == 0 && motion.keys.last == 1)
        }
        #expect(LightMotion(kind: .pulse, speed: .slow).duration == 4 * LightMotion(kind: .pulse, speed: .fast).duration)
    }

    /// The canvas sleeps in between, so each time that it wakes up has to be right.
    @Test func theCanvasWakesWhenALightChanges() throws {
        #expect(LightLevels.nextChange(after: 3, of: []) == nil && LightLevels(at: 0) == .full && LightLevels.full[nil] == 1)
        for motion in LightMotion.all {
            var time = 1234.567, last = LightLevels(at: time)[motion], changes = 0
            for _ in 0..<40 {
                let next = try #require(LightLevels.nextChange(after: time, of: [motion]))
                #expect(next > time && LightLevels(at: (time + next) / 2)[motion] == last)
                (time, last) = (next + 0.001, LightLevels(at: next + 0.001)[motion])
                changes += 1
            }
            #expect(changes == 40)
        }
        // Something that blinks lets it sleep for half of its time.
        let next = try #require(LightLevels.nextChange(after: 0.01, of: [Self.blink]))
        #expect(abs(next - Self.blink.duration / 2) < 1e-6 && LightLevels(at: next + 0.001)[Self.blink] == 0)
    }

    // MARK: Pixels

    /// The motion is a part of the light, so everything that moves pixels takes it along, and files keep it.
    @Test func lightKeepsItsMotion() throws {
        for motion in [nil] + LightMotion.all.map(Optional.some) {
            for strength in [1, 26, 128, 255] as [UInt8] {
                let light = RGBA.glow(strength, motion)
                #expect(light.a == strength && light.lightMotion == motion && (motion != nil || light == RGBA(r: 255, g: 255, b: 255, a: strength)))
            }
        }
        #expect(RGBA.glow(0, Self.flicker) == .clear)
        let project = Self.lamp(Self.flicker, strength: 30), read = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(read.sheets[0].glow?.image.pixels == project.sheets[0].glow?.image.pixels && read.sheets[0].hasMovingLight && !Self.lamp(nil).sheets[0].hasMovingLight)
        #expect(read.shownLightMotions == [Self.flicker] && Self.lamp(nil).shownLightMotions.isEmpty)
    }

    @Test func theFlatSheetOnlyChangesWhereLightMoves() throws {
        var glow = PixelImage(width: 64, height: 64), moving = MovingGlow()
        glow.recolor(PixelMask(PixelRect(x: 0, y: 0, width: 4, height: 4))) { _, _, _ in .glow(200) }
        #expect(moving.picture(of: glow, at: LightLevels(at: 0.7)).revision == glow.revision && moving.area == nil)
        glow.recolor(PixelMask(PixelRect(x: 40, y: 40, width: 4, height: 4))) { _, _, _ in .glow(200, Self.blink) }
        let on = moving.picture(of: glow, at: .full), off = moving.picture(of: glow, at: LightLevels { _ in 0.75 })
        #expect(on.pixels == glow.pixels && moving.motions == [Self.blink] && moving.area == PixelRect(x: 40, y: 40, width: 4, height: 4))
        #expect(off[41, 41].a == 0 && off[1, 1].a == 200 && off.area(changedSince: on.revision) == moving.area)
        #expect(moving.picture(of: glow, at: LightLevels { _ in 0.75 }).revision == off.revision)
        #expect(moving.picture(of: glow, at: .full).pixels == glow.pixels)
    }

    // MARK: On the model

    @Test func theRoomGetsDarkWithTheLamp() throws {
        let renderer = try #require(Renderer.pictures)
        func picture(_ project: Project, _ levels: LightLevels) throws -> PixelImage { try #require(renderer.picture(of: frame(project, levels), width: 200, height: 200)) }
        let off = LightLevels { _ in 0.75 }, dark = try picture(Look.cube(), .full), steady = try picture(Self.lamp(nil), .full), project = Self.lamp(Self.blink)
        // Without its light, a lamp looks like any other tile, and so does everything around it.
        #expect(try picture(project, .full).pixels == steady.pixels && brightness(steady) > brightness(dark) * 11 / 10)
        // Faint light always has a little noise, so that nobody sees steps in it.
        let gone = try picture(project, off)
        #expect(zip(gone.pixels, dark.pixels).allSatisfy { abs(Int($0.r) - Int($1.r)) < 5 && abs(Int($0.g) - Int($1.g)) < 5 })
        // It comes back, and what stays as it is never changes.
        #expect(try picture(project, .full).pixels == steady.pixels && picture(Self.lamp(nil), off).pixels == steady.pixels)
        let half = try picture(Self.lamp(LightMotion(kind: .pulse)), LightLevels { _ in 0.5 })
        #expect(brightness(half) > brightness(dark) && brightness(half) < brightness(steady))
    }

    @Test func lampsOnlyJoinThoseThatMoveAlike() throws {
        var project = Self.lamp(nil)
        #expect(MeshLamps(project.layers[0].mesh, lights: [project.sheets[0].id: try #require(SheetLight(project.sheets[0]))]).lamps.allSatisfy { $0.motion == nil })
        project = Self.lamp(Self.flicker)
        let light = try #require(SheetLight(project.sheets[0])), lamps = MeshLamps(project.layers[0].mesh, lights: [project.sheets[0].id: light]).lamps
        #expect(!lamps.isEmpty && lamps.allSatisfy { $0.motion == Self.flicker })
        // Most of the light decides for all of it.
        project.sheets[0].setGlow(255, Self.blink, of: PixelMask(PixelRect(x: 20, y: 36, width: 8, height: 6)))
        #expect(SheetLight(project.sheets[0])?.part(PixelRect(x: 16, y: 32, width: 16, height: 16))?.motion == Self.blink)
        let near = [Lamp(place: .zero, width: 1, power: .one, facing: .zero), Lamp(place: SIMD3(0.1, 0, 0), width: 1, power: .one, facing: .zero, motion: Self.blink)]
        #expect(Lamp.gathered([near]).count == 2 && Lamp.gathered([[near[0]], [near[0]]]).count == 1)
    }

    // MARK: The tool

    private func editor(_ project: Project) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .pixel
        editor.pixels.tool = .glow
        return editor
    }

    private func tap(_ editor: Editor, _ point: PixelPoint) {
        editor.inOneStep {
            editor.pixels.begin(at: point, isTap: true)
            editor.pixels.end()
        }
    }

    @Test func theToolLetsLightMove() throws {
        let editor = editor(Look.cube()), pixels = editor.pixels!, point = PixelPoint(x: 22, y: 38)
        func motions() -> Set<LightMotion?> { Set(editor.project.sheets[0].glow?.image.pixels.filter { $0.a > 0 }.map(\.lightMotion) ?? []) }
        pixels.glowStrength = 0.6
        tap(editor, point)
        #expect(motions() == [nil])
        // Whatever was lit last follows, and keeps its brightness.
        editor.inOneStep { pixels.moveLight(Self.flicker) }
        #expect(motions() == [Self.flicker] && editor.project.sheets[0].glow(at: point) == 153 && editor.notice == nil)
        editor.inOneStep {
            pixels.beginDimming()
            pixels.dim(to: 0.4)
            pixels.endDimming()
        }
        #expect(motions() == [Self.flicker] && editor.project.sheets[0].glow(at: point) == 102)
        editor.undo()
        editor.undo()
        #expect(motions() == [nil])
        editor.redo()
        #expect(motions() == [Self.flicker])
        // A tap with the same motion puts it out, like before.
        tap(editor, point)
        #expect(editor.project.sheets[0].glow == nil)
    }

    /// Light from an earlier day gets the motion with one tap, and a second one puts it out.
    @Test func aTapGivesOldLightTheMotion() {
        let editor = editor(Self.lamp(nil, strength: 90)), pixels = editor.pixels!, point = PixelPoint(x: 22, y: 38)
        pixels.moveLight(Self.blink)
        #expect(editor.notice != nil && !editor.canUndo)
        tap(editor, point)
        let light = editor.project.sheets[0].glow!.image.pixels.filter { $0.a > 0 }
        #expect(light.count == 64 && light.allSatisfy { $0 == .glow(90, Self.blink) })
        tap(editor, point)
        #expect(editor.project.sheets[0].glow == nil)
        editor.undo()
        editor.undo()
        #expect(editor.project.sheets[0].glow!.image.pixels.allSatisfy { $0.lightMotion == nil })
    }

    @Test func theModelTakesTheMotionAsWell() throws {
        let editor = Editor(document: ProjectDocument(project: Self.lamp(nil, strength: 90))), size = CGSize(width: 900, height: 700)
        editor.camera = OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 0, pitch: 0, distance: 4)
        let touch = CanvasTouch(location: CGPoint(x: 450, y: 350), size: size, camera: editor.camera)
        editor.modeling.tool = .shade(.glow)
        editor.pixels.glowMotion = Self.flicker
        for expected in [Self.flicker, nil] as [LightMotion?] {
            editor.inOneStep {
                editor.modeling.beginLighting(touch)
                if case .light(let lighting) = editor.modeling.stroke { editor.modeling.endLighting(lighting) }
            }
            #expect(editor.project.sheets[0].glow?.image[22, 38].lightMotion == expected && (editor.project.sheets[0].glow == nil) == (expected == nil))
        }
    }

    // MARK: Files

    /// A video ends where it began, for every light in it.
    @Test func videosLoop() {
        var plan = RenderPlan(kind: .video, settings: RenderSettings())
        #expect(!plan.isMoving)
        plan.lights = [LightMotion(kind: .pulse), Self.blink]
        plan.turnsStill = false
        #expect(plan.isMoving && !plan.isTurning && !plan.isStill && plan.count > 1)
        for motion in plan.lights {
            let levels = (0...plan.count).map { plan.shot($0).levels[motion] }
            #expect(levels[0] == 1 && levels[plan.count] == 1 && levels.min()! < 0.3 && abs(levels[plan.count - 1] - 1) < 0.35 || motion.isStepped, "\(motion)")
            #expect(levels[0] == levels[plan.count])
        }
        #expect(plan.still.levels == .full)
    }

    @Test func onlyTheNightShowsHowLampsMove() {
        let editor = Editor(document: ProjectDocument(project: Self.lamp(Self.flicker)))
        editor.mode = .export
        editor.export.kind = .video
        editor.export.render.isNight = false
        #expect(editor.export.plan.lights.isEmpty)
        editor.export.render.isNight = true
        #expect(editor.export.plan.lights == [Self.flicker])
        editor.inOneStep { editor.change { $0.lights.append(RenderLight(name: "Light 1", place: .one, motion: Self.blink)) } }
        #expect(editor.export.plan.lights == [Self.flicker, Self.blink])
        editor.export.render.isNight = false
        #expect(editor.export.plan.lights == [Self.blink])
    }

    @Test func engineFilesBringTheMotionAlong() throws {
        func document(_ project: Project, _ options: ExportOptions = ExportOptions()) throws -> [String: Any] {
            let data = try GLBExporter.data(for: project, name: "Lamp", options: options), length = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 12, as: UInt32.self)) }
            return try #require(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any])
        }
        let file = try document(Self.lamp(Self.blink)), animation = try #require((file["animations"] as? [[String: Any]])?.first)
        #expect(file["extensionsUsed"] as? [String] == ["KHR_materials_emissive_strength", "KHR_animation_pointer"] && animation["name"] as? String == "Blink")
        let channel = try #require((animation["channels"] as? [[String: Any]])?.first), target = channel["target"] as? [String: Any]
        let pointer = ((target?["extensions"] as? [String: Any])?["KHR_animation_pointer"] as? [String: Any])?["pointer"] as? String
        #expect(target?["path"] as? String == "pointer" && pointer == "/materials/0/extensions/KHR_materials_emissive_strength/emissiveStrength")
        #expect(((animation["samplers"] as? [[String: Any]])?.first)?["interpolation"] as? String == "STEP")
        #expect((file["materials"] as? [[String: Any]])?.first?["name"] as? String == "\(Self.lamp(nil).sheets[0].name) Blink")
        // Without animations, and without any motion, it is the same file as always.
        var still = ExportOptions()
        still.includesAnimations = false
        #expect(try document(Self.lamp(Self.blink), still)["animations"] == nil && document(Self.lamp(nil))["animations"] == nil)
    }

    @Test func lightsOfTheSceneMoveToo() throws {
        let light = RenderLight(name: "Light 1", place: SIMD3(0, 3, 0), motion: Self.flicker), data = try JSONEncoder().encode(light)
        #expect(try JSONDecoder().decode(RenderLight.self, from: data) == light)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["motion"] as? Int == Self.flicker.number)
        // What a later version may write is no reason to lose the light.
        object["motion"] = 99
        #expect(try JSONDecoder().decode(RenderLight.self, from: JSONSerialization.data(withJSONObject: object)).motion == nil)
        let full = RenderLightUniforms(light, number: 0, farthest: 9), half = RenderLightUniforms(light, level: 0.5, number: 0, farthest: 9)
        #expect(half.power.xyz == full.power.xyz / 2 && half.power.w == full.power.w && half.depth == full.depth)
    }
}
