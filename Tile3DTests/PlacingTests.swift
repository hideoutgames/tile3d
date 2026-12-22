import simd
import Testing
@testable import Tile3D

struct PlacingTests {
    private let pixel: Float = 1 / 16

    private func object(_ size: SIMD3<Float>) throws -> PlacedObject {
        var project = Project.tileSet()
        var part = Sculptor()
        part.box(-size / 2, size, Tile.planks)
        project.layers[0].mesh = part.mesh
        return try #require(PlacedObject(project, pixelsPerUnit: 16))
    }

    @Test func aCrateFillsItsCell() throws {
        let crate = try object(SIMD3(16, 16, 16))
        let offset = crate.offset(to: SIMD3(2.3, 0, -0.6), cell: 1, pixel: pixel)
        #expect(crate.low + offset == SIMD3(2, 0, -1))
    }

    @Test func aSmallThingStandsInTheMiddleOfACell() throws {
        let barrel = try object(SIMD3(14, 16, 14))
        let offset = barrel.offset(to: SIMD3(2.9, 0, 0.1), cell: 1, pixel: pixel)
        #expect(simd_distance((barrel.low + barrel.high) / 2 + offset, SIMD3(2.5, 0.5, 0.5)) < 1e-4)
    }

    @Test func everythingStaysOnThePixelGrid() throws {
        let thing = try object(SIMD3(13, 5, 21))
        for cell in [Float(0), 1] {
            let low = (thing.low + thing.offset(to: SIMD3(0.77, 0.25, 1.23), cell: cell, pixel: pixel)) * 16
            #expect(simd_distance(low, low.rounded(.toNearestOrAwayFromZero)) < 1e-3)
        }
    }

    @Test func anotherPixelDensityKeepsThePixels() throws {
        let sheet = BuiltInTemplate.blocks.project
        var project = sheet
        project.layers[0].mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: [.zero, .zero, .zero, .zero], sheet: sheet.sheets[0].id)
        // One tile of 18 pixels is a little longer than one unit of 16 pixels.
        let placed = try #require(PlacedObject(project, pixelsPerUnit: 16))
        #expect(abs(placed.size.x - 18.0 / 16) < 1e-5)
    }

    @Test func objectsLandOnTopAndInFrontOfThings() throws {
        var project = Project.tileSet()
        var block = Sculptor()
        block.box(.zero, SIMD3(32, 32, 32), Tile.stoneBrick)
        project.layers[0].mesh = block.mesh
        let crate = try object(SIMD3(16, 16, 16))

        let above = try #require(project.landing(of: crate, along: Ray(origin: SIMD3(1, 9, 1), direction: SIMD3(0, -1, 0))))
        #expect(simd_distance(above, SIMD3(1, 2, 1)) < 1e-4)

        // Aimed at the front of the block, the crate stands on the ground before it.
        let front = try #require(project.landing(of: crate, along: Ray(origin: SIMD3(1, 1, 9), direction: SIMD3(0, 0, -1))))
        #expect(abs(front.y) < 1e-4)
        #expect(front.z > 2.49 && front.z < 2.6)

        let ground = try #require(project.landing(of: crate, along: Ray(origin: SIMD3(8, 5, 0), direction: SIMD3(0, -1, 0))))
        #expect(simd_distance(ground, SIMD3(8, 0, 0)) < 1e-4)
        #expect(project.landing(of: crate, along: Ray(origin: SIMD3(8, 5, 0), direction: SIMD3(0, 1, 0))) == nil)
    }

    @MainActor @Test func placingAndUndoingAnObject() throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        let crate = try #require(StarterObject.crate.open())
        editor.place(crate, name: "Crate")
        #expect(editor.project.layers.map(\.name) == ["Crate"])
        #expect(editor.project.sheets.count == 1)
        #expect(editor.modeling.selection.faces.count == crate.layers[0].mesh.faces.count)
        editor.place(crate, name: "Crate")
        editor.place(try #require(StarterObject.barrel.open()), name: "Barrel")
        #expect(editor.project.layers.map(\.name) == ["Crate", "Barrel"])
        #expect(editor.project.layers[0].mesh.faces.count == 2 * crate.layers[0].mesh.faces.count)
    }

    @MainActor @Test func objectsKeepOnlyTheSheetsTheyUse() throws {
        var project = Project.starter()
        project.sheets.append(.tileSet)
        let editor = Editor(document: ProjectDocument(project: project))
        #expect(editor.objectToSave == nil)
        editor.place(try #require(StarterObject.lamp.open()), name: "Lamp")
        let saved = try #require(editor.objectToSave)
        #expect(saved.sheets.map(\.name) == [Sheet.tileSet.name])
        #expect(saved.layers.map(\.name) == ["Lamp"])
    }
}
