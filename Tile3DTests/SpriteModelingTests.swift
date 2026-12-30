import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Sprites in Model mode, the way fingers place and change them.
@MainActor struct SpriteModelingTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }

    init() {
        editor = Editor(document: ProjectDocument(project: .tileSet()))
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.3, pitch: 0.6, distance: 12)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.asksToConvert = false
        modeling.brush.area = SpriteTile.sign.area
        modeling.tool = .solid(.sprite)
    }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera) }
    private func tap(_ place: SIMD3<Float>) { editor.inOneStep { modeling.tap(touch(place)) } }

    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        editor.inOneStep {
            modeling.beginStroke(touch(start))
            for step in 1...10 { modeling.moveStroke(touch(simd_mix(start, end, SIMD3(repeating: Float(step) / 10)))) }
            modeling.endStroke()
        }
    }

    // MARK: Placing

    /// It stands on the floor in the middle of the cell, looks at the viewer, and is one step.
    @Test func aTapPutsItOnTheFloor() throws {
        tap(SIMD3(1.5, 0, 1.5))
        let bounds = try #require(mesh.bounds)
        #expect(mesh.isClosed && bounds.min.y == 0)
        #expect(bounds.min.z == 1 + 7 / 16 && bounds.max.z == 1 + 9 / 16)
        #expect(bounds.min.x >= 1 && bounds.max.x <= 2)
        let front = mesh.faces { _, normal in normal.z > 0.9 }, area = try #require(mesh.textureArea(of: front))
        #expect(area.min.x >= 112 && area.min.y >= 208 && area.max.y == 224)
        editor.undo()
        #expect(mesh.isEmpty && modeling.draft == nil)
    }

    /// The last rows of a tile are often clear. What is painted stands on the ground all the same.
    @Test func nothingFloats() throws {
        modeling.brush.area = SpriteTile.fish.area
        tap(SIMD3(1.5, 0, 1.5))
        #expect(try #require(mesh.bounds).min.y == 0)
    }

    @Test(arguments: [(Float(0.1), SIMD3<Float>(0, 0, 1)), (1.5, SIMD3(1, 0, 0)), (3, SIMD3(0, 0, -1)), (-1.4, SIMD3(-1, 0, 0))]) func itLooksAtTheViewer(yaw: Float, way: SIMD3<Float>) {
        editor.camera.yaw = yaw
        tap(SIMD3(1.5, 0, 1.5))
        // The front shows the sign the right way around: its tip is on the right.
        let front = mesh.faces { _, normal in dot(normal, way) > 0.9 }, right = cross(.up, way)
        #expect(!front.isEmpty && mesh.isClosed)
        for face in front {
            for corner in 0..<mesh.faces[face].count {
                let place = mesh.position(mesh.faces[face][corner]), across = dot(place - SIMD3(1.5, 0, 1.5), right) + 0.5
                #expect(abs(mesh.faces[face].uv(at: corner).x - 112 - across * 16) < 1e-3)
            }
        }
        #expect(mesh.bounds!.min.y == 0)
    }

    @Test func itHangsOnWalls() throws {
        editor.inOneStep {
            editor.changeMesh { $0.addBlocks(at: .zero, count: SIMD3(2, 3, 1), size: 1, uv: { _, _ in Look.tile(3, 3) }, sheet: editor.activeSheet!.id) }
        }
        tap(SIMD3(0.5, 1.5, 1))
        let bounds = try #require(mesh.bounds)
        #expect(bounds.min.z == 1 && bounds.max.z == 1 + 2 / 16)
        // The whole tile lies on the grid there, wherever its picture begins.
        #expect(bounds.min.y >= 1 && bounds.max.y <= 2)
        // It is a layer of its own, so it can be taken as a whole.
        #expect(mesh.pieces.count == 1 && editor.project.objects.count == 2)
    }

    @Test func emptyTilesAreNoShape() {
        editor.add(SpriteSample.empty.sheet)
        modeling.tool = .solid(.sprite)
        tap(SIMD3(1.5, 0, 1.5))
        #expect(mesh.isEmpty && editor.notice != nil && modeling.draft == nil)
    }

    @Test func collisionsHaveNoSprites() {
        editor.inOneStep { editor.addCollision(nil, to: editor.project.activeObjectID) }
        modeling.tool = .solid(.sprite)
        tap(SIMD3(1.5, 0, 1.5))
        #expect(modeling.editsCollision && mesh.isEmpty && editor.notice != nil && modeling.draft == nil)
    }

    /// A sprite is as large as it is, so a drag moves it.
    @Test func aDragMovesIt() throws {
        drag(SIMD3(0.5, 0, 0.5), SIMD3(3.5, 0, 2.5))
        let bounds = try #require(mesh.bounds)
        #expect(mesh.pieces.count == 1 && bounds.min.x >= 3 && bounds.max.x <= 4 && bounds.min.z > 2 && bounds.max.z < 3)
        editor.undo()
        #expect(mesh.isEmpty)
    }

    // MARK: Changing

    @Test func theDepthIsMeasuredInPixels() throws {
        tap(SIMD3(1.5, 0, 1.5))
        #expect(modeling.options(for: .sprite).detail == 2)
        editor.inOneStep { modeling.setDetail(5, of: .sprite) }
        var bounds = try #require(mesh.bounds)
        // The back stays where it was.
        #expect(bounds.min.z == 1 + 7 / 16 && bounds.max.z == 1 + 12 / 16)
        // The next one is just as thick, also as a handle leaves it.
        let handle = SolidHandle(axis: 2, isUpper: true), draft = try #require(modeling.draft)
        #expect(modeling.solidHandles(editor.camera) == [handle])
        let place = modeling.place(of: handle, on: draft, editor.camera, Self.size)
        drag(place, place + SIMD3(0, 0, 0.25))
        bounds = try #require(mesh.bounds)
        #expect(abs(bounds.max.z - 2) < 1e-4)
        #expect(modeling.options(for: .sprite).detail == 9)
        #expect(mesh.isClosed)
    }

    /// Two pixels, or one for small tiles. What somebody has chosen counts everywhere.
    @Test func smallTilesStartThinner() {
        #expect(SolidOptions(.sprite, tileSize: 8).detail == 1 && SolidOptions(.sprite, tileSize: 32).detail == 2)
        tap(SIMD3(1.5, 0, 1.5))
        editor.add(Sheet(name: "", image: SpriteSample.sword.image, tileSize: 8))
        #expect(modeling.options(for: .sprite).detail == 1)
        editor.inOneStep { modeling.setDetail(3, of: .sprite) }
        editor.showSheet(editor.project.sheets[0].id)
        #expect(modeling.options(for: .sprite).detail == 3)
    }

    @Test func turningStaysInTheCell() throws {
        tap(SIMD3(1.5, 0, 1.5))
        let before = mesh.vertices.map(\.position)
        for turn in 1...4 {
            editor.inOneStep { modeling.turnSolid(.sprite) }
            let bounds = try #require(mesh.bounds), size = bounds.max - bounds.min
            #expect(all(bounds.min .>= SIMD3(1, 0, 1)) && all(bounds.max .<= SIMD3(2, 1, 2)))
            #expect(turn % 2 == 0 ? size.z < 0.2 : size.x < 0.2)
        }
        #expect(mesh.vertices.map(\.position) == before)
        // The next one is turned as well.
        editor.inOneStep { modeling.turnSolid(.sprite) }
        tap(SIMD3(3.5, 0, 1.5))
        #expect(modeling.draft?.solid.turns == 3)
    }

    @Test func aMirrorHasASpriteOnBothSides() {
        editor.mirror.isOn = true
        tap(SIMD3(2.5, 0, 0.5))
        #expect(mesh.pieces.count == 2 && mesh.isClosed)
        #expect(mesh.bounds!.min.x == -mesh.bounds!.max.x)
    }

    @Test func toolsRememberTheDepth() throws {
        tap(SIMD3(1.5, 0, 1.5))
        editor.inOneStep { modeling.setDetail(7, of: .sprite) }
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), other = Editor(document: ProjectDocument(project: editor.project))
        other.toolMemory = memory
        #expect(other.modeling.options(for: .sprite).detail == 7 && other.modeling.shape == .solid(.sprite))
    }

    // MARK: Selected tiles

    /// A flat sign on the floor and one on a wall, as plain tiles.
    private func addTile(_ corners: [SIMD3<Float>], _ tile: SpriteTile = .sign) {
        let area = tile.area
        editor.inOneStep { editor.changeMesh { $0.setFace(corners, uv: Look.tile(area.x, area.y), sheet: editor.activeSheet!.id) } }
    }

    private let upright = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]

    @Test func aFlatTileBecomesSolid() throws {
        addTile(upright)
        modeling.select(faces: [0])
        editor.inOneStep { modeling.makeSolid() }
        let bounds = try #require(mesh.bounds)
        // What it shows comes to the front, and its back stays.
        #expect(mesh.isClosed && bounds.min.z == 0 && bounds.max.z == 2 / 16)
        #expect(modeling.selection.faces == mesh.faces { _, normal in normal.z > 0.9 })
        // From here on, a pull only changes the depth.
        let count = mesh.faces.count, gizmo = try #require(modeling.gizmo)
        #expect(gizmo.pulls.count == 1)
        editor.inOneStep {
            modeling.prepare(.pull(0), gizmo, editor.camera)
            modeling.setAmount(3, at: 0)
        }
        #expect(mesh.faces.count == count && mesh.isClosed && abs(mesh.bounds!.max.z - 5 / 16) < 1e-5)
        editor.undo()
        editor.undo()
        #expect(mesh.faces.count == 1)
    }

    /// However far somebody pushes the front, a single pixel is left.
    @Test func aPushStopsBeforeTheBack() throws {
        tap(SIMD3(1.5, 0, 1.5))
        modeling.select(faces: mesh.faces { _, normal in normal.z > 0.9 })
        let count = mesh.faces.count, back = mesh.bounds!.min.z
        for amount in [-1.0, -40] {
            let gizmo = try #require(modeling.gizmo)
            editor.inOneStep {
                modeling.prepare(.pull(0), gizmo, editor.camera)
                modeling.setAmount(amount, at: 0)
            }
            #expect(mesh.isClosed && mesh.faces.count == count && mesh.bounds!.min.z == back)
            #expect(abs(mesh.bounds!.max.z - back - 1 / 16) < 1e-5)
        }
    }

    /// Nobody cares where the pieces of a picture begin, so a tap takes all of them.
    @Test func aTapTakesTheWholePicture() {
        tap(SIMD3(1.5, 0, 1.5))
        let front = mesh.faces { _, normal in normal.z > 0.9 }
        modeling.tool = .select
        modeling.elementKind = .face
        tap(SIMD3(1.5, 0.7, 1 + 9 / 16))
        #expect(front.count > 10 && modeling.selection.faces == front)
        // Another place on it is still the same picture. A handle lies above it by now, so this does not go through one.
        modeling.select(touch(SIMD3(1.5, 0.15, 1 + 9 / 16)))
        #expect(modeling.selection.faces.isEmpty)
        modeling.tool = .erase
        tap(SIMD3(1.5, 0.7, 1 + 9 / 16))
        #expect(mesh.faces { _, normal in normal.z > 0.9 }.isEmpty && !mesh.isEmpty)
    }

    @Test func trimmingKeepsThePlaceAndThePicture() throws {
        addTile(upright)
        modeling.select(faces: [0])
        #expect(modeling.canTrim)
        editor.inOneStep { modeling.trimToShape() }
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).z > 0.99 } && mesh.vertices.allSatisfy { $0.position.z == 0 })
        #expect(modeling.selection.faces.count == mesh.faces.count && !modeling.canTrim && modeling.takesCutouts)
        // Pulled out, all of it becomes one body.
        editor.inOneStep { modeling.extrude() }
        #expect(mesh.isClosed && mesh.pieces.count == 1 && mesh.bounds!.max.z == 2 / 16)
        for wall in mesh.faces(where: { _, normal in abs(normal.z) < 0.5 }) { #expect(min(mesh.faces[wall].pixelArea.width, mesh.faces[wall].pixelArea.height) == 1) }
        editor.undo()
        editor.undo()
        #expect(mesh.faces.count == 1 && modeling.selection.faces == [0])
    }

    /// Pulled to the back, the front stays where it was.
    @Test func picturesCanBePulledBothWays() throws {
        addTile(upright)
        modeling.select(faces: [0])
        editor.inOneStep { modeling.trimToShape() }
        let gizmo = try #require(modeling.gizmo)
        editor.inOneStep {
            modeling.prepare(.pull(0), gizmo, editor.camera)
            modeling.setAmount(-4, at: 0)
        }
        #expect(mesh.isClosed && mesh.volume > 0)
        #expect(mesh.bounds!.max.z == 0 && mesh.bounds!.min.z == -4 / 16)
    }

    /// On the sheet, a sprite has a line around it and none between its pieces. Whole tiles keep all of theirs.
    @Test func piecesHaveOneOutlineOnTheSheet() {
        addTile(upright)
        modeling.tool = .select
        modeling.select(faces: [0])
        #expect(modeling.textureOutlines.count == 1)
        editor.inOneStep { modeling.trimToShape() }
        let lines = modeling.textureOutlines, sides = mesh.faces.reduce(0) { $0 + $1.count }
        // The outline of the sign has 42 corners.
        #expect(lines.count == 42 && lines.allSatisfy { $0.count == 2 } && sides > 80)
        editor.inOneStep { editor.changeMesh { $0 = Mesh() } }
        addTile(upright)
        editor.inOneStep { editor.changeMesh { $0.setFace(upright.map { $0 + SIMD3(1, 0, 0) }, uv: Look.tile(0, 13), sheet: editor.activeSheet!.id) } }
        modeling.select(faces: [0, 1])
        #expect(modeling.textureOutlines.map(\.count) == [4, 4])
    }

    @Test func onlyTilesWithClearPixelsCanBeTrimmed() {
        addTile(upright)
        editor.inOneStep { editor.changeMesh { $0.setFace(upright.map { $0 + SIMD3(2, 0, 0) }, uv: Look.tile(3, 3), sheet: editor.activeSheet!.id) } }
        modeling.select(faces: [1])
        #expect(!modeling.canTrim)
        modeling.select(faces: [0, 1])
        #expect(modeling.canTrim)
    }

    @Test func bothSidesOfAMirrorAreTrimmed() {
        editor.mirror.isOn = true
        editor.mirror.put(at: .zero)
        addTile(upright.map { $0 + SIMD3(1, 0, 0) })
        editor.inOneStep { editor.changeMesh { $0.append($0.missing(across: modeling.mirror!)) } }
        #expect(mesh.faces.count == 2)
        modeling.select(faces: [0])
        editor.inOneStep { modeling.trimToShape() }
        #expect(modeling.selection.faces.count * 2 == mesh.faces.count && modeling.twins.faces.count == modeling.selection.faces.count)
        editor.inOneStep { modeling.extrude() }
        #expect(mesh.isClosed && mesh.pieces.count == 2)
    }
}
