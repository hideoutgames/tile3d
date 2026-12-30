import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Layers that are shapes: they keep their size, their sides and their tiles for as long as nobody changes a single tile.
@MainActor struct ShapeLayerTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var layer: ModelLayer { editor.activeLayer! }
    private var sheet: Sheet { editor.project.sheets[0] }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.6, pitch: 0.6, distance: 14)
        let settings = CanvasSettings.shared
        (settings.placesOnCells, settings.snapPixels, settings.snapsToTile, settings.repeatsMovement, settings.asksToConvert) = (true, 1, true, true, true)
    }

    // MARK: Helpers

    private func touch(_ point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: Self.size, camera: editor.camera) }
    private func spot(_ place: SIMD3<Float>) -> CGPoint { editor.camera.project(place, in: Self.size)! }
    private func step(_ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }
    private func tap(_ place: SIMD3<Float>) { step { modeling.tap(touch(spot(place))) } }
    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>, isDone: Bool = true) {
        editor.endMoment()
        modeling.beginStroke(touch(spot(start)))
        for share in stride(from: Float(0.1), through: 1.05, by: 0.1) { modeling.moveStroke(touch(spot(simd_mix(start, end, SIMD3(repeating: min(share, 1)))))) }
        if isDone { modeling.endStroke() }
        editor.endMoment()
    }
    private func pull(_ axis: Int, by distance: Float) throws {
        let draft = try #require(modeling.draft), handle = try #require(modeling.solidHandles(editor.camera).first { $0.axis == axis })
        let place = modeling.place(of: handle, on: draft, editor.camera, Self.size)
        drag(place, place + modeling.direction(of: handle, on: draft) * distance)
    }
    private func names() -> [String] { editor.project.objects.map(\.name) }
    private func transform(_ matrix: simd_float4x4) { step { editor.transform(ModelSelection(objects: [editor.project.activeObjectID]), by: matrix, .scale) } }
    private func scaled(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 { simd_float4x4(scale: SIMD3(x, y, z)) }
    private func turned(_ degrees: Float, _ axis: SIMD3<Float> = .up) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: axis)) }
    private func shape(_ kind: SolidKind, _ size: SIMD3<Float>, at origin: SIMD3<Float> = .zero, mirror: Mirror? = nil) -> LayerShape {
        LayerShape(Solid(kind: kind, origin: origin, size: size, detail: kind.standardDetail), brush: TileBrush(area: PixelRect(x: 1, y: 1, width: 1, height: 1)), sheet: sheet, tileLength: 1, mirror: mirror)
    }
    private func isClose(_ a: BoundingBox?, _ b: BoundingBox?, _ gap: Float = 2e-3) -> Bool {
        guard let a, let b else { return false }
        return simd_distance(a.min, b.min) < gap && simd_distance(a.max, b.max) < gap
    }
    /// Whether every tile shows the same number of pixels for its size, so that nothing is stretched.
    private func isEven(_ mesh: Mesh, pixels: Float = 16) -> Bool {
        mesh.faces.indices.allSatisfy { face in
            let points = mesh.positions(of: face), area = (1..<points.count - 1).reduce(Float(0)) { $0 + simd_length(cross(points[$1] - points[0], points[$1 + 1] - points[0])) / 2 }
            return abs(mesh.faces[face].shownArea - area * pixels * pixels) < 0.5
        }
    }
    private var note: String? { editor.notice.map { String(localized: $0.text) } }

    // MARK: What a shape does when it is moved

    @Test(arguments: SolidKind.allCases.filter { $0 != .sprite }) func largerShapesHaveMoreTiles(kind: SolidKind) {
        let start = shape(kind, SIMD3(kind == .wall ? 3 : 2, kind == .plane ? 0 : 2, kind == .wall ? 0 : 3), at: SIMD3(1, 0, -2)), mesh = start.mesh(on: sheet)
        for (x, y, z) in [(Float(2), Float(1), Float(1)), (1, 1.5, 2), (0.5, 0.5, 0.5), (3, 2, 1.25)] {
            var grown = start
            let hasNewTiles = grown.transform(by: scaled(x, y, z))
            #expect(hasNewTiles)
            let result = grown.mesh(on: sheet), expected = mesh.bounds.map { ($0.min * SIMD3(x, y, z), $0.max * SIMD3(x, y, z)) }
            #expect(isClose(result.bounds, expected), "\(kind) \(x) \(y) \(z): \(result.bounds!) \(expected!)")
            #expect(simd_distance(grown.solid.size, start.solid.size * SIMD3(x, y, z)) < 1e-3 && grown.placement.matrix.columns.0.x == 1)
        }
        // Only moving and turning leaves the number of tiles alone, and a matrix does the same to the shape as to its tiles.
        for matrix in [simd_float4x4(translation: SIMD3(3, 1, -2)), turned(90), turned(37), turned(180, .right) * simd_float4x4(translation: SIMD3(0, 2, 1)), scaled(-1, 1, 1)] {
            var moved = start, other = mesh
            let hasNewTiles = moved.transform(by: matrix)
            #expect(!hasNewTiles)
            other.transform(by: matrix)
            let result = moved.mesh(on: sheet)
            #expect(isClose(result.bounds, other.bounds) && result.faces.count == other.faces.count, "\(kind)")
            #expect(zip(result.vertices, other.vertices).allSatisfy { simd_distance($0.position, $1.position) < 1e-3 })
        }
    }

    @Test func aBoxTwiceAsWideShowsTwiceAsManyTiles() {
        var box = shape(.box, SIMD3(2, 1, 1))
        #expect(box.mesh(on: sheet).faces.count == 10 && isEven(box.mesh(on: sheet)))
        let hasNewTiles = box.transform(by: scaled(2, 1, 1))
        #expect(hasNewTiles)
        #expect(box.mesh(on: sheet).faces.count == 18 && isEven(box.mesh(on: sheet)))
        // Half a tile more shows half a tile, and nothing is squeezed.
        let hasNewTilesAgain = box.transform(by: scaled(1.125, 1, 1))
        #expect(hasNewTilesAgain)
        #expect(isEven(box.mesh(on: sheet)) && box.solid.size.x == 4.5)
    }

    /// A shape that stands at an angle grows along its own sides, and never leans over.
    @Test func turnedShapesStayStraight() {
        for degrees in [Float(45), 30, 120] {
            var box = shape(.box, SIMD3(2, 1, 3))
            _ = box.transform(by: turned(degrees))
            let hasNewTiles = box.transform(by: scaled(2, 1, 1))
            #expect(hasNewTiles)
            let ways = box.placement.matrix
            for (a, b) in [(0, 1), (1, 2), (0, 2)] { #expect(abs(dot(ways[a].xyz, ways[b].xyz)) < 1e-4) }
            for axis in 0..<3 { #expect(abs(simd_length(ways[axis].xyz) - 1) < 1e-4) }
            #expect(box.mesh(on: sheet).isClosed && isEven(box.mesh(on: sheet)) && box.solid.size.y == 1)
            // Larger on all sides means larger on all sides.
            var even = shape(.box, SIMD3(2, 1, 3))
            _ = even.transform(by: turned(degrees))
            let hasEvenMore = even.transform(by: scaled(2, 2, 2))
            #expect(hasEvenMore && simd_distance(even.solid.size, SIMD3(4, 2, 6)) < 1e-3)
        }
        // Around the clock, everything is back where it was, without any tiny errors.
        var box = shape(.box, SIMD3(2, 1, 3), at: SIMD3(1, 0, 0))
        let start = box.mesh(on: sheet)
        for _ in 0..<40 { _ = box.transform(by: turned(90)) }
        #expect(box.mesh(on: sheet).vertices.map(\.position) == start.vertices.map(\.position) && box.placement.matrix == .identity)
    }

    @Test func tilesCanBeStretchedAsWell() {
        var box = shape(.box, SIMD3(2, 1, 1))
        let isStretchedOnly = !box.transform(by: scaled(0.5, 0.5, 0.5), .stretches)
        #expect(isStretchedOnly && box.solid.size == SIMD3(2, 1, 1) && isClose(box.mesh(on: sheet).bounds, (.zero, SIMD3(1, 0.5, 0.5))))
        // From there on, it still gets more tiles of the same size.
        let hasNewTiles = box.transform(by: scaled(2, 1, 1))
        #expect(hasNewTiles)
        #expect(box.solid.size == SIMD3(4, 1, 1) && isClose(box.mesh(on: sheet).bounds, (.zero, SIMD3(2, 0.5, 0.5))) && isEven(box.mesh(on: sheet), pixels: 32))
        // Nobody needs a million tiles. What is beyond that gets larger ones.
        var huge = shape(.plane, SIMD3(2, 0, 2))
        let hasMoreTiles = huge.transform(by: scaled(500, 1, 500))
        #expect(hasMoreTiles && huge.solid.size == SIMD3(128, 0, 128) && isClose(huge.mesh(on: sheet).bounds, (.zero, SIMD3(1000, 0, 1000)), 0.1))
    }

    @Test func bothHalvesOfAMirroredShapeGrow() {
        var ramp = shape(.ramp, SIMD3(1, 1, 2), at: SIMD3(2, 0, 0), mirror: Mirror(axes: [0], place: .zero))
        #expect(ramp.mesh(on: sheet).pieces.count == 2 && isClose(ramp.mesh(on: sheet).bounds, (SIMD3(-3, 0, 0), SIMD3(3, 1, 2))))
        let hasNewTiles = ramp.transform(by: scaled(2, 1, 1))
        #expect(hasNewTiles)
        #expect(ramp.mesh(on: sheet).pieces.count == 2 && isClose(ramp.mesh(on: sheet).bounds, (SIMD3(-6, 0, 0), SIMD3(6, 1, 2))) && ramp.solid.size.x == 2)
    }

    @Test func shapesAreSavedWithTheProject() throws {
        var project = Project.starter()
        let box = shape(.cylinder, SIMD3(2, 3, 2), mirror: Mirror(axes: [0, 1], place: SIMD3(1, 2, 3)))
        (project.layers[0].shape, project.layers[0].mesh) = (box, box.mesh(on: sheet))
        let data = try JSONEncoder().encode(project), copy = try JSONDecoder().decode(Project.self, from: data)
        #expect(copy.layers[0].shape == box && copy.layers[0].shape?.mirror?.reflections.count == 3)
        // Projects from before there were shapes have none.
        project.layers[0].shape = nil
        let old = try JSONEncoder().encode(project), opened = try JSONDecoder().decode(Project.self, from: old)
        #expect(!String(decoding: old, as: UTF8.self).contains("\"shape\"") && opened.layers[0].shape == nil)
    }

    // MARK: The tool

    @Test func everyShapeIsALayer() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        // The empty layer of a new project becomes the first one.
        #expect(names() == ["Box"] && layer.name == "Box" && layer.shape?.solid.kind == .box && layer.mesh.faces.count == 6)
        tap(SIMD3(3.5, 0, 0.5))
        #expect(names() == ["Box", "Box 2"] && editor.project.activeObject.name == "Box 2" && editor.project.activeObject.origin == SIMD3(3.5, 0, 0.5))
        modeling.tool = .solid(.cylinder)
        tap(SIMD3(0.5, 0, 3.5))
        #expect(names() == ["Box", "Box 2", "Cylinder"] && editor.project.allLayers.allSatisfy { $0.shape != nil })
        // Every one of them is a single step.
        #expect(editor.document.history.past.count == 3)
        editor.undo()
        editor.undo()
        #expect(names() == ["Box"] && editor.project.activeObject.name == "Box")
        editor.undo()
        #expect(names() == ["Layer 1"] && layer.mesh.isEmpty && layer.shape == nil)
        editor.redo()
        #expect(names() == ["Box"] && layer.shape != nil)
    }

    /// A shape has its handles whenever its tool is in hand, and not only right after it was placed.
    @Test func handlesComeBackWithTheTool() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .solid(.cylinder)
        #expect(modeling.draft == nil)
        tap(SIMD3(4.5, 0, 0.5))
        let cylinder = editor.project.activeObjectID, box = editor.project.objects[0].id
        modeling.tool = .select
        #expect(modeling.draft == nil && modeling.nextShape == .solid(.cylinder))
        editor.activate(box)
        #expect(modeling.nextShape == .solid(.box))
        modeling.tool = modeling.nextShape
        #expect(modeling.draft?.solid.kind == .box && modeling.solidHandles(editor.camera).count == 3)
        try pull(1, by: 2)
        #expect(layer.shape?.solid.size == SIMD3(1, 3, 1) && layer.mesh.bounds!.max == SIMD3(1, 3, 1) && isEven(layer.mesh) && editor.project.activeObjectID == box)
        // Another shape that somebody goes on with in the list has its handles right away.
        editor.activateLayer(editor.project.objects.first { $0.id == cylinder }!.layers[0].id)
        #expect(modeling.tool == .solid(.cylinder) && modeling.draft?.solid.kind == .cylinder)
        step { modeling.setDetail(5, of: .cylinder) }
        #expect(layer.mesh.faces { _, normal in abs(normal.y) < 0.1 }.count == 5 && layer.shape?.solid.detail == 5)
    }

    /// The handles go wherever the shape goes.
    @Test func shapesCanBeResizedAfterTheyWereMoved() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        transform(simd_float4x4(translation: SIMD3(1, 0, 1)) * turned(-30))
        modeling.tool = .solid(.box)
        let old = layer.mesh, way = turned(-30).columns.0.xyz, middle = (old.bounds!.min + old.bounds!.max) / 2
        let handle = try #require(modeling.solidHandles(editor.camera).first { $0.axis == 0 }), draft = try #require(modeling.draft)
        #expect(simd_distance(modeling.direction(of: handle, on: draft), way * handle.sign) < 1e-4)
        try pull(0, by: 2)
        #expect(layer.shape?.solid.size == SIMD3(3, 1, 1) && layer.mesh.isClosed && isEven(layer.mesh))
        // The other side stays where it is.
        let new = (layer.mesh.bounds!.min + layer.mesh.bounds!.max) / 2
        #expect(simd_distance(new - middle, way * handle.sign) < 0.02)
        try pull(1, by: 1)
        #expect(layer.shape?.solid.size == SIMD3(3, 2, 1) && abs(layer.mesh.bounds!.max.y - 2) < 1e-3)
    }

    /// The point that it turns around goes along with a shape that grows, unless somebody has put it somewhere else.
    @Test func theOriginOnlyFollowsUntilSomebodyMovesIt() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        tap(SIMD3(4.5, 0, 0.5))
        #expect(editor.project.activeObject.origin == SIMD3(4.5, 0, 0.5))
        try pull(2, by: 2)
        #expect(editor.project.activeObject.origin == SIMD3(4.5, 0, 1.5) && layer.mesh.bounds!.max == SIMD3(5, 1, 3))
        step { editor.updateObject(editor.project.activeObjectID) { $0.origin = SIMD3(4, 0, 0) } }
        try pull(2, by: 1)
        #expect(editor.project.activeObject.origin == SIMD3(4, 0, 0) && layer.mesh.bounds!.max == SIMD3(5, 1, 4))
    }

    @Test func deletingAShapeTakesItsLayerAway() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        tap(SIMD3(4.5, 0, 0.5))
        step { modeling.deleteSelection() }
        #expect(names() == ["Box"] && modeling.draft == nil)
        // Deleting once more does no harm.
        step { modeling.deleteSelection() }
        #expect(names() == ["Box"] && !layer.mesh.isEmpty)
        editor.undo()
        #expect(names() == ["Box", "Box 2"])
        // The tool stays the same, whatever is in hand afterwards.
        modeling.tool = .solid(.cylinder)
        tap(SIMD3(0.5, 0, 4.5))
        step { modeling.deleteSelection() }
        #expect(names().count == 2 && modeling.tool == .solid(.cylinder) && modeling.draft == nil)
    }

    /// Tiles and blocks that somebody draws go beside a shape, so that it stays one.
    @Test func drawnTilesGoIntoALayerOfTheirOwn() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .tile
        tap(SIMD3(3.5, 0, 0.5))
        tap(SIMD3(4.5, 0, 0.5))
        #expect(names() == ["Box", "Layer 2"] && layer.mesh.faces.count == 2 && layer.shape == nil && editor.project.objects[0].layers[0].shape != nil)
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 4.5))
        #expect(names() == ["Box", "Layer 2", "Box 2"])
        modeling.tool = .block
        tap(SIMD3(4.5, 0, 4.5))
        #expect(names().count == 4 && layer.shape == nil && layer.mesh.faces.count == 6 && editor.convertQuestion == nil)
    }

    @Test func aFolderInHandTakesTheNextShape() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        let folder = editor.addFolder(with: [editor.project.activeObjectID])
        editor.endMoment()
        tap(SIMD3(4.5, 0, 0.5))
        #expect(editor.project.activeObject.folder == folder && editor.project.objects.count == 2)
    }

    /// All shapes of a collision are in one layer, as before.
    @Test func collisionsKeepTheirShapesTogether() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        editor.addCollision(nil, to: editor.project.activeObjectID)
        editor.endMoment()
        #expect(modeling.editsCollision)
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        tap(SIMD3(4.5, 0, 0.5))
        #expect(layer.isCollision && layer.shape == nil && layer.mesh.pieces.count == 2 && modeling.draft != nil && editor.project.objects.count == 1)
    }

    // MARK: Whole layers

    @Test func scalingRepeatsTheTiles() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        transform(scaled(3, 1, 2))
        #expect(layer.shape?.solid.size == SIMD3(3, 1, 2) && layer.mesh.bounds!.max == SIMD3(3, 1, 2) && layer.mesh.faces.count == 22 && isEven(layer.mesh))
        // The numbers say so as well, and 100 % brings the old size back.
        modeling.tool = .select
        modeling.select(objects: [editor.project.activeObjectID])
        #expect(modeling.number(SelectionNumbers.Field(row: .scale, axis: 0)) == 300)
        step { modeling.setNumber(200, SelectionNumbers.Field(row: .scale, axis: 1)) }
        #expect(layer.shape?.solid.size == SIMD3(3, 2, 2) || layer.shape?.solid.size == SIMD3(6, 2, 4))
        editor.undoStep()
        editor.undoStep()
        #expect(layer.shape?.solid.size == .one && layer.mesh.faces.count == 6)
    }

    /// While a finger scales a shape, its tiles repeat already.
    @Test func theDragShowsMoreTiles() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .select
        modeling.select(objects: [editor.project.activeObjectID])
        modeling.handleMode = .scale
        let id = layer.id
        for (move, faces) in [(scaled(4, 1, 1), 18), (simd_float4x4(translation: SIMD3(2, 0, 0)), 6), (scaled(1, 3, 1), 14)] {
            modeling.objectMove = move
            let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false), body = try #require(frame.bodies.first)
            var shown = try #require(body.layers.first { $0.id == id }).mesh, goal = layer.mesh
            shown.transform(by: body.moves[id] ?? .identity)
            goal.transform(by: move)
            #expect(shown.faces.count == faces && isClose(shown.bounds, goal.bounds))
        }
        modeling.objectMove = nil
    }

    @Test func linkedCopiesKeepTheirOwnSize() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        let first = editor.project.activeObjectID
        modeling.tool = .select
        modeling.select(objects: [first])
        step { modeling.duplicateSelection() }
        let second = editor.project.activeObjectID
        #expect(second != first)
        step { editor.transform(ModelSelection(objects: [second]), by: simd_float4x4(translation: SIMD3(4, 0, 0)) * scaled(2, 1, 1), .scale) }
        func mesh(_ id: UUID) -> Mesh { editor.project.objects.first { $0.id == id }!.layers[0].mesh }
        #expect(mesh(second).faces.count == 10 && mesh(first).faces.count == 6)
        // The first one gets higher, and its copy as well, twice as wide as before.
        editor.activate(first)
        modeling.tool = .solid(.box)
        try pull(1, by: 2)
        #expect(mesh(first).bounds!.max == SIMD3(1, 3, 1) && mesh(second).bounds! == (SIMD3(4, 0, 0), SIMD3(6, 3, 1)) && isEven(mesh(second)))
        // A round one that is converted is converted everywhere.
        step { editor.convertShapes([layer.id]) }
        #expect(editor.project.allLayers.allSatisfy { $0.shape == nil } && mesh(second).bounds!.max == SIMD3(6, 3, 1))
        editor.undo()
        #expect(editor.project.allLayers.allSatisfy { $0.shape != nil })
    }

    /// Painted copies are all a little larger or smaller. Their tiles are as well, because nobody wants to see half ones.
    @Test func paintedCopiesAreStretched() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        var project = editor.project
        for isLinked in [false, true] {
            let stamped = project.stamp(project.activeObjectID, at: SIMD3(5, 0, 0), angle: 0.4, scale: 1.3, isLinked: isLinked), id = try #require(stamped), copy = project.objects.first { $0.id == id }!
            #expect(copy.layers[0].shape?.solid.size == .one && copy.layers[0].mesh.faces.count == 6 && abs(copy.bounds!.max.y - 1.3) < 1e-3)
        }
        let before = project
        project.within(project.activeObjectID) { project in
            _ = project.layers[0].shape?.transform(by: scaled(2, 1, 1))
            project.layers[0].mesh = project.layers[0].shape!.mesh(on: sheet)
        }
        project.followLinks(since: before)
        #expect(project.objects.filter { $0.link != nil }.allSatisfy { $0.layers[0].shape?.solid.size == SIMD3(2, 1, 1) && $0.layers[0].mesh.faces.count == 10 })
    }

    @Test func anotherProjectTakesShapesAsTheyAre() {
        var other = Project.starter()
        other.pixelsPerUnit = 8
        let box = shape(.box, SIMD3(2, 1, 1))
        (other.sheets, other.layers[0].shape) = ([sheet], LayerShape(box.solid, brush: box.brush, sheet: sheet, tileLength: 2))
        other.layers[0].mesh = other.layers[0].shape!.mesh(on: sheet)
        var project = Project.starter()
        let object = project.adoptObjects(of: other)[0], adopted = object.layers[0]
        #expect(isClose(adopted.mesh.bounds, (.zero, SIMD3(2, 1, 1))) && adopted.shape?.solid.size == SIMD3(2, 1, 1) && project.sheet(adopted.shape!.sheet) != nil)
        #expect(adopted.mesh.hasSameTiles(as: adopted.shape!.mesh(on: sheet)))
    }

    // MARK: Becoming ordinary tiles

    @Test func peopleAreAskedBeforeAShapeIsConverted() throws {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .select
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: layer.mesh.faces { _, normal in normal.y > 0.9 })
        step { modeling.extrude() }
        // Nothing has happened yet, and what was meant goes on after a yes.
        let question = try #require(editor.convertQuestion)
        #expect(layer.shape != nil && layer.mesh.faces.count == 6 && question.name == "Box" && question.layers == [layer.id])
        editor.convertQuestion = nil
        step { editor.convertShapes(question.layers, then: question.action) }
        #expect(layer.shape == nil && layer.mesh.bounds!.max.y == 2 && editor.convertQuestion == nil)
        #expect(editor.document.history.past.count == 2)
        // One step takes both back.
        editor.undo()
        #expect(layer.shape != nil && layer.mesh.faces.count == 6)
    }

    /// Everything that changes single tiles asks first, and nothing else does.
    @Test func everyToolForTilesAsks() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        let mesh = layer.mesh, top = mesh.faces { _, normal in normal.y > 0.9 }, all = Set(mesh.faces.indices)
        func asks(_ what: String, _ body: () -> Void) {
            editor.convertQuestion = nil
            step(body)
            #expect(editor.convertQuestion != nil && layer.shape != nil && layer.mesh.revision == mesh.revision, "\(what)")
        }
        for (what, tool) in [("paint", ModelTool.paint), ("erase", .erase), ("cut", .cut(.loop)), ("point", .cut(.point)), ("shadow", .shade(.shadow))] {
            asks(what) {
                modeling.tool = tool
                modeling.tap(touch(spot(SIMD3(0.4, 1, 0.4))))
            }
        }
        asks("bake") { modeling.bakeShading() }
        modeling.tool = .select
        for (kind, selection) in [(ElementKind.face, ModelSelection(faces: all)), (.edge, ModelSelection(edges: Set(mesh.uniqueEdges))), (.point, ModelSelection(points: Set(mesh.vertices.indices)))] {
            modeling.elementKind = kind
            func select() { modeling.selection = selection }
            for (what, action) in [("delete", modeling.deleteSelection), ("extrude", modeling.extrude), ("divide", modeling.divideSelection), ("snap", modeling.snapSelection), ("flatten", modeling.flattenSelection), ("numbers", modeling.showNumbers)] {
                asks("\(kind) \(what)") { select(); action() }
            }
            asks("\(kind) drag") {
                select()
                let place = modeling.gizmo!.center, handle = place + SIMD3(0, 80 * editor.camera.unitsPerPoint(at: place, in: Self.size), 0)
                modeling.beginStroke(touch(spot(handle)))
                modeling.moveStroke(touch(spot(handle + SIMD3(0, 1, 0))))
                modeling.endStroke()
            }
        }
        modeling.elementKind = .face
        for (what, action) in [("duplicate", modeling.duplicateSelection), ("turn over", modeling.turnOverSelection), ("solid", modeling.makeSolid), ("layer", modeling.moveSelectionToNewLayer), ("tile", modeling.paintSelection), ("turn", modeling.turnTexture), ("unfold", modeling.unfoldTexture), ("fit", modeling.fitTexture)] {
            asks(what) {
                modeling.selection = ModelSelection(faces: top)
                action()
            }
        }
        asks("flip") { modeling.flipSelection(axis: 0) }
        // Looking, moving it as a whole and copying it do not.
        editor.convertQuestion = nil
        modeling.elementKind = .object
        modeling.select(objects: [editor.project.activeObjectID])
        step { modeling.duplicateSelection() }
        step { modeling.flipWhole(axis: 0) }
        transform(simd_float4x4(translation: .up))
        step { modeling.moveOriginToMiddle() }
        step { modeling.mergeOverlapping() }
        #expect(editor.convertQuestion == nil && editor.project.allLayers.allSatisfy { $0.shape != nil })
    }

    /// Whoever never wants to be asked gets a note instead, and still only one step.
    @Test func withoutAQuestionItHappensByItself() {
        CanvasSettings.shared.asksToConvert = false
        defer { CanvasSettings.shared.asksToConvert = true }
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .erase
        tap(SIMD3(0.4, 1, 0.4))
        #expect(editor.convertQuestion == nil && layer.shape == nil && layer.mesh.faces.count == 5 && note == "Converted to tiles")
        #expect(editor.document.history.past.count == 2)
        editor.undo()
        #expect(layer.shape != nil && layer.mesh.faces.count == 6)
    }

    @Test func mergedLayersAreOrdinaryOnes() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        // Right beside the first one, its handle would be in the way.
        tap(SIMD3(3.5, 0, 0.5))
        transform(simd_float4x4(translation: SIMD3(-2, 0, 0)))
        #expect(editor.project.objects.count == 2)
        step { editor.mergeLayers(Set(editor.project.allLayers.map(\.id))) }
        // Both are one body, and there is no wall between them.
        #expect(editor.project.objects.count == 1 && layer.shape == nil && layer.mesh.isClosed && layer.mesh.pieces.count == 1 && layer.mesh.faces.count == 10 && editor.convertQuestion == nil)
    }

    /// Bones only know which tile goes where, so a shape stays one.
    @Test func bonesDoNotConvertAShape() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        step { editor.changeMesh { mesh in mesh.updateFaces { $1.bone = 3 } } }
        #expect(layer.shape != nil && editor.notice?.text != Editor.Notice.converted.text)
        step { editor.changeMesh { mesh in mesh.updateFaces { index, face in if index == 0 { face.setUV(.zero, at: 0) } } } }
        #expect(layer.shape == nil && note == "Converted to tiles")
    }

    /// Nobody can take a part out of a shape, because there is only one.
    @Test func shapesHaveNoParts() {
        editor.mirror.isOn = true
        modeling.tool = .solid(.ramp)
        tap(SIMD3(2.5, 0, 0.5))
        #expect(layer.mesh.pieces.count == 2 && editor.parts(of: layer).isEmpty && layer.shape?.mirror != nil)
        editor.mirror.isOn = false
        modeling.tool = .select
        modeling.elementKind = .object
        tap(SIMD3(2.5, 0.5, 0.5))
        tap(SIMD3(2.5, 0.5, 0.5))
        #expect(modeling.selection.objects == [editor.project.activeObjectID] && !modeling.takesParts)
    }

    // MARK: Colors

    @Test func aWholeShapeGetsAnotherTile() {
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.select(objects: [editor.project.activeObjectID])
        modeling.togglePainting()
        modeling.brush.area = PixelRect(x: 3, y: 2, width: 1, height: 1)
        step { modeling.paintSelection() }
        #expect(layer.shape?.brush.area == PixelRect(x: 3, y: 2, width: 1, height: 1) && layer.mesh.faces.allSatisfy { $0.uvBounds.min == SIMD2(48, 32) } && editor.convertQuestion == nil)
        // A drag on the sheet goes from tile to tile.
        step {
            let area = modeling.textureArea!
            modeling.beginTextureDrag()
            modeling.dragTexture(from: area, to: TextureArea(min: area.min + SIMD2(20, 5), max: area.max + SIMD2(20, 5)))
            modeling.endTextureDrag()
        }
        #expect(layer.shape?.brush.area == PixelRect(x: 4, y: 2, width: 1, height: 1) && layer.mesh.faces.allSatisfy { $0.uvBounds.min == SIMD2(64, 32) })
        step { modeling.turnTexture() }
        #expect(layer.shape?.brush.turns == 1 && layer.shape != nil && editor.convertQuestion == nil)
        step { modeling.unfoldTexture() }
        #expect(editor.convertQuestion != nil && layer.shape != nil)
    }

    /// A picture that was cut out takes the outline of the next one, and stays a shape.
    @Test func aSpriteBecomesAnotherOne() throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), modeling = editor.modeling!
        editor.camera = self.editor.camera
        modeling.brush.area = SpriteTile.sign.area
        modeling.tool = .solid(.sprite)
        step { modeling.tap(CanvasTouch(location: spot(SIMD3(1.5, 0, 1.5)), size: Self.size, camera: editor.camera)) }
        editor.endMoment()
        let sign = try #require(editor.activeLayer)
        #expect(sign.shape?.solid.kind == .sprite && sign.mesh.isClosed)
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.select(objects: [editor.project.activeObjectID])
        modeling.togglePainting()
        modeling.turnTexture()
        editor.endMoment()
        let turned = try #require(editor.activeLayer)
        #expect(turned.shape?.brush.turns == 1 && turned.mesh.isClosed && !turned.mesh.hasSameTiles(as: sign.mesh) && editor.convertQuestion == nil)
        modeling.brush = TileBrush(area: SpriteTile.fish.area)
        modeling.paintSelection()
        editor.endMoment()
        let fish = try #require(editor.activeLayer)
        #expect(fish.shape?.brush.area == SpriteTile.fish.area && fish.mesh.isClosed && fish.mesh.bounds!.min.y >= 0 && editor.convertQuestion == nil)
    }

    /// Turning a shape in the bar takes its origin along, the same way as a drag.
    @Test func turningKeepsTheOriginBelowTheShape() {
        modeling.tool = .solid(.ramp)
        tap(SIMD3(4.5, 0, 0.5))
        step { modeling.setDetail(3, of: .ramp) }
        drag(SIMD3(6.5, 0, 4.5), SIMD3(8.5, 0, 4.5))
        let before = editor.project.activeObject.origin
        step { modeling.turnSolid(.ramp) }
        let bounds = layer.mesh.bounds!
        #expect(before != editor.project.activeObject.origin && editor.project.activeObject.origin == SIMD3((bounds.min.x + bounds.max.x) / 2, 0, (bounds.min.z + bounds.max.z) / 2) && layer.shape != nil)
    }

    @Test func shapesFollowTheirSheet() throws {
        modeling.tool = .solid(.box)
        modeling.brush.area = PixelRect(x: 2, y: 1, width: 1, height: 1)
        tap(SIMD3(0.5, 0, 0.5))
        // Two tiles that trade places
        editor.change { $0.swapTiles(PixelPoint(x: 2, y: 1), PixelPoint(x: 5, y: 0), sheet: 0) }
        editor.endMoment()
        #expect(layer.shape?.brush.area == PixelRect(x: 5, y: 0, width: 1, height: 1) && layer.mesh.hasSameTiles(as: layer.shape!.mesh(on: sheet)))
        // Another sheet with larger tiles
        let other = Sheet(name: "Large", image: PixelImage(width: 256, height: 256, fill: .white), tileSize: 32)
        editor.add(other)
        editor.endMoment()
        editor.exchangeSheet(sheet.id, for: other.id, inLayers: [layer.id])
        editor.endMoment()
        #expect(layer.shape?.sheet == other.id && layer.shape?.tileSize == 32 && layer.mesh.faces.allSatisfy { $0.sheet == other.id && $0.uvBounds.max - $0.uvBounds.min == SIMD2(32, 32) })
        #expect(layer.mesh.hasSameTiles(as: layer.shape!.mesh(on: other)))
        // A palette in its place
        editor.replaceSheet(with: BuiltInPalette.standard)
        #expect(layer.shape != nil && layer.mesh.hasSameTiles(as: layer.shape!.mesh(on: editor.project.sheet(other.id))) && layer.mesh.bounds!.max == .one)
    }

    // MARK: The beginning

    @Test func newProjectsBeginWithAShape() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), layer = try #require(editor.activeLayer)
        #expect(layer.shape?.solid.size == SIMD3(2, 2, 2) && layer.name == "Box" && editor.project.activeObject.name == "Box" && editor.project.firstCubeTile != nil)
        editor.modeling.tool = editor.modeling.nextShape
        #expect(editor.modeling.tool == .solid(.box) && editor.modeling.draft?.solid.size == SIMD3(2, 2, 2))
        editor.convertShapes([layer.id])
        #expect(editor.project.firstCubeTile == nil && editor.activeLayer?.mesh.revision == layer.mesh.revision)
    }
}
