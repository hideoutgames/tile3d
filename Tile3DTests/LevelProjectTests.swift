import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Levels as a part of a project: what happens to them when something else in the app does its work.
@MainActor
struct LevelProjectTests {
    private let editor: Editor
    private let object: UUID

    init() {
        editor = Editor(document: ProjectDocument(project: LevelPictures.village()))
        object = editor.project.objects[0].id
    }

    private func edit(_ body: (inout Project) -> Void) { editor.inOneStep { editor.change(nil, body) } }

    private var layers: [ModelLayer] { editor.project.objects.first { $0.id == object }!.layers }
    private var collision: Mesh { layers[2].mesh }

    /// The tiles have to be the ones that the grid makes, whatever has happened to it.
    private func expectMade(_ project: Project? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        for object in (project ?? editor.project).objects where object.isLevel {
            for stack in object.levelStacks {
                let made = LevelMesher().meshes(of: object.levelStack(stack), layers: stack.map { object.layers[$0].id })
                for (index, tiles) in zip(stack, made) {
                    let mesh = object.layers[index].mesh
                    #expect(mesh.faces == tiles.mesh.faces, sourceLocation: sourceLocation)
                    #expect(mesh.vertices.count == tiles.mesh.vertices.count, sourceLocation: sourceLocation)
                    #expect(zip(mesh.vertices, tiles.mesh.vertices).allSatisfy { simd_distance($0.position, $1.position) < 1e-3 }, sourceLocation: sourceLocation)
                }
            }
        }
    }

    @Test func tilesFollowTheGrid() {
        expectMade()
        let before = layers, count = before[0].mesh.faces.count, shapes = collision.pieces.count
        edit { $0.layers[0].level![SIMD2(12, 14)].setHeight(4) }
        expectMade()
        #expect(layers[0].mesh.faces.count == count + 16)
        #expect(collision.pieces.count > shapes)
        // The flowers know nothing about it, and keep their tiles.
        #expect(layers[1].mesh.faces == before[1].mesh.faces)
        // Unless they are on it.
        edit { $0.layers[0].level![SIMD2(2, 14)].setHeight(2) }
        expectMade()
        #expect(layers[1].mesh.bounds!.max.y > before[1].mesh.bounds!.max.y - 0.001)
        #expect(layers[1].mesh.faces != before[1].mesh.faces || layers[1].mesh.vertices != before[1].mesh.vertices)
        editor.undo()
        editor.undo()
        #expect(layers.map(\.mesh.faces) == before.map(\.mesh.faces) && layers.map(\.mesh.vertices) == before.map(\.mesh.vertices))
        editor.redo()
        #expect(layers[0].mesh.faces.count == count + 16)
        expectMade()
    }

    /// Collisions wait for the end of a drag.
    @Test func dragsAreOneStep() {
        let before = collision
        editor.beginChange()
        for height in 1...3 { editor.change { $0.layers[0].level![SIMD2(12, 14)].setHeight(height) } }
        #expect(collision.revision == before.revision)
        expectMade()
        editor.endChange()
        editor.endMoment()
        #expect(collision.revision != before.revision)
        editor.undo()
        #expect(collision.faces == before.faces && collision.vertices == before.vertices)
        editor.beginChange()
        editor.change { $0.layers[0].level![SIMD2(12, 14)].setHeight(5) }
        editor.cancelChange()
        #expect(collision.vertices == before.vertices)
        expectMade()
    }

    @Test func historyOnlyKeepsTheGrid() throws {
        let past = editor.project
        edit { $0.layers[0].level![SIMD2(12, 14)].setHeight(4) }
        let memory = ProjectMemory(past, comparedTo: editor.project)
        #expect(memory.shapeCount == 0)
        // The same after it was written to a file.
        let steps = try JSONDecoder().decode(StoredSteps.self, from: JSONEncoder().encode(StoredSteps([memory]))), restored = try #require(steps.memories.first).restored(from: editor.project)
        expectMade(restored)
        #expect(restored.layers.map(\.mesh.faces.count) == past.layers.map(\.mesh.faces.count))
        #expect(restored.layers[2].mesh.vertices == past.layers[2].mesh.vertices)
    }

    @Test func levelsCanBeMoved() {
        let way = simd_float4x4(translation: SIMD3(3, 1, -2), rotation: simd_quatf(angle: .pi / 2, axis: .up), scale: .one)
        edit { $0.updateObject(object) { $0.transform(by: way) } }
        expectMade()
        edit { $0.layers[0].level![SIMD2(12, 14)].setHeight(4) }
        expectMade()
        let top = way.transform(point: SIMD3(12.5, 4, 14.5))
        #expect(layers[0].mesh.hit(Ray(origin: top + SIMD3(0, 5, 0), direction: -.up)).map { abs($0.distance - 5) < 1e-3 } == true)
        // A finger finds the cell where it is now.
        let stack = layers.first.map { LevelStack(maps: [$0.level!]) }!
        #expect(stack.hit(Ray(origin: top + SIMD3(0, 5, 0), direction: -.up))?.cell == SIMD2(12, 14))
        // A mirrored one still shows its tiles to the outside.
        edit { $0.updateObject(object) { $0.transform(by: simd_float4x4(scale: SIMD3(-1, 1, 1))) } }
        edit { $0.layers[0].level![SIMD2(12, 14)].setHeight(1) }
        expectMade()
    }

    /// A layer that was moved away from the others lies on nothing any more.
    @Test func layersCanBeMovedAlone() {
        let flowers = layers[1].id
        edit { $0.transformLayers([flowers], by: simd_float4x4(translation: SIMD3(0, 5, 0))) }
        expectMade()
        #expect(editor.project.objects[0].levelStacks == [[0], [1]])
        edit { $0.layers[1].level![SIMD2(0, 0)].floor = 1 }
        expectMade()
        #expect(layers[1].mesh.bounds!.min.y >= 5)
    }

    @Test func linkedCopiesFollow() throws {
        var copy: UUID?
        edit { project in
            copy = project.addLinkedCopy(of: object, named: "Copy")
            project.updateObject(copy!) { $0.transform(by: simd_float4x4(translation: SIMD3(30, 0, 0))) }
        }
        edit { project in project.within(object) { $0.layers[0].level![SIMD2(12, 14)].setHeight(4) } }
        expectMade()
        let other = try #require(editor.project.objects.first { $0.id == copy })
        #expect(other.layers[0].mesh.faces.count == layers[0].mesh.faces.count)
        #expect(other.layers[0].level![SIMD2(12, 14)].height == 4)
        #expect(abs(other.layers[0].mesh.bounds!.min.x - layers[0].mesh.bounds!.min.x - 30) < 1e-3)
        // And the other way around.
        edit { project in project.within(copy!) { $0.layers[0].level![SIMD2(12, 14)].setHeight(0) } }
        #expect(layers[0].level![SIMD2(12, 14)].height == 0)
        expectMade()
    }

    @Test func sheetsCanBeExchanged() throws {
        // The same picture with tiles of twice the size.
        let old = editor.project.sheets[0]
        var large = PixelImage(width: 256, height: 128)
        large.edit { out in for y in 0..<128 { for x in 0..<256 { out[y * 256 + x] = old.composite[x / 2, y / 2] } } }
        let new = Sheet(name: "Large", image: large, tileSize: 32)
        edit { $0.sheets.append(new) }
        edit { $0.swapSheet(old.id, for: new.id, inLayers: Set($0.layers.map(\.id))) }
        expectMade()
        #expect(Set(layers[0].mesh.faces.map(\.sheet)) == [new.id])
        edit { $0.layers[0].level![SIMD2(12, 14)].setHeight(4) }
        #expect(Set(layers[0].mesh.faces.map(\.sheet)) == [new.id])
        let water = try #require(layers[0].mesh.hit(Ray(origin: SIMD3(15.5, 9, 13.5), direction: -.up))), area = layers[0].mesh.faces[water.face].uvBounds
        #expect(area.min == SIMD2(64, 0) && area.max == SIMD2(96, 32))
    }

    /// Painting on the model can give a tile a copy of its own. That has to stay when the level changes afterward.
    @Test func singleTilesCanShowSomethingElse() throws {
        let mesh = layers[0].mesh
        let ground = try #require(mesh.hit(Ray(origin: SIMD3(1.5, 9, 9.5), direction: -.up))).face, wall = try #require(mesh.hit(Ray(origin: SIMD3(4.5, 1.5, 20), direction: -.forward))).face
        for face in [ground, wall] {
            let old = layers[0].mesh.faces[face], id = FaceID(layer: layers[0].id, face: face)
            var offset: PixelPoint?
            edit { offset = $0.makeUnique(id) }
            let way = try #require(offset), new = layers[0].mesh.faces[face]
            #expect(new.uv(at: 0) == old.uv(at: 0) + SIMD2(Float(way.x), Float(way.y)))
            expectMade()
        }
        let changed = layers[0].mesh.faces
        edit { $0.layers[0].level![SIMD2(19, 15)].setHeight(1) }
        expectMade()
        #expect(changed.filter { !layers[0].mesh.faces.map(\.uv).contains($0.uv) }.isEmpty)
    }

    /// The whole way: a pencil on a wall in Pixel mode, with a copy of its own for the tile.
    @Test func wallsCanBePaintedOn() throws {
        let pixels = editor.pixels!, size = CGSize(width: 1194, height: 834), red = RGBA(r: 255, g: 0, b: 0, a: 255)
        editor.mode = .pixel
        (pixels.paintsOnModel, pixels.tool, pixels.makesUnique, pixels.color) = (true, .pencil, true, red)
        editor.camera = OrbitCamera(target: SIMD3(4.5, 1, 10), yaw: 0, pitch: 0.1, distance: 8)
        func touch(_ point: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(point, in: size)!, size: size, camera: editor.camera) }
        let old = layers[0].mesh.faces.map(\.uv)
        for (first, last) in [(SIMD3<Float>(4.2, 1.5, 10), SIMD3<Float>(4.8, 1.5, 10)), (SIMD3(7.2, 0.5, 10), SIMD3(7.8, 0.5, 10))] {
            pixels.beginStroke(touch(first))
            pixels.moveStroke(touch(last))
            pixels.endStroke()
            editor.endMoment()
        }
        expectMade()
        #expect(zip(old, layers[0].mesh.faces.map(\.uv)).count { $0 != $1 } == 2)
        /// How many pixels of the tile at a place are red.
        func paint(_ point: SIMD3<Float>) throws -> Int {
            let hit = try #require(layers[0].mesh.hit(touch(point).ray)), area = layers[0].mesh.faces[hit.face].uvBounds
            return editor.project.sheets[0].composite.cropped(to: PixelRect(x: Int(area.min.x), y: Int(area.min.y), width: 16, height: 16)).pixels.count { $0 == red }
        }
        #expect(try paint(SIMD3(4.5, 1.5, 10)) > 8)
        #expect(try paint(SIMD3(4.5, 0.5, 10)) == 0)
        // Building goes on, and what was painted stays.
        editor.mode = .level
        editor.levels.change { $0[SIMD2(1, 14)].setHeight(2) }
        editor.endMoment()
        expectMade()
        #expect(try paint(SIMD3(4.5, 1.5, 10)) > 8)
        #expect(try paint(SIMD3(7.5, 0.5, 10)) > 8)
    }

    @Test func nobodyElseChangesTheTiles() {
        let mesh = layers[0].mesh
        editor.activeLayerID = layers[0].id
        editor.changeMesh { $0 = Mesh() }
        #expect(layers[0].mesh.revision == mesh.revision)
        #expect(!layers[0].isEditable && layers[0].isMovable && !layers[2].isEditable)
        #expect(editor.parts(of: layers[0]).isEmpty)
        // Put together with another layer, it becomes tiles like all others.
        editor.mergeLayers([layers[0].id, layers[1].id], into: layers[0].id)
        #expect(layers[0].level == nil && layers[0].isEditable && layers[0].mesh.faces.count > mesh.faces.count)
        // Nothing is left that the collision could follow.
        #expect(layers[1].collision?.followsLevel == nil && layers[1].isEditable)
        editor.undo()
        #expect(layers[0].level != nil && layers[2].collision?.followsLevel == true)
        expectMade()
    }

    @Test func levelsKeepTheirSizeInOtherProjects() {
        var other = Project.starter()
        other.pixelsPerUnit = 32
        let copy = other.adoptObjects(of: editor.project)
        other.objects += copy
        #expect(simd_distance(copy[0].layers[0].mesh.bounds!.max, layers[0].mesh.bounds!.max / 2) < 1e-3)
        expectMade(other)
        #expect(copy[0].layers[0].level!.paints.allSatisfy { other.sheet($0.sheet) != nil })
    }

    @Test func levelsAreSavedWithTheProject() throws {
        let copy = try ProjectPackage.read(ProjectPackage.write(editor.project))
        #expect(copy.layers.map(\.mesh.faces) == layers.map(\.mesh.faces))
        #expect(copy.layers[2].collision?.followsLevel == true)
        expectMade(copy)
    }
}
