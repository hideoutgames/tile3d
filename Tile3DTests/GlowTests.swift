import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Light that belongs to the pixels of a sheet.
@MainActor
struct GlowTests {
    private let yellow = RGBA(r: 247, g: 195, b: 76, a: 255), pale = RGBA(r: 253, g: 236, b: 152, a: 255), iron = RGBA(r: 80, g: 83, b: 111, a: 255)
    private let size = CGSize(width: 1000, height: 800)

    /// A lamp of 8 by 8 pixels with a pale middle in an iron frame, on the first of 16 tiles. The second tile is iron with one yellow row.
    private func lampSheet() -> Sheet {
        var image = PixelImage(width: 64, height: 64)
        image.recolor(PixelMask(PixelRect(x: 0, y: 0, width: 32, height: 16))) { [iron] _, _, _ in iron }
        image.recolor(PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8))) { [yellow] _, _, _ in yellow }
        image.recolor(PixelMask(PixelRect(x: 6, y: 6, width: 4, height: 4))) { [pale] _, _, _ in pale }
        image.recolor(PixelMask(PixelRect(x: 16, y: 8, width: 16, height: 1))) { [yellow] _, _, _ in yellow }
        return Sheet(name: "Lamp", image: image, tileSize: 16)
    }

    /// Two blocks side by side, all sides with the lamp.
    private func makeEditor() -> Editor {
        var project = Project.starter()
        project.sheets = [lampSheet()]
        for x in [Float(-1), 0] { project.layers[0].mesh.addBlock(at: SIMD3(x, 0, 0), size: 1, uv: { _ in Look.tile(0, 0) }, sheet: project.sheets[0].id) }
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .pixel
        editor.pixels.tool = .glow
        editor.camera = OrbitCamera(target: SIMD3(0, 0.5, 0.5), yaw: 0, pitch: 0, distance: 5)
        return editor
    }

    private func touch(_ point: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(point, in: size)!, size: size, camera: editor.camera)
    }

    private func drag(_ editor: Editor, _ points: [(Int, Int)], isTap: Bool = false) {
        editor.inOneStep {
            editor.pixels.begin(at: PixelPoint(x: points[0].0, y: points[0].1), isTap: isTap)
            for (x, y) in points.dropFirst() { editor.pixels.move(to: PixelPoint(x: x, y: y)) }
            editor.pixels.end()
        }
    }

    private func sheet(_ editor: Editor) -> Sheet { editor.project.sheets[0] }
    /// How many pixels shine.
    private func count(_ editor: Editor) -> Int { sheet(editor).glow?.image.pixels.count { $0.a > 0 } ?? 0 }
    private func glow(_ editor: Editor, _ x: Int, _ y: Int) -> UInt8 { sheet(editor).glow(at: PixelPoint(x: x, y: y)) }

    // MARK: On the flat sheet

    @Test func aTapLightsTheWholeLampAndTheNextOnePutsItOut() {
        let editor = makeEditor()
        // The shades of the glass belong together, and the frame does not.
        drag(editor, [(5, 5)], isTap: true)
        #expect(count(editor) == 64 && glow(editor, 7, 7) == 255 && glow(editor, 3, 5) == 0)
        // The other tile has the same color, but it is another thing.
        #expect(glow(editor, 20, 8) == 0)
        drag(editor, [(8, 8)])
        #expect(sheet(editor).glow == nil)
        editor.undo()
        #expect(count(editor) == 64)
        editor.undo()
        #expect(sheet(editor).glow == nil)
        editor.redo()
        #expect(count(editor) == 64)
    }

    /// Somebody who taps wants to see the light before the finger can make it a double tap.
    @Test func aTapShowsAtOnceAndTheFirstStepTurnsItIntoAStroke() {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.begin(at: PixelPoint(x: 5, y: 5), isTap: true)
        #expect(pixels.shownSheet?.glow?.image.pixels.count { $0.a > 0 } == 64)
        #expect(sheet(editor).glow == nil)
        pixels.cancel()
        #expect(pixels.shownSheet?.glow == nil)
        // The Pencil may still begin a stroke.
        pixels.begin(at: PixelPoint(x: 5, y: 5))
        #expect(pixels.shownSheet?.glow == nil)
        pixels.cancel()
        drag(editor, [(5, 5), (9, 5)])
        #expect(count(editor) == 5 && (5...9).allSatisfy { glow(editor, $0, 5) == 255 })
    }

    @Test func aStrokeThatBeginsOnLightTakesItAway() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(5, 5)], isTap: true)
        drag(editor, [(4, 7), (11, 7)])
        #expect(count(editor) == 56 && glow(editor, 8, 7) == 0 && glow(editor, 8, 8) == 255)
        // It lights what it comes across otherwise, whatever shines there already.
        pixels.glowStrength = 0.5
        drag(editor, [(0, 9), (15, 9)])
        #expect((0..<16).allSatisfy { glow(editor, $0, 9) == 128 } && count(editor) == 64)
        pixels.brushSize = 3
        drag(editor, [(2, 2), (13, 2)])
        #expect(glow(editor, 13, 3) == 128 && glow(editor, 14, 1) == 128 && glow(editor, 13, 4) == 0)
    }

    @Test func emptyPixelsStayDark() {
        let editor = makeEditor(), before = sheet(editor)
        drag(editor, [(40, 40)], isTap: true)
        #expect(sheet(editor).glow == nil && editor.notice != nil && !editor.canUndo)
        // Out of the empty part into a tile.
        drag(editor, [(20, 20), (20, 12)])
        #expect(count(editor) == 4 && glow(editor, 20, 15) == 255 && glow(editor, 20, 16) == 0)
        #expect(sheet(editor).composite.pixels == before.composite.pixels)
    }

    @Test func theMirrorAndTheSelectionCount() {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        drag(editor, [(1, 1), (3, 1)])
        #expect(count(editor) == 6 && glow(editor, 14, 1) == 255)
        pixels.sheetMirror.isOn = false
        pixels.selection = PixelMask(PixelRect(x: 4, y: 4, width: 4, height: 8))
        drag(editor, [(5, 5)], isTap: true)
        #expect(glow(editor, 7, 11) == 255 && glow(editor, 8, 11) == 0)
    }

    // MARK: Brightness

    @Test func theSliderChangesWhatWasLitLastInOneStep() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(20, 8)], isTap: true)
        drag(editor, [(5, 5)], isTap: true)
        editor.inOneStep {
            pixels.beginDimming()
            for strength in [Float(0.8), 0.5, 0.2] { pixels.dim(to: strength) }
            pixels.endDimming()
        }
        #expect(glow(editor, 5, 5) == 51 && glow(editor, 20, 8) == 255)
        editor.undo()
        #expect(glow(editor, 5, 5) == 255)
        editor.redo()
        #expect(glow(editor, 5, 5) == 51)
        // Whatever comes next gets the same.
        drag(editor, [(5, 5)], isTap: true)
        drag(editor, [(20, 8)], isTap: true)
        drag(editor, [(20, 8)], isTap: true)
        #expect(glow(editor, 20, 8) == 51)
    }

    /// Moving the slider while nothing is lit only sets it. Undo must not get a step that does nothing.
    @Test func theSliderAloneIsNoStep() {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.beginDimming()
        pixels.dim(to: 0.4)
        pixels.endDimming()
        #expect(pixels.glowStrength == 0.4 && !editor.canUndo)
        editor.inOneStep { pixels.begin(at: PixelPoint(x: 5, y: 5), isTap: true); pixels.end() }
        // A finger that only rests on it changes nothing either.
        pixels.beginDimming()
        pixels.endDimming()
        #expect(glow(editor, 5, 5) == 102)
        editor.undo()
        #expect(sheet(editor).glow == nil && !editor.canUndo)
    }

    // MARK: Colors and light together

    @Test func paintingOverKeepsTheLightAndErasingTakesIt() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(5, 5)], isTap: true)
        pixels.tool = .pencil
        pixels.color = .white
        drag(editor, [(4, 4), (11, 4)])
        #expect(count(editor) == 64)
        pixels.tool = .eraser
        drag(editor, [(4, 4), (11, 4)])
        #expect(count(editor) == 56 && glow(editor, 4, 4) == 0)
        pixels.tool = .pencil
        drag(editor, [(4, 4), (11, 4)])
        #expect(count(editor) == 56)
        // Below another layer, the color is still there.
        editor.inOneStep {
            editor.change { project in
                var copy = project.sheets[0].layers[0]
                copy.id = UUID()
                project.sheets[0].layers.append(copy)
            }
        }
        pixels.tool = .eraser
        drag(editor, [(4, 8), (11, 8)])
        #expect(count(editor) == 56)
    }

    @Test func lightTravelsWithSelectedPixels() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(5, 5)], isTap: true)
        pixels.tool = .select
        drag(editor, [(4, 4), (11, 11)])
        drag(editor, [(5, 5), (37, 37)])
        #expect(count(editor) == 64 && glow(editor, 36, 36) == 255 && glow(editor, 43, 43) == 255 && glow(editor, 5, 5) == 0)
        editor.undo()
        #expect(count(editor) == 64 && glow(editor, 5, 5) == 255)
        editor.redo()
        // Half of it dark, then turned.
        pixels.tool = .glow
        pixels.selection = nil
        for y in 36..<44 { drag(editor, [(36, y), (39, y)]) }
        #expect(count(editor) == 32)
        pixels.tool = .select
        pixels.selection = PixelMask(PixelRect(x: 36, y: 36, width: 8, height: 8))
        editor.inOneStep { pixels.turnSelection() }
        #expect(count(editor) == 32 && glow(editor, 36, 43) == 255 && glow(editor, 36, 36) == 0)
        editor.inOneStep { pixels.deleteSelection() }
        #expect(sheet(editor).glow == nil)
    }

    /// Something dark that is put on a lamp hides its light, and gives it back when it goes on.
    @Test func floatingPixelsCoverTheLightBelow() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(5, 5)], isTap: true)
        pixels.tool = .select
        drag(editor, [(0, 0), (1, 1)])
        drag(editor, [(0, 0), (6, 6)])
        #expect(count(editor) == 60 && glow(editor, 6, 6) == 0)
        drag(editor, [(6, 6), (40, 40)])
        #expect(count(editor) == 64 && glow(editor, 6, 6) == 255)
    }

    @Test func copiesShineToo() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(5, 5)], isTap: true)
        pixels.tool = .select
        drag(editor, [(4, 4), (11, 11)])
        pixels.copySelection()
        pixels.selection = nil
        pixels.visibleTile = PixelPoint(x: 2, y: 2)
        editor.inOneStep { pixels.paste() }
        #expect(count(editor) == 128 && glow(editor, 32, 32) == 255 && glow(editor, 39, 39) == 255)
        // Pictures from elsewhere do not.
        pixels.selection = nil
        editor.inOneStep { pixels.place(PixelImage(width: 4, height: 4, fill: .white), on: PixelPoint(x: 0, y: 0)) }
        #expect(count(editor) == 128)
        #expect(sheet(editor).composite[0, 0] == .white)
    }

    /// A flame that shines in only one of its pictures would flicker.
    @Test func aTapReachesAllPicturesOfSomethingThatMoves() {
        let editor = makeEditor(), pixels = editor.pixels!
        editor.inOneStep { editor.change { $0.sheets[0].moving = [MovingTile(width: 16, height: 16, frames: [PixelPoint(x: 0, y: 0), PixelPoint(x: 16, y: 0)])] } }
        drag(editor, [(5, 5)], isTap: true)
        // The lamp, and the yellow row in the second picture.
        #expect(count(editor) == 80 && glow(editor, 16, 8) == 255 && glow(editor, 31, 8) == 255 && glow(editor, 16, 9) == 0)
        drag(editor, [(20, 8)], isTap: true)
        #expect(sheet(editor).glow == nil)
        // The same on the model, which shows the first picture, and with the slider.
        pixels.paintsOnModel = true
        editor.inOneStep { pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(count(editor) == 80)
        editor.inOneStep { pixels.dim(to: 0.4) }
        #expect(glow(editor, 5, 5) == 102 && glow(editor, 20, 8) == 102)
        editor.mode = .model
        editor.modeling.tool = .shade(.glow)
        editor.inOneStep { editor.modeling.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(sheet(editor).glow == nil)
        editor.undo()
        #expect(count(editor) == 80)
    }

    /// Actions for a whole tile take its light along, and nothing is left behind when the only one that shines is cleared.
    @Test func wholeTilesTakeTheirLightAlong() {
        let editor = makeEditor(), pixels = editor.pixels!
        drag(editor, [(4, 4), (11, 4)])
        pixels.focus(on: PixelPoint(x: 0, y: 0))
        editor.inOneStep { pixels.turnTile() }
        #expect(count(editor) == 8 && glow(editor, 11, 4) == 255 && glow(editor, 11, 11) == 255 && glow(editor, 4, 4) == 0)
        editor.inOneStep { pixels.shiftTile(x: 1, y: 0) }
        #expect(count(editor) == 8 && glow(editor, 12, 4) == 255)
        editor.inOneStep { pixels.clearTile() }
        #expect(sheet(editor).glow == nil)
        editor.undo()
        #expect(count(editor) == 8)
    }

    @Test func layersTakeTheirLightAlong() {
        var sheet = lampSheet()
        sheet.setGlow(200, of: PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8)))
        sheet.layers.append(PixelLayer(name: "", image: PixelImage(width: 64, height: 64)))
        sheet.layers.removeFirst()
        sheet.dropLostGlow()
        #expect(sheet.glow == nil)
    }

    // MARK: On the model

    @Test func aTapOnTheModelLightsTheTileEverywhere() throws {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.paintsOnModel = true
        pixels.tool = .glow
        editor.inOneStep { pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(count(editor) == 64)
        // All other sides show the same tile.
        let offer = try #require(pixels.offer)
        #expect(offer.bystanders.count == 9)
        // The brightness still changes before somebody decides.
        editor.inOneStep {
            pixels.beginDimming()
            pixels.dim(to: 0.5)
            pixels.endDimming()
        }
        editor.inOneStep { pixels.acceptOffer() }
        #expect(count(editor) == 64 && glow(editor, 5, 5) == 0)
        let lit = try #require(editor.project.layers[0].mesh.faces.first { $0.pixelArea != PixelRect(x: 0, y: 0, width: 16, height: 16) })
        #expect(glow(editor, lit.pixelArea.x + 5, lit.pixelArea.y + 5) == 128)
        editor.inOneStep { pixels.dim(to: 1) }
        #expect(glow(editor, lit.pixelArea.x + 5, lit.pixelArea.y + 5) == 255)
        editor.inOneStep { pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(sheet(editor).glow == nil)
        for _ in 0..<5 { editor.undo() }
        #expect(sheet(editor).glow == nil && sheet(editor).height == 64)
    }

    @Test func aStrokeOnTheModelPaintsLight() {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.paintsOnModel = true
        pixels.tool = .glow
        editor.inOneStep {
            pixels.beginStroke(touch(SIMD3(0.1, 0.9, 1), editor))
            pixels.moveStroke(touch(SIMD3(0.9, 0.9, 1), editor))
            pixels.endStroke()
        }
        #expect(count(editor) >= 12 && glow(editor, 8, 1) == 255)
        editor.inOneStep {
            pixels.beginStroke(touch(SIMD3(0.53, 0.9, 1), editor))
            pixels.moveStroke(touch(SIMD3(0.53, 0.2, 1), editor))
            pixels.endStroke()
        }
        #expect(glow(editor, 8, 1) == 0 && glow(editor, 8, 8) == 0)
    }

    /// Resting a finger on the model picks a color with other tools. Light has none.
    @Test func aSlowTapLightsToo() async throws {
        let editor = makeEditor(), pixels = editor.pixels!
        pixels.paintsOnModel = true
        pixels.tool = .glow
        let place = touch(SIMD3(0.5, 0.5, 1), editor)
        pixels.beginStroke(place)
        try await Task.sleep(for: .milliseconds(320))
        #expect(pixels.loupe == nil)
        pixels.cancelStroke()
        editor.inOneStep { _ = pixels.menu(place) }
        #expect(count(editor) == 64)
    }

    // MARK: In Model mode

    @Test func modelModeLightsLampsToo() {
        let editor = makeEditor(), modeling = editor.modeling!
        editor.mode = .model
        modeling.tool = .shade(.glow)
        #expect(editor.isNight)
        editor.inOneStep { modeling.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(count(editor) == 64)
        editor.inOneStep {
            editor.pixels.beginDimming()
            editor.pixels.dim(to: 0.6)
            editor.pixels.endDimming()
        }
        #expect(glow(editor, 5, 5) == 153)
        // Next to the model, on the frame, and on the lamp once more.
        modeling.tap(touch(SIMD3(3, 0.5, 1), editor))
        #expect(count(editor) == 64)
        editor.inOneStep { modeling.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(sheet(editor).glow == nil)
        editor.undo()
        editor.undo()
        #expect(glow(editor, 5, 5) == 255)
        // A drag goes from one thing to the next, and never touches one of them twice.
        editor.undo()
        editor.inOneStep {
            modeling.beginStroke(touch(SIMD3(0.5, 0.5, 1), editor))
            for x in stride(from: Float(0.5), through: 0.95, by: 0.05) { modeling.moveStroke(touch(SIMD3(x, 0.5, 1), editor)) }
            modeling.endStroke()
        }
        #expect(count(editor) == 256)
        modeling.beginStroke(touch(SIMD3(0.5, 0.5, 1), editor))
        #expect(count(editor) < 256)
        modeling.cancelStroke()
        #expect(count(editor) == 256)
    }

    // MARK: Lamps

    @Test func aLampIsOneLightInItsMiddle() throws {
        var project = Project.starter()
        project.sheets = [lampSheet()]
        project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8)))
        let sheet = project.sheets[0], light = [sheet.id: try #require(SheetLight(sheet))]
        var mesh = Mesh()
        mesh.addBlock(at: SIMD3(2, 3, 4), size: 0.5, uv: { _ in Look.tile(0, 0) }, sheet: sheet.id)
        let block = MeshLamps(mesh, lights: light).lamps
        #expect(block.count == 1)
        #expect(simd_distance(block[0].place, SIMD3(2.25, 3.25, 4.25)) < 0.01 && simd_length(block[0].facing) < 0.01)
        #expect(block[0].power.x > block[0].power.z)
        #expect(MeshLamps(mesh, lights: light).faces.count == 6)
        // A window in a wall shines to the outside, and a tile on its own to both sides.
        mesh = Mesh()
        for x in 0..<3 { for y in 0..<3 {
            let corner = SIMD3(Float(x), Float(y), 0), isWindow = x == 1 && y == 1
            mesh.setFace([corner, corner + .right, corner + .right + .up, corner + .up], uv: isWindow ? Look.tile(0, 0) : Look.tile(1, 0), sheet: sheet.id)
        } }
        let window = MeshLamps(mesh, lights: light).lamps
        #expect(window.count == 1 && simd_distance(window[0].place, SIMD3(1.5, 1.5, 0)) < 0.05 && window[0].facing.z > 0.99)
        mesh = Mesh()
        mesh.setFace([.zero, .right, .right + .up, .up], uv: Look.tile(0, 0), sheet: sheet.id)
        #expect(MeshLamps(mesh, lights: light).lamps.first?.facing == .zero)
        // Moving something else changes nothing, and moving the lamp does.
        let before = MeshLamps(mesh, lights: light)
        mesh.updateVertices([0]) { $1.position.y -= 0.5 }
        #expect(MeshLamps(mesh, lights: light, after: before).lamps == MeshLamps(mesh, lights: light).lamps)
        #expect(MeshLamps(mesh, lights: light, after: before).lamps != before.lamps)
        mesh = Mesh()
        mesh.setFace([.zero, .right, .right + .up, .up], uv: Look.tile(0, 0), sheet: sheet.id)
        // Four times the size gives off four times the light.
        #expect(abs(block[0].power.x / 6 * 4 - MeshLamps(mesh, lights: light).lamps[0].power.x) < 0.001)
    }

    @Test func largeFieldsBecomeAFewLights() throws {
        var project = Look.hills(tiles: 20_000)
        project.sheets[0].setGlow(255, of: PixelMask(project.sheets[0].bounds))
        let light = [project.sheets[0].id: try #require(SheetLight(project.sheets[0]))], mesh = project.layers[0].mesh
        let lamps = MeshLamps(mesh, lights: light).lamps
        #expect((4...16).contains(lamps.count) && lamps.allSatisfy { $0.facing.y > 0.5 })
        #expect(MeshLamps(mesh, lights: light).lamps == lamps)
    }

    /// A lamp in a room must not light the floor outside. One on a post does.
    @Test func wallsHideTheFloor() {
        let lamp = Lamp(place: SIMD3(0, 1, 0), width: 0.1, power: .one, facing: .zero)
        var post = Mesh(), room = Mesh()
        post.addBlock(at: SIMD3(-0.05, 0, -0.05), size: 0.1, uv: { _ in Look.tile(0, 0) }, sheet: UUID())
        room.addBlock(at: SIMD3(-2, 0.1, -2), size: 4, uv: { _ in Look.tile(0, 0) }, sheet: UUID())
        #expect(lamp.view(of: 0, within: 6, past: TriangleTree([post])) > 0.9 && lamp.view(of: 0, within: 6, past: TriangleTree([room])) == 0)
        #expect(lamp.view(of: 0, within: 6, past: TriangleTree([])) == 1)
    }

    /// A fire shows several pictures in turn, and lights the room with all of them.
    @Test func movingTilesShineWithAllTheirPictures() throws {
        var sheet = lampSheet()
        sheet.moving = [MovingTile(width: 16, height: 16, frames: [PixelPoint(x: 0, y: 0), PixelPoint(x: 16, y: 0)])]
        sheet.setGlow(255, of: PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8)))
        let first = PixelRect(x: 0, y: 0, width: 16, height: 16), alone = try #require(SheetLight(sheet)?.part(first))
        #expect(alone.count == 32)
        sheet.setGlow(255, of: PixelMask(PixelRect(x: 16, y: 8, width: 16, height: 1)))
        let both = try #require(SheetLight(sheet)?.part(first))
        #expect(both.count == 40 && both.color.x > alone.color.x)
    }

    // MARK: Pictures

    /// A block that shines on all sides, with nothing behind it.
    private func lampFrame(night: Float, isShining: Bool = true) -> SceneFrame {
        var project = Project.starter()
        project.sheets = [Sheet(name: "Lamp", image: PixelImage(width: 16, height: 16, fill: yellow), tileSize: 16)]
        if isShining { project.sheets[0].setGlow(255, of: PixelMask(project.sheets[0].bounds)) }
        project.layers[0].mesh.addBlock(at: SIMD3(-0.5, 0, -0.5), size: 1, uv: { _ in Look.tile(0, 0) }, sheet: project.sheets[0].id)
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 0, pitch: 0, distance: 6))
        frame.night = night
        return frame
    }

    private func picture(_ frame: SceneFrame, width: Int, height: Int, background: RGBA? = nil) throws -> PixelImage {
        let renderer = try #require(Renderer.pictures)
        return try #require(renderer.picture(of: frame, width: width, height: height, background: background))
    }

    private func distance(_ a: RGBA, _ b: RGBA) -> Int { max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b))) }

    @Test func whatShinesKeepsItsColorAtNight() throws {
        func middle(night: Float, isShining: Bool) throws -> RGBA { try picture(lampFrame(night: night, isShining: isShining), width: 300, height: 300)[150, 150] }
        #expect(distance(try middle(night: 1, isShining: true), yellow) < 30)
        #expect(try middle(night: 1, isShining: false).r < yellow.r / 2)
        // By day it is only a little brighter than everything else.
        #expect(distance(try middle(night: 0, isShining: true), try middle(night: 0, isShining: false)) < 40)
    }

    /// The light in the air stays in pictures that are placed on top of something else.
    /// Lamps can lie on a wall, in the same layer. How much light there is must not depend on chance while the camera turns.
    @Test func lampsOnWallsStayCalm() throws {
        var project = Project.starter(), image = PixelImage(width: 32, height: 16, fill: RGBA(r: 60, g: 60, b: 70, a: 255))
        image.stamp(PixelImage(width: 16, height: 16, fill: yellow), x: 16, y: 0)
        project.sheets = [Sheet(name: "Lamp", image: image, tileSize: 16)]
        project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 16, y: 0, width: 16, height: 16)))
        func tile(_ x: Float, _ y: Float, _ column: Int) {
            project.layers[0].mesh.setFace([SIMD3(x, y, 0), SIMD3(x + 1, y, 0), SIMD3(x + 1, y + 1, 0), SIMD3(x, y + 1, 0)], uv: Look.tile(column, 0), sheet: project.sheets[0].id)
        }
        for x in -4..<4 { for y in 0..<4 { tile(Float(x), Float(y), 0) } }
        tile(-0.3, 1.4, 1)
        /// All light around the lamp, but not on it.
        func light(_ step: Int) throws -> Double {
            var frame = Look.frame(project, OrbitCamera(target: SIMD3(0.2, 1.9, 0), yaw: 0.5 + Float(step) * 0.02, pitch: 0.2, distance: 5))
            frame.night = 1
            let picture = try Look.canvas(frame, width: 300, height: 220, scale: 1, detail: ImageDetail(isFine: false)), size = CGSize(width: 300, height: 220)
            var sum = 0.0
            for x in stride(from: Float(-1.8), to: 2.2, by: 0.1) {
                for y in stride(from: Float(0.4), to: 3.4, by: 0.1) where abs(x - 0.2) > 0.65 || abs(y - 1.9) > 0.65 {
                    guard let place = frame.camera.project(SIMD3(x, y, 0), in: size) else { continue }
                    sum += pow(Double(picture[Int(place.x), Int(place.y)].r) / 255, 2.2)
                }
            }
            return sum
        }
        let values = try (0..<20).map(light), jump = zip(values, values.dropFirst()).map { abs($0 - $1) }.max()! / values.max()!
        #expect(values.min()! > 1 && jump < 0.05, "\(jump) of \(values)")
    }

    @Test func clearPicturesKeepTheHalo() throws {
        let clear = try picture(lampFrame(night: 1), width: 400, height: 400), blue = RGBA(r: 20, g: 24, b: 60, a: 255)
        let filled = try picture(lampFrame(night: 1), width: 400, height: 400, background: blue)
        // Just above the block, and far away from it.
        let edge = try #require((0..<400).first { clear[200, $0].a == 255 })
        #expect((20...250).contains(clear[200, edge - 8].a) && clear[4, 4].a == 0)
        #expect(clear[200, edge - 8].r > clear[200, edge - 8].b)
        for y in stride(from: 2, to: edge - 2, by: 5) { #expect(distance(clear[200, y].over(blue), filled[200, y]) < 20, "row \(y)") }
    }

    /// A GIF only has pixels that are there or not, so there is no light in empty air.
    @Test func hardEdgesHaveNoHalo() async throws {
        let renderer = try #require(Renderer.pictures)
        var frame = lampFrame(night: 1)
        frame.light.castsShadows = false
        func faint(_ style: PictureStyle) async throws -> Int {
            let image = Renderer.image(from: try await renderer.texture(of: frame, style: style, width: 96, height: 96))
            #expect(image[48, 48].a == 255 && image[2, 2].a == 0)
            return image.pixels.count { $0.a > 0 && $0.a < 255 }
        }
        #expect(try await faint(PictureStyle(isPixelated: true, hasHardEdges: true)) == 0)
        #expect(try await faint(PictureStyle(isPixelated: true)) > 20)
    }

    /// Large pictures are drawn in pieces, and light crosses from one to the next.
    @Test func piecesOfAPictureFitTogether() throws {
        // The first piece ends in the middle of the block.
        let picture = try picture(lampFrame(night: 1), width: 4096, height: 1200, background: .black)
        for y in stride(from: 10, to: 1190, by: 12) {
            let steps = (2040..<2056).map { distance(picture[$0, y], picture[$0 + 1, y]) }
            #expect(steps[7] <= 4, "row \(y): \(steps)")
        }
        let edge = try #require((0..<1200).first { picture[2048, $0].r > 200 })
        #expect((20..<200).contains(picture[2048, edge - 30].r))
    }

    /// Collisions are never a part of the picture. They neither shine nor hide the floor from a lamp.
    @Test func collisionsGiveNoLight() throws {
        let plain = lampFrame(night: 1)
        var frame = plain
        let id = frame.project.objects[0].id
        #expect(frame.project.addCollision(.exact, to: id) != nil && frame.project.addCollision(.box, to: id) != nil)
        let before = try picture(plain, width: 300, height: 300)
        #expect(try picture(frame, width: 300, height: 300).pixels == before.pixels && before[150, 150].a == 255)
        // With the model hidden, nothing is left, although the exact collision still shows the tile that shines.
        for index in frame.project.layers.indices where !frame.project.layers[index].isCollision { frame.project.layers[index].isVisible = false }
        #expect(try picture(frame, width: 300, height: 300).pixels.allSatisfy { $0.a == 0 })
    }

    /// The light bulb has nothing to do on a collision, not even on the model behind it.
    @Test func theToolLeavesCollisionsAlone() {
        let editor = makeEditor(), modeling = editor.modeling!
        editor.mode = .model
        editor.addCollision(.exact, to: editor.project.objects[0].id)
        editor.activeLayerID = editor.project.layers.first(where: \.isCollision)?.id
        modeling.tool = .shade(.glow)
        editor.inOneStep { modeling.tap(touch(SIMD3(0.5, 0.5, 1), editor)) }
        #expect(modeling.editsCollision && sheet(editor).glow == nil && editor.notice != nil)
    }

    // MARK: Remembering

    @Test func theToolComesBackTheWayItWasLeft() throws {
        let editor = makeEditor()
        editor.pixels.glowStrength = 0.3
        let data = try JSONEncoder().encode(editor.toolMemory)
        let other = Editor(document: ProjectDocument(project: editor.project))
        other.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: data)
        #expect(other.pixels.tool == .glow && other.pixels.glowStrength == 0.3)
        // Files from before know nothing about it, and still bring back everything else.
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]), pixels = try #require(old["pixels"] as? [String: Any])
        pixels["glowStrength"] = nil
        old["pixels"] = pixels
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(memory.pixels.glowStrength == nil && memory.pixels.tool == .glow)
    }

    @Test func bothTimesOfDayHaveABackground() throws {
        var settings = RenderSettings()
        let day = settings.topColor
        settings.isNight = true
        #expect(settings.isNight && settings.topColor != day)
        settings.topColor = .black
        #expect(try JSONDecoder().decode(RenderSettings.self, from: JSONEncoder().encode(settings)) == settings)
        settings.isNight = false
        #expect(!settings.isNight && settings.topColor == day)
        settings.isNight = true
        #expect(settings.topColor == .black)
        // Settings from before there were nights.
        let old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(RenderSettings())) as? [String: Any])
        #expect(old["backdropByDay"] == nil && old["backdropAtNight"] == nil)
        #expect(try JSONDecoder().decode(RenderSettings.self, from: JSONSerialization.data(withJSONObject: old)) == RenderSettings())
    }

    @Test func itGetsDarkWhileSomebodyMakesALamp() {
        let editor = makeEditor()
        #expect(editor.isNight && editor.needsNight)
        #expect(editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: size, isPreview: true).night == 1)
        editor.pixels.tool = .pencil
        #expect(!editor.isNight)
        var nightfall = Nightfall()
        #expect(nightfall.amount(isNight: true, at: 10) == 1 && !nightfall.isMoving)
        var shown: [Float] = []
        for step in 0..<60 { shown.append(nightfall.amount(isNight: false, at: 11 + Double(step) / 60)) }
        #expect(shown[0] == 1 && shown[12] < 0.9 && shown[12] > 0.1 && shown[59] == 0 && !nightfall.isMoving)
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0 >= $1 })
    }

    /// The interface goes dark along with the canvas, and gets back exactly the look that it had.
    @Test func theLookOfTheAppComesBack() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), screen = UIViewController(), look = NightLook.Controller()
        window.rootViewController = screen
        window.overrideUserInterfaceStyle = .light
        screen.addChild(look)
        screen.view.addSubview(look.view)
        look.didMove(toParent: screen)
        window.isHidden = false
        defer { window.isHidden = true }
        func show(_ isDark: Bool) async throws -> [UIUserInterfaceStyle] {
            look.isDark = isDark
            try await Task.sleep(for: .seconds(Nightfall.duration))
            return [window.overrideUserInterfaceStyle, screen.overrideUserInterfaceStyle]
        }
        #expect(try await show(true) == [.dark, .dark])
        #expect(try await show(false) == [.light, .unspecified])
        #expect(try await show(true) == [.dark, .dark])
        // When a project closes at night, the main menu below is bright right away.
        screen.beginAppearanceTransition(false, animated: false)
        #expect(window.overrideUserInterfaceStyle == .light && screen.overrideUserInterfaceStyle == .dark)
        screen.endAppearanceTransition()
    }

    /// No switch in the view options may be without effect.
    @Test func nightAndLightGoTogether() {
        let editor = makeEditor(), settings = CanvasSettings.shared
        editor.mode = .model
        defer { (settings.isNight, settings.isLit) = (false, true) }
        settings.isLit = false
        settings.showsNight = true
        #expect(settings.isLit && editor.isNight)
        settings.isLit = false
        #expect(!settings.showsNight && !editor.isNight)
        settings.isLit = true
        #expect(editor.isNight)
        settings.showsNight = false
        #expect(settings.isLit && !editor.isNight)
    }

    @Test func symbolsExist() {
        for name in ["lightbulb", "lightbulb.fill", "lightbulb.min", "lightbulb.max", "lightbulb.slash"] { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }
}
