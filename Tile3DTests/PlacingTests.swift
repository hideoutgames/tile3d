import CoreGraphics
import Foundation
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
        let sheet = Project.blocks()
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

    @MainActor @Test func everythingPlacedIsAnObjectOfItsOwn() throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        let crate = SamplePiece.crate.project
        editor.place(crate, name: "Crate")
        // The empty object of a new project makes room.
        #expect(editor.project.objects.map(\.name) == ["Crate"])
        let first = editor.project.activeObject
        #expect(first.origin == first.foot)
        #expect(editor.modeling.selectionBounds?.min == first.bounds?.min && editor.modeling.selectionBounds?.max == first.bounds?.max)

        // Dropped from above, the second one stands on the first.
        editor.place(crate, name: "Crate", along: Ray(origin: first.origin + SIMD3(0, 9, 0), direction: SIMD3(0, -1, 0)))
        #expect(editor.project.activeObject.origin == first.origin + SIMD3(0, 1, 0))
        editor.place(SamplePiece.barrel.project, name: "Barrel")
        #expect(editor.project.objects.map(\.name) == ["Crate", "Crate 2", "Barrel"])
        #expect(editor.project.activeObject.name == "Barrel")
        #expect(Set(editor.project.allLayers.map(\.id)).count == 3)
        #expect(editor.project.sheets.count == 1)
    }

    /// Files that are dropped together are one step for undo, stand next to each other, and are all in hand.
    @MainActor @Test(.timeLimit(.minutes(1))) func droppedFilesAreOneStep() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), folder = TemporaryFolder()
        let files = try ["Crate", "Barrel", "Lamp"].map { name in
            let file = folder.url.appending(path: "\(name).tile3d", directoryHint: .isDirectory)
            try ProjectPackage.write(SamplePiece.crate.project).write(to: file, originalContentsURL: nil)
            return file
        }
        let steps = editor.changeCount
        editor.place(files, in: folder, along: Ray(origin: SIMD3(3.5, 9, 2.5), direction: SIMD3(0, -1, 0)))
        while editor.changeCount == steps { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.changeCount == steps + 1 && editor.project.objects.map(\.name) == ["Barrel", "Crate", "Lamp"])
        #expect(editor.modeling.selection.objects == Set(editor.project.objects.map(\.id)))
        let bounds = try editor.project.objects.map { try #require($0.bounds) }
        #expect(bounds[0].min == SIMD3(3, 0, 2))
        for (index, one) in bounds.enumerated() {
            for other in bounds[(index + 1)...] { #expect((simd_min(one.max, other.max) - simd_max(one.min, other.min)).min() < 0.01) }
            #expect(simd_distance(one.min, bounds[0].min) < 3)
        }
    }

    /// Several taps in the library must not put everything into the same place.
    @MainActor @Test(arguments: [Float(0.6), 2.2, 3.9, 5.4]) func tapsPutThingsNextToEachOther(yaw: Float) throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        editor.camera.yaw = yaw
        for _ in 0..<5 { editor.place(SamplePiece.tree.project, name: "Tree") }
        let trees = try editor.project.objects.map { try #require($0.bounds) }
        #expect(trees.count == 5)
        for (index, tree) in trees.enumerated() {
            #expect(abs(tree.min.y) < 0.01)
            for other in trees[(index + 1)...] {
                let shared = simd_min(tree.max, other.max) - simd_max(tree.min, other.min)
                #expect(shared.min() < 0.1, "\(shared)")
            }
        }
        // The first one stands where the camera looks, the second beside it.
        let view = CGSize(width: 1000, height: 1000)
        let places = trees.map { editor.camera.project(($0.min + $0.max) / 2, in: view)! }
        #expect(abs(places[0].x - 500) < 100 && places[1].x > places[0].x + 100)
    }

    /// Blocks are hollow, but that does not mean that there is room inside of them. They do not pile up either.
    @MainActor @Test(arguments: [Float(0.6), 2.2, 3.9, 5.4], [Float(8), 16, 40]) func blocksStandInRows(yaw: Float, height: Float) throws {
        var block = Project.tileSet(), part = Sculptor()
        part.box(.zero, SIMD3(16, height, 16), Tile.planks)
        block.layers[0].mesh = part.mesh
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        editor.camera.yaw = yaw
        for _ in 0..<6 { editor.place(block, name: "Block") }
        let blocks = try editor.project.objects.map { try #require($0.bounds) }
        #expect(blocks.count == 6 && Set(blocks.map { $0.min * 16 }).count == 6)
        #expect(blocks.allSatisfy { abs($0.min.y) < 1e-4 })
    }

    @MainActor @Test func smallThingsGoOnATableAndNothingGoesIntoAHouse() throws {
        var table = Project.tileSet(), top = Sculptor(), cup = Project.tileSet(), small = Sculptor()
        top.box(SIMD3(-24, 0, -24), SIMD3(48, 14, 48), Tile.planks)
        table.layers[0].mesh = top.mesh
        small.box(.zero, SIMD3(4, 5, 4), Tile.planks)
        cup.layers[0].mesh = small.mesh
        let editor = Editor(document: ProjectDocument(project: table))
        editor.camera.target = SIMD3(0, 0.9, 0)
        editor.place(cup, name: "Cup")
        #expect(try #require(editor.project.activeObject.bounds).min.y == 14.0 / 16)

        var house = Project.tileSet(), walls = Sculptor()
        walls.box(SIMD3(-32, 0, -32), SIMD3(64, 64, 64), Tile.planks)
        house.layers[0].mesh = walls.mesh
        let street = Editor(document: ProjectDocument(project: house))
        street.camera.target = SIMD3(0, 1, 0)
        street.place(SamplePiece.crate.project, name: "Crate")
        let crate = try #require(street.project.activeObject.bounds)
        #expect(crate.min.y == 0 && (crate.min.x >= 2 || crate.max.x <= -2 || crate.min.z >= 2 || crate.max.z <= -2))
    }

    /// The ground is no reason to go away.
    @MainActor @Test func tapsStandOnTheLandOfAScene() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(StarterScene.tower.open())))
        let land = editor.project.objects.flatMap(\.layers).compactMap(\.mesh.bounds).map(\.max.y).max()!
        editor.camera.target = SIMD3(0, 1, 0)
        editor.place(SamplePiece.crate.project, name: "Crate")
        let crate = try #require(editor.project.activeObject.bounds)
        #expect(crate.min.y > -0.5 && crate.max.y < land)
    }

    @MainActor @Test func theFirstModelIsSeenAsAWhole() throws {
        let editor = Editor(document: ProjectDocument(project: .starter())), view = CGSize(width: 1000, height: 1000), start = editor.settledCamera
        editor.place(SamplePiece.crate.project, name: "Crate")
        // There is no need to come closer to something small.
        #expect(editor.settledCamera.distance == start.distance && editor.settledCamera.target == start.target)
        editor.undo()
        editor.place(try #require(StarterScene.tower.open()), name: "Tower")
        let bounds = try #require(editor.project.bounds), camera = editor.settledCamera
        #expect(camera.distance > start.distance)
        for corner in [bounds.min, bounds.max, SIMD3(bounds.min.x, bounds.max.y, bounds.max.z), SIMD3(bounds.max.x, bounds.min.y, bounds.min.z)] {
            let place = try #require(camera.project(corner, in: view))
            #expect(CGRect(origin: .zero, size: view).contains(place))
        }
        // Whatever comes later stands beside it, and the view stays.
        editor.place(SamplePiece.crate.project, name: "Crate")
        #expect(editor.settledCamera.distance == camera.distance)
    }

    @MainActor @Test func anEmptyObjectWithANameStays() throws {
        var project = Project.tileSet()
        project.objects[0].name = "Castle"
        let editor = Editor(document: ProjectDocument(project: project))
        editor.place(SamplePiece.wall.project, name: "Wall")
        #expect(editor.project.objects.map(\.name) == ["Castle", "Wall"])
    }

    /// What comes from the library goes on moving, and two of a kind do not share their parts.
    @MainActor @Test func thingsBringTheirMotionsAlong() throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        for _ in 0..<2 { editor.place(SamplePiece.cat.project, name: "Cat") }
        #expect(editor.project.objects.count == 2)
        for cat in editor.project.objects {
            let parts = Set(cat.layers.map(\.id)), clip = try #require(cat.clips.first)
            #expect(clip.tracks.count == 4 && clip.tracks.allSatisfy { if case .layer(let id) = $0.target { parts.contains(id) } else { false } })
            let head = try #require(cat.layers.first { $0.name == "Head" })
            #expect(cat.layers.first { $0.name == "Ear" }?.parent == head.id)
        }
        #expect(Set(editor.project.allLayers.map(\.id)).count == 10)
    }

    @MainActor @Test func aFigureKeepsItsBonesAndMotions() throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        let hero = try #require(StarterScene.hero.open())
        let ray = Ray(origin: SIMD3(5, 9, 3), direction: SIMD3(0, -1, 0))
        editor.place(hero, name: "Hero", along: ray)
        let placed = editor.project.activeObject
        #expect(placed.hasRig && placed.clips.map(\.name) == hero.clips.map(\.name))
        let way = placed.skeleton.bones[0].head - hero.skeleton.bones[0].head
        #expect(simd_distance(way, placed.origin - hero.activeObject.origin) < 1e-4 && way.x > 4)

        // Saved and placed once more, it is still the same figure, and stands in the middle.
        let saved = try #require(editor.project.piece(placed.id))
        #expect(saved.activeObject.origin == .zero && saved.hasRig)
        editor.place(saved, name: "Hero", along: ray)
        #expect(editor.project.objects.map(\.name) == ["Hero", "Hero 2"])
        #expect(editor.project.activeObject.clips.count == hero.clips.count)
    }

    @MainActor @Test func aSceneKeepsItsArrangement() throws {
        var scene = SamplePiece.crate.project
        var barrel = SamplePiece.barrel.project.activeObject
        barrel.name = "Barrel"
        barrel.transform(by: simd_float4x4(translation: SIMD3(3, 0, 0)))
        scene.add(barrel)
        let editor = Editor(document: ProjectDocument(project: .tileSet()))
        editor.place(scene, name: "Cellar", along: Ray(origin: SIMD3(-4, 9, 2), direction: SIMD3(0, -1, 0)))
        let placed = editor.project.objects
        #expect(placed.map(\.name) == scene.objects.map(\.name))
        #expect(simd_distance(placed[1].origin - placed[0].origin, scene.objects[1].origin - scene.objects[0].origin) < 1e-4)
    }

    /// What is saved from a scene stands in the middle of its own, whatever its place was.
    @MainActor @Test func savedPiecesStandOnTheirOwn() throws {
        var project = Project.starter()
        project.sheets.append(.tileSet)
        let editor = Editor(document: ProjectDocument(project: project))
        #expect(editor.project.piece(editor.project.activeObjectID) == nil)
        editor.place(SamplePiece.lamp.project, name: "Lamp", along: Ray(origin: SIMD3(7, 9, -3), direction: SIMD3(0, -1, 0)))
        let lamp = try #require(editor.project.piece(editor.project.activeObjectID))
        #expect(lamp.objects.map(\.name) == ["Lamp"] && lamp.sheets.map(\.name) == [Sheet.tileSet.name])
        let foot = try #require(lamp.activeObject.foot)
        #expect(lamp.activeObject.origin == .zero && simd_length(foot) < 1e-4)

        editor.modeling.select(faces: [0, 1])
        let tiles = try #require(editor.modeling.selectedMesh)
        let part = try #require(editor.project.piece(of: tiles, named: "Part")), middle = try #require(part.activeObject.foot)
        #expect(part.layers.map(\.mesh.faces.count) == [2] && simd_length(middle) < 1e-4)
    }
}
