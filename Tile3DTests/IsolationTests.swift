import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Hidden tiles have no identity of their own, so every change has to find them again.
@MainActor struct HiddenTilesTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    private func box(_ size: SIMD3<Int>, at place: SIMD3<Float> = .zero) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in Self.uv }, sheet: UUID())
        return mesh
    }

    /// Hides tiles by where their middle is and where they look.
    private func hiding(_ mesh: Mesh, _ isHidden: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> HiddenTiles {
        HiddenTiles(mesh, mesh.faces.indices.map { isHidden(mesh.center(of: $0), mesh.normal(of: $0)) })
    }

    /// The middles of all tiles that are hidden, sorted.
    private func middles(_ tiles: HiddenTiles) -> [String] {
        tiles.mesh.faces.indices.filter { tiles.isHidden[$0] }.map { let place = tiles.mesh.center(of: $0) * 100; return "\(Int(place.x.rounded())) \(Int(place.y.rounded())) \(Int(place.z.rounded()))" }.sorted()
    }

    @Test func movedPointsTakeHiddenTilesAlong() {
        let mesh = box(SIMD3(3, 1, 1)), tiles = hiding(mesh) { $1.y < 0.5 }
        let corner = mesh.vertex(at: SIMD3(1, 1, 1))!
        let next = PointMove(mesh, [corner], keepsShape: false, mirror: nil).moved { $0 + SIMD3(0.25, 0.5, 0) }
        let (found, missing) = tiles.following(next)
        #expect(missing == 0 && found.isHidden == tiles.isHidden)
        // Every point has moved, so no tile is where it was.
        let far = tiles.following(PointMove(mesh, Set(mesh.vertices.indices), keepsShape: true, mirror: nil).moved { $0 + SIMD3(7, 0, 0) })
        #expect(far.missing == 0 && far.tiles.isHidden == tiles.isHidden)
    }

    @Test func otherNumbersMakeNoDifference() {
        let mesh = box(SIMD3(4, 1, 1)), tiles = hiding(mesh) { $1.y < 0.5 }, before = middles(tiles)
        var next = mesh
        next.removeFaces([mesh.faces.indices.first { mesh.normal(of: $0).y > 0.5 }!])
        next.append(box(.one, at: SIMD3(9, 0, 0)))
        let (found, missing) = tiles.following(next)
        #expect(missing == 0 && middles(found) == before)
        #expect(found.isHidden.count { !$0 } == 3 + 6)
    }

    /// Two loose tiles, and the first one goes to the end of the list. Then both lists of corners look exactly the same.
    @Test func looseTilesDoNotTradePlaces() {
        var mesh = Mesh()
        for x in [Float(0), 5] { mesh.append(Mesh(vertices: [SIMD3(x, 0, 0), SIMD3(x + 1, 0, 0), SIMD3(x + 1, 1, 0), SIMD3(x, 1, 0)].map { Vertex(position: $0) }, faces: [Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: UUID())])) }
        let tiles = HiddenTiles(mesh, [false, true])
        var next = mesh, first = mesh.extracting([0])
        first.updateVertices(first.vertices.indices) { $1.position.y += 2 }
        next.removeFaces([0])
        next.append(first)
        #expect(zip(next.faces, mesh.faces).allSatisfy { $0.corners == $1.corners })
        #expect(tiles.following(next).tiles.isHidden == [true, false])
    }

    @Test func bothSidesOfALeafAreToldApart() {
        var mesh = Mesh()
        let corners = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        mesh.append(Mesh(vertices: corners.map { Vertex(position: $0) }, faces: [
            Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: UUID()), Face(corners: SIMD4(0, 3, 2, 1), uv: .zero, sheet: UUID())
        ]))
        var next = mesh
        next.removeFaces([0])
        #expect(HiddenTiles(mesh, [false, true]).following(next).tiles.isHidden == [true])
        #expect(HiddenTiles(mesh, [true, false]).following(next).tiles.isHidden == [false])
    }

    /// A cut that ends at a hidden tile gives it one more corner, which divides it.
    @Test func piecesOfHiddenTilesStayHidden() {
        let mesh = box(SIMD3(3, 1, 1)), top = mesh.faces.indices.first { mesh.normal(of: $0).y > 0.5 && mesh.center(of: $0).x == 0.5 }!
        let tiles = HiddenTiles(mesh, mesh.faces.indices.map { $0 != top })
        let side = (0..<4).first { corner in mesh.position(mesh.faces[top][corner]).z == 1 && mesh.position(mesh.faces[top][(corner + 1) % 4]).z == 1 }!
        var next = mesh
        next.apply(mesh.cut(face: top, corner: side, at: 0.5, isLoop: true, edges: EdgeTable(mesh, without: Set(mesh.faces.indices).subtracting([top]))))
        #expect(next.faces.count > mesh.faces.count)
        let (found, missing) = tiles.following(next)
        #expect(missing == 0 && found.seen.mesh.faces.count == 2)
        #expect(found.seen.mesh.faces.indices.allSatisfy { found.seen.mesh.normal(of: $0).y > 0.99 })
        // The way back, for when the cut is undone and was made before anything was hidden.
        let back = found.following(mesh)
        #expect(back.missing == 0 && back.tiles.isHidden == tiles.isHidden)
    }

    /// Pushing a surface in makes the walls beside it shorter, whether anybody can see them or not.
    @Test func shorterWallsStayHidden() {
        let mesh = box(SIMD3(1, 3, 1)), top = mesh.faces.indices.first { mesh.normal(of: $0).y > 0.5 }!
        let tiles = HiddenTiles(mesh, mesh.faces.indices.map { $0 != top }), pull = MeshPull(mesh, faces: [top], tile: 1)
        for depth in [Float(0.25), 0.75, 1.5, 0.5] {
            let next = pull.moved(by: SIMD3(0, -depth, 0)).mesh, found = tiles.following(next).tiles
            #expect(found.seen.mesh.faces.count == 1 && found.seen.mesh.bounds?.max.y == 3 - depth, "\(depth)")
        }
        // Pulled out, the new walls are new.
        #expect(tiles.following(pull.moved(by: SIMD3(0, 1, 0)).mesh).tiles.seen.mesh.faces.count == 5)
    }

    @Test func numbersLeadBothWays() {
        let mesh = box(SIMD3(4, 2, 3)), tiles = hiding(mesh) { place, normal in normal.y < 0.5 || place.x > 2 }, seen = tiles.seen
        #expect(seen.isPart && seen.faces.count == 6 && seen.points.count == 12 && seen.hiddenPoints.count == mesh.vertices.count - 12)
        #expect(seen.faces.allSatisfy { mesh.normal(of: $0).y > 0.5 && mesh.center(of: $0).x < 2 && seen.contains(face: $0) })
        #expect(seen.edges.count == 17 && Set(seen.edges).isSubset(of: mesh.uniqueEdges))
        let hit = seen.hit(Ray(origin: SIMD3(1.5, 9, 0.5), direction: -.up))
        #expect(hit.map { mesh.center(of: $0.face) } == SIMD3(1.5, 2, 0.5))
        #expect(seen.hit(Ray(origin: SIMD3(3.5, 9, 0.5), direction: -.up)) == nil)
        // Nothing hidden is on the way.
        #expect(seen.connected(to: hit!.face) == seen.faces && seen.flatArea(around: hit!.face) == seen.faces)
        #expect(SeenMesh(mesh).faces.count == mesh.faces.count && !SeenMesh(mesh).isPart)
    }
}

/// Everything but the selection is hidden, and tools behave as if it was not there.
@MainActor struct IsolationTests {
    private static let size = CGSize(width: 1194, height: 834)
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var isolation: Isolation { editor.isolation }
    private var mesh: Mesh { editor.activeLayer!.mesh }
    private var sheet: UUID { editor.project.sheets[0].id }

    /// A wide block with a hat in a layer of its own, and a second object beside them.
    init() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].name = "Block"
        project.layers[0].mesh.addBlocks(at: .zero, count: SIMD3(4, 2, 4), size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
        var hat = ModelLayer(name: "Hat")
        hat.mesh.addBlocks(at: SIMD3(1, 3, 1), count: SIMD3(2, 1, 2), size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
        project.layers.append(hat)
        var other = SceneObject.empty(named: "Other")
        other.layers[0].mesh.addBlock(at: SIMD3(6, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
        project.objects.append(other)
        editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(3, 1, 2), yaw: 0.6, pitch: 0.7, distance: 18)
        editor.activeLayerID = project.layers[0].id
        editor.modeling.tool = .select
        editor.modeling.elementKind = .face
        editor.modeling.clearSelection()
        useSettings()
    }

    private func useSettings() {
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = true
        CanvasSettings.shared.repeatsMovement = false
        CanvasSettings.shared.clipsTexture = false
    }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera) }
    private func tap(_ place: SIMD3<Float>) { editor.inOneStep { modeling.tap(touch(place)) } }

    private func drag(from start: SIMD3<Float>, to end: SIMD3<Float>, steps: Int = 8) {
        editor.inOneStep {
            modeling.beginStroke(touch(start))
            for step in 1...steps { modeling.moveStroke(touch(simd_mix(start, end, SIMD3(repeating: Float(step) / Float(steps))))) }
            modeling.endStroke()
        }
    }

    /// Drags the arrow of an axis by some way.
    private func move(_ way: SIMD3<Float>) {
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size), start = gizmo.center + simd_normalize(way) * 70 * unit
        #expect(modeling.canGrab(touch(start)))
        drag(from: start, to: start + way)
    }

    private func faces(_ isIncluded: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> Set<Int> { mesh.faces(where: isIncluded) }
    /// The 16 tiles on top of the block.
    private var top: Set<Int> { faces { _, normal in normal.y > 0.5 } }

    /// What the canvas shows: the number of tiles by layer, without layers that have none.
    private var shown: [String: Int] {
        let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
        let layers = frame.bodies.flatMap { body in body.layers.map { ("\(frame.project.objects.first { $0.id == body.object }!.name == "Other" ? "Other" : $0.name)", $0.mesh.faces.count) } }
        return Dictionary(layers.filter { $0.1 > 0 }) { $0 + $1 }
    }

    private func isolate(_ selection: ModelSelection, _ kind: ElementKind) {
        modeling.elementKind = kind
        modeling.selection = selection
        isolation.begin()
        #expect(isolation.isOn)
    }

    // MARK: What is hidden

    @Test func everythingButTheSelectionIsHidden() {
        let object = editor.project.activeObjectID, hat = editor.project.layers[1].id
        #expect(shown == ["Block": 64, "Hat": 16, "Other": 6])
        #expect(!isolation.canBegin)
        for (selection, kind, result) in [
            (ModelSelection(objects: [object]), ElementKind.object, ["Block": 64, "Hat": 16]),
            (ModelSelection(layers: [hat]), .object, ["Hat": 16]),
            (ModelSelection(faces: top), .face, ["Block": 16]),
            (ModelSelection(faces: top), .object, ["Block": 16])
        ] {
            isolate(selection, kind)
            #expect(shown == result, "\(kind)")
            #expect(modeling.selection == selection)
            isolation.end()
            #expect(!isolation.isOn && shown == ["Block": 64, "Hat": 16, "Other": 6])
        }
    }

    /// Points and edges stand for the tiles that use them.
    @Test func pointsAndEdgesKeepTheirTiles() {
        let corner = mesh.vertex(at: SIMD3(4, 2, 4))!, middle = mesh.vertex(at: SIMD3(2, 2, 2))!, next = mesh.vertex(at: SIMD3(3, 2, 2))!
        isolate(ModelSelection(points: [corner]), .point)
        #expect(shown == ["Block": 3])
        isolation.end()
        isolate(ModelSelection(edges: [Edge(middle, next)]), .edge)
        #expect(shown == ["Block": 2])
    }

    @Test func aSelectionOfEverythingHidesNothing() {
        editor.inOneStep { editor.change { $0.objects.removeLast() } }
        modeling.elementKind = .object
        modeling.selectAll()
        #expect(modeling.selection.objects.count == 1 && !isolation.canBegin)
        isolation.toggle()
        #expect(!isolation.isOn)
    }

    /// With a mirror, both sides belong to the selection.
    @Test func theOtherSideOfAMirrorCounts() {
        editor.mirror.axes = [0]
        editor.mirror.isOn = true
        isolate(ModelSelection(faces: faces { place, normal in normal.y > 0.5 && place.x == 0.5 }), .face)
        #expect(shown == ["Block": 8])
    }

    // MARK: Tools

    @Test func tapsGoThroughWhatIsHidden() {
        let hidden = SIMD3<Float>(2.9, 4, 2.9)
        #expect(modeling.sceneHit(touch(hidden))?.layer == editor.project.layers[1].id)
        isolate(ModelSelection(faces: top), .face)
        modeling.clearSelection()
        // The hat was in front of the block here.
        tap(hidden)
        #expect(editor.activeLayer?.name == "Block" && modeling.selection.faces.isSubset(of: top) && modeling.selection.faces.count == 1)
        modeling.clearSelection()
        tap(SIMD3(6.5, 1, 0.5))
        #expect(modeling.selection.isEmpty && editor.project.activeObject.name != "Other")
        // The front of the block is gone too.
        tap(SIMD3(1.5, 0.5, 4))
        #expect(modeling.selection.isEmpty)
        #expect(modeling.sceneHit(touch(SIMD3(1.5, 0.5, 4))) == nil && modeling.menu(touch(SIMD3(6.5, 1, 0.5))) == nil)
    }

    @Test func commandsOnlyTakeWhatCanBeSeen() {
        let part = faces { place, normal in normal.y > 0.5 && place.x < 2 }
        isolate(ModelSelection(faces: part), .face)
        modeling.selectAll()
        #expect(modeling.selection.faces == part)
        let first = part.min()!
        modeling.selection = ModelSelection(faces: [first])
        modeling.invertSelection()
        #expect(modeling.selection.faces == part.subtracting([first]))
        for command in [modeling.selectConnected, modeling.selectSameTile, modeling.selectSameFacing, modeling.selectFlatArea] {
            modeling.selection = ModelSelection(faces: [first])
            command()
            #expect(modeling.selection.faces == part)
        }
        // Around the whole block a loop has 12 tiles.
        modeling.selection = ModelSelection(faces: [first])
        modeling.selectLoop()
        let once = modeling.selection.faces
        modeling.selectLoop()
        #expect(once.isSubset(of: part) && [2, 4].contains(once.count) && modeling.selection.faces.isSubset(of: part))

        modeling.elementKind = .point
        modeling.selectAll()
        #expect(modeling.selection.points.count == 15)
        modeling.elementKind = .edge
        modeling.selectAll()
        #expect(modeling.selection.edges.count == 22)
        modeling.elementKind = .face
        #expect(modeling.selection.faces == part)
    }

    @Test func aBoxOnlyFindsWhatCanBeSeen() {
        for through in [false, true] {
            let part = top
            isolate(ModelSelection(faces: part), .face)
            modeling.selectsThrough = through
            for (kind, count) in [(ElementKind.face, 16), (.point, 25), (.edge, 40)] {
                modeling.elementKind = kind
                modeling.clearSelection()
                func at(_ x: CGFloat, _ y: CGFloat) -> CanvasTouch { CanvasTouch(location: CGPoint(x: x, y: y), size: Self.size, camera: editor.camera) }
                editor.inOneStep {
                    modeling.beginStroke(at(3, 3))
                    modeling.moveStroke(at(1190, 830))
                    modeling.endStroke()
                }
                #expect(modeling.selection.faces.count + modeling.selection.points.count + modeling.selection.edges.count == count, "\(kind), through: \(through)")
            }
            isolation.end()
        }
        modeling.selectsThrough = false
    }

    /// A layer on its own is what a tap takes, and never the object that it belongs to.
    @Test func whatIsThereInPartIsNotTakenAsAWhole() {
        let hat = editor.project.layers[1].id
        isolate(ModelSelection(layers: [hat]), .object)
        modeling.clearSelection()
        tap(SIMD3(2, 4, 2))
        #expect(modeling.selection == ModelSelection(layers: [hat]) && isolation.isOn)
        modeling.clearSelection()
        modeling.selectAll()
        #expect(modeling.selection == ModelSelection(layers: [hat]))
        modeling.invertSelection()
        #expect(modeling.selection.isEmpty)
        isolation.end()

        editor.activeLayerID = editor.project.layers[0].id
        modeling.elementKind = .face
        let part = faces { place, normal in normal.y > 0.5 && place.x < 1 }
        isolate(ModelSelection(faces: part), .face)
        modeling.elementKind = .object
        modeling.clearSelection()
        tap(SIMD3(0.5, 2, 2.5))
        #expect(modeling.takesParts && modeling.selection.faces == part && editor.isPartMarked(0, of: editor.activeLayer!))
        modeling.clearSelection()
        #expect(modeling.menu(touch(SIMD3(0.5, 2, 2.5)))?.children.map(\.title) == ["Copy", "Duplicate", "Delete"])
        #expect(modeling.selection.faces == part && isolation.isOn)
    }

    @Test func paintingAndErasingStayInSight() {
        let part = faces { place, normal in normal.y > 0.5 && place.x < 2 }, before = mesh
        isolate(ModelSelection(faces: part), .face)
        modeling.brush = TileBrush(area: PixelRect(x: 3, y: 2, width: 1, height: 1))
        modeling.tool = .fill(.connected)
        tap(SIMD3(1.5, 2, 1.5))
        #expect(mesh.faces.indices.filter { mesh.faces[$0].uv != before.faces[$0].uv }.count == 8)
        #expect(shown == ["Block": 8])
        modeling.tool = .clear(.area)
        tap(SIMD3(1.5, 2, 1.5))
        #expect(mesh.faces.count == 56 && shown == [:] && isolation.isOn)
        editor.undo()
        #expect(mesh.faces.count == 64 && shown == ["Block": 8])
    }

    @Test func shadingStaysInSight() {
        let part = faces { place, normal in normal.y > 0.5 && place.x < 1 }
        isolate(ModelSelection(faces: part), .face)
        modeling.tool = .shade(.shadow)
        tap(SIMD3(0.7, 2, 1.5))
        func tinted() -> Set<Int> { Set(mesh.faces.indices.filter { mesh.faces[$0].isTinted }) }
        #expect(!tinted().isEmpty && tinted().isSubset(of: faces { place, normal in normal.y > 0.5 && place.x < 1 }))
        editor.inOneStep { modeling.bakeShading() }
        #expect(tinted() == faces { place, normal in normal.y > 0.5 && place.x < 1 })
        #expect(modeling.isShaded)
        editor.inOneStep { modeling.clearShading() }
        #expect(tinted().isEmpty && !modeling.isShaded)
    }

    /// The model stays closed, so the hidden tile at the end of a cut gets another corner. It is still hidden.
    @Test func cutsEndAtTheBorder() {
        let part = faces { place, normal in normal.y > 0.5 && place.z > 1 && place.z < 3 }
        isolate(ModelSelection(faces: part), .face)
        modeling.tool = .cut(.loop)
        tap(SIMD3(1.5, 2, 1.95))
        let cut = mesh.faces.count
        #expect(cut > 64 && cut < 64 + 12)
        #expect(shown == ["Block": 10])
        #expect(EdgeTable(mesh).borders.isEmpty)
        editor.undo()
        #expect(mesh.faces.count == 64 && shown == ["Block": 8])
        editor.redo()
        #expect(mesh.faces.count == cut && shown == ["Block": 10])
    }

    // MARK: Drawing

    @Test func newTilesCanBeSeen() {
        isolate(ModelSelection(faces: top), .face)
        modeling.tool = .tile
        // On the floor beside the block, and in the place of a hidden tile.
        tap(SIMD3(-1.5, 0, 2.5))
        #expect(mesh.faces.count == 65 && shown == ["Block": 17])
        modeling.drawingPlane.choose(.front, editor.camera, step: 1)
        modeling.drawingPlane.move(by: 4 - modeling.plane.height)
        modeling.brush = TileBrush(area: PixelRect(x: 5, y: 1, width: 1, height: 1))
        tap(SIMD3(1.5, 0.5, 4))
        #expect(mesh.faces.count == 65 && shown == ["Block": 18])
        editor.undo()
        #expect(shown == ["Block": 17])
        editor.redo()
        #expect(shown == ["Block": 18])
        isolation.end()
        #expect(shown == ["Block": 65, "Hat": 16, "Other": 6])
    }

    /// Somebody who draws what was there already wants to see it.
    @Test func theSameTileOnceMoreShowsIt() {
        let part = faces { place, normal in normal.y > 0.5 && place.x < 1 }
        isolate(ModelSelection(faces: part), .face)
        modeling.tool = .tile
        modeling.brush = TileBrush(area: PixelRect(x: 5, y: 1, width: 1, height: 1))
        modeling.drawingPlane.choose(.floor, editor.camera, step: 1)
        modeling.drawingPlane.move(by: 2)
        let steps = editor.changeCount
        // Drawn twice, the second time with the picture that it has by then.
        tap(SIMD3(2.5, 2, 2.5))
        #expect(shown == ["Block": 5] && editor.changeCount > steps)
        let before = editor.changeCount
        isolation.end()
        modeling.tool = .select
        isolate(ModelSelection(faces: faces { place, normal in normal.y > 0.5 && place.x < 1 }), .face)
        modeling.tool = .tile
        #expect(shown == ["Block": 4])
        tap(SIMD3(2.5, 2, 2.5))
        #expect(shown == ["Block": 5] && editor.changeCount == before)
    }

    /// Inside of a hidden block there is room for something new, because nobody can know that it is there. A shape is a layer of its own, which can
    /// be seen from the start.
    @Test func shapesAreWholeWhereverTheyAre() {
        let part = faces { place, normal in normal.y < -0.5 && place.x < 1 }
        isolate(ModelSelection(faces: part), .face)
        #expect(shown == ["Block": 4])
        modeling.tool = .solid(.box)
        tap(SIMD3(2.5, 0, 2.5))
        #expect(modeling.draft?.solid.origin == SIMD3(2, 0, 2))
        #expect(shown == ["Block": 4, "Box": 6])
        // Pulled up through the hidden top it is still whole.
        let grip = editor.camera.project(modeling.place(of: SolidHandle(axis: 1, isUpper: true), on: modeling.draft!, editor.camera, Self.size), in: Self.size)!
        editor.inOneStep {
            var finger = CanvasTouch(location: grip, size: Self.size, camera: editor.camera)
            modeling.beginStroke(finger)
            for _ in 0..<20 {
                finger.location.y -= 10
                modeling.moveStroke(finger)
            }
            modeling.endStroke()
        }
        let height = Int(modeling.draft?.solid.size.y ?? 0)
        #expect(height > 2 && shown == ["Block": 4, "Box": 2 + 4 * height], "\(height)")
        editor.undo()
        isolation.end()
        #expect(mesh.faces.count == 6)
        editor.undo()
        #expect(mesh.faces.count == 64)
    }

    /// After everything in sight was deleted, the layer in hand is a hidden one. It takes in new tiles all the same.
    @Test func aHiddenLayerTakesNewTiles() {
        let hat = editor.project.layers[1].id
        isolate(ModelSelection(layers: [hat]), .object)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(shown == [:] && editor.project.layers.count == 1 && isolation.isOn)
        modeling.tool = .tile
        tap(SIMD3(-1.5, 0, 2.5))
        #expect(shown == ["Block": 1] && mesh.faces.count == 65)
        editor.undo()
        #expect(shown == [:])
    }

    // MARK: Changing

    @Test func pointsOnTheBorderTakeHiddenTilesAlong() {
        isolate(ModelSelection(faces: top), .face)
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: [mesh.vertex(at: SIMD3(4, 2, 4))!])
        move(SIMD3(0, 1, 0))
        #expect(shown == ["Block": 16] && mesh.faces.count == 64)
        // Nothing is torn open.
        #expect(EdgeTable(mesh).borders.isEmpty && mesh.bounds?.max.y == 3)
        editor.undo()
        #expect(shown == ["Block": 16] && mesh.bounds?.max.y == 2)
        editor.redo()
        #expect(shown == ["Block": 16] && mesh.bounds?.max.y == 3)
        isolation.end()
        #expect(mesh.faces { _, normal in normal.y < 0.1 }.count == 48)
    }

    @Test func pullsKeepHiddenWallsHidden() {
        isolate(ModelSelection(faces: top), .face)
        editor.inOneStep { modeling.extrude() }
        #expect(mesh.bounds?.max.y == 3 && shown == ["Block": 32])
        editor.undo()
        // Down again by typing, and back up in the same step.
        editor.inOneStep { modeling.extrude() }
        for (height, count) in [(-8.0, 16), (-24, 16), (-4, 16), (8, 32)] {
            editor.inOneStep { modeling.setAmount(height, at: 0) }
            #expect(shown == ["Block": count] && mesh.bounds?.max.y == 2 + Float(height) / 16, "\(height)")
        }
    }

    /// Something that is moved does not get stuck to things that nobody can see.
    @Test func hiddenPointsHoldOnToNothing() {
        editor.inOneStep { editor.changeMesh { $0.append(tile(at: SIMD3(1, 2.5, 6))) } }
        let part = faces { place, _ in place.z > 5 }
        isolate(ModelSelection(faces: part), .face)
        // Up to the corner of the block.
        move(SIMD3(0, 0, -2))
        #expect(shown == ["Block": 1])
        let count = mesh.vertices.count
        editor.inOneStep { modeling.setAmount(-32, at: 0) }
        #expect(mesh.vertices.count == count && mesh.pieces.count == 2)
        modeling.elementKind = .point
        modeling.selectAll()
        editor.inOneStep { modeling.deleteSelection() }
        #expect(mesh.faces.count == 64 && shown == [:])
    }

    private func tile(at place: SIMD3<Float>) -> Mesh {
        Mesh(vertices: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, -1), SIMD3(0, 0, -1)].map { Vertex(position: place + $0) }, faces: [Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: sheet)])
    }

    @Test func deletingAPointKeepsHiddenTiles() {
        isolate(ModelSelection(faces: top), .face)
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: [mesh.vertex(at: SIMD3(4, 2, 4))!])
        editor.inOneStep { modeling.deleteSelection() }
        // Only the tile in sight loses its corner.
        #expect(mesh.faces.count == 64 && mesh.faces.count { $0.count == 3 } == 1 && shown == ["Block": 16])
    }

    /// One side is copied to the other, but only as far as it can be seen.
    @Test func copyingASideLeavesHiddenTilesAlone() {
        editor.inOneStep { editor.changeMesh { $0.append(tile(at: SIMD3(0, 5, 1))) } }
        let part = faces { place, _ in place.y == 5 }
        isolate(ModelSelection(faces: part), .face)
        editor.mirror.axes = [0]
        editor.mirror.isOn = true
        #expect(modeling.mirrorSides.count == 1 && !modeling.isSymmetric)
        editor.inOneStep { modeling.copySide(modeling.mirrorSides[0]) }
        #expect(shown == ["Block": 2] && mesh.faces.count == 66 && modeling.isSymmetric)
        editor.undo()
        #expect(shown == ["Block": 1] && mesh.faces.count == 65)
    }

    // MARK: A way of looking

    /// Hiding is no step, and nothing of it is in the project.
    @Test func nothingOfItIsPartOfTheProject() throws {
        editor.inOneStep { editor.changeMesh { $0.append(tile(at: SIMD3(0, 5, 1))) } }
        let steps = editor.changeCount, canRedo = editor.canRedo, data = try JSONEncoder().encode(editor.project)
        isolate(ModelSelection(faces: top), .face)
        #expect(editor.changeCount == steps && editor.canRedo == canRedo)
        #expect(try JSONEncoder().encode(editor.project).count == data.count && editor.project.allLayers.allSatisfy(\.isVisible))
        #expect(editor.project.layers[0].mesh.faces.count == 65)
        // A step from before is taken back while it is on.
        editor.undoStep()
        #expect(mesh.faces.count == 64 && shown == ["Block": 16] && isolation.isOn)
        editor.redo()
        #expect(mesh.faces.count == 65)
        isolation.end()
        #expect(editor.changeCount == steps + 2)
    }

    @Test func undoGoesOnWithSomethingThatCanBeSeen() {
        let first = editor.project.activeObjectID, other = editor.project.objects[1].id
        // The step before belongs to the other object.
        editor.activate(other)
        editor.inOneStep { editor.changeMesh { $0.updateVertices([0]) { $1.position.y -= 1 } } }
        editor.activate(first)
        editor.inOneStep { editor.changeMesh { $0.updateVertices([0]) { $1.position.y -= 1 } } }
        isolate(ModelSelection(objects: [first]), .object)
        editor.undo()
        editor.undo()
        #expect(editor.project.activeObjectID == first && shown == ["Block": 64, "Hat": 16])
        #expect(modeling.selection.objects.isSubset(of: [first]))
        editor.redo()
        editor.redo()
        #expect(editor.project.activeObjectID == first && shown == ["Block": 64, "Hat": 16])
    }

    @Test func otherModesShowEverything() {
        isolate(ModelSelection(faces: top), .face)
        editor.mode = .rig
        #expect(!isolation.isActive && shown == ["Block": 64, "Hat": 16, "Other": 6])
        editor.mode = .animate
        #expect(shown == ["Block": 64, "Hat": 16, "Other": 6])
        editor.mode = .pixel
        #expect(shown == ["Block": 16])
        editor.mode = .model
        #expect(shown == ["Block": 16] && isolation.isOn)
        // What somebody goes on with in another mode can be seen here as well.
        editor.mode = .rig
        editor.activate(editor.project.objects[1].id)
        editor.mode = .model
        #expect(shown == ["Block": 16, "Other": 6])
    }

    @Test func thingsFromTheListComeIntoSight() {
        let hat = editor.project.layers[1].id, block = editor.project.layers[0].id, other = editor.project.objects[1]
        isolate(ModelSelection(faces: faces { place, normal in normal.y > 0.5 && place.x < 1 }), .face)
        isolation.show(.layer(hat))
        #expect(shown == ["Block": 4, "Hat": 16])
        isolation.show(.layer(other.layers[0].id))
        #expect(shown == ["Block": 4, "Hat": 16, "Other": 6] && isolation.isOn)
        // Nothing is hidden any more, so the button has no reason to stay.
        isolation.show(.layer(block))
        #expect(shown == ["Block": 64, "Hat": 16, "Other": 6] && !isolation.isOn)
    }

    @Test func aHiddenPartComesIntoSightAlone() {
        editor.inOneStep { editor.changeMesh { $0.append(tile(at: SIMD3(0, 5, 1))) } }
        let block = editor.project.layers[0].id, hat = editor.project.layers[1].id
        isolate(ModelSelection(layers: [hat]), .object)
        #expect(shown == ["Hat": 16])
        isolation.show(.part(block, 1))
        #expect(shown == ["Hat": 16, "Block": 1])
        isolation.show(.part(block, 0))
        #expect(shown == ["Hat": 16, "Block": 65])
    }

    @Test func newThingsCanBeSeen() {
        isolate(ModelSelection(faces: top), .face)
        editor.inOneStep { editor.addObject() }
        editor.inOneStep { editor.changeMesh { $0.append(tile(at: SIMD3(0, 5, 1))) } }
        #expect(shown["Block"] == 16 && shown.values.reduce(0, +) == 17)
        editor.inOneStep { editor.duplicateObject(editor.project.activeObjectID) }
        #expect(shown.values.reduce(0, +) == 18)
        // Copies of something hidden are made from its menu, which takes it in hand first.
        isolation.show(.object(editor.project.objects.last!.id))
        editor.inOneStep { editor.duplicateObject(editor.project.objects.last!.id) }
        #expect(shown["Other"] == 6 && shown.values.reduce(0, +) == 30)
    }

    /// Two linked copies change together, although one of them is hidden.
    @Test func linkedCopiesFollowInHiding() {
        let first = editor.project.activeObjectID
        var copies: Set<UUID> = []
        editor.inOneStep { copies = editor.duplicateObjects([first], linked: true) }
        editor.activate(first)
        editor.activeLayerID = editor.project.layers[0].id
        modeling.tool = .select
        isolate(ModelSelection(faces: top), .face)
        editor.inOneStep { modeling.extrude() }
        #expect(shown == ["Block": 32])
        #expect(editor.project.objects.first { copies.contains($0.id) }?.layers[0].mesh.bounds?.max.y == 3)
    }

    // MARK: Pixel

    @Test func paintingOnTheModelStaysInSight() {
        let pixels = editor.pixels!
        isolate(ModelSelection(faces: faces { place, normal in normal.y > 0.5 && place.x < 1 }), .face)
        editor.mode = .pixel
        pixels.paintsOnModel = true
        pixels.tool = .pencil
        #expect(pixels.canGrab(touch(SIMD3(0.5, 2, 3.5))) && !pixels.canGrab(touch(SIMD3(3.5, 2, 3.5))) && !pixels.canGrab(touch(SIMD3(6.5, 1, 0.5))))
        // A wide brush ends where the next tile is hidden.
        pixels.brushSize = 8
        pixels.hover(touch(SIMD3(0.98, 2, 3.5)))
        let shownFaces = faces { place, normal in normal.y > 0.5 && place.x < 1 }
        #expect(!pixels.hovered.isEmpty && pixels.hovered.keys.allSatisfy { shownFaces.contains($0.face) })
        isolation.end()
        pixels.hover(touch(SIMD3(0.98, 2, 3.5)))
        #expect(pixels.hovered.keys.contains { !shownFaces.contains($0.face) })
    }

    // MARK: Speed

    /// Every step of a drag finds all hidden tiles again and makes a new picture of what is left.
    /// A lamp that is out of sight gives off no light, and hidden water wakes nobody up.
    @Test func lampsAndMovingTilesHideToo() throws {
        var project = Waterside.project()
        project.animate(Waterside.fire, onSheet: 0, with: .flicker)
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        project.sheets[0].setGlow(255, of: PixelMask(Waterside.fire))
        let editor = Editor(document: ProjectDocument(project: project)), renderer = try #require(Renderer.pictures), size = 160
        editor.modeling.tool = .select
        let camera = OrbitCamera(target: SIMD3(2.5, 0, 1.5), yaw: 0.4, pitch: 0.9, distance: 6), canvas = CGSize(width: size, height: size)
        /// The moving tiles in sight, and how bright the ground beside the fire is at night.
        func look() throws -> (moving: Set<PixelRect>, light: Int) {
            var frame = editor.sceneFrame(camera: camera, colors: CanvasColors(.current), size: canvas, isPreview: true, night: 1)
            // A flame is not equally bright in all of its pictures.
            frame.showPictures(at: 0)
            let image = try #require(renderer.picture(of: frame, width: size, height: size)), place = try #require(camera.project(SIMD3(2.7, 0, 1.95), in: canvas))
            let pixel = image[Int(place.x), Int(place.y)]
            #expect(pixel.a == 255)
            return (Set(renderer.movingTiles.map(\.area)), Int(pixel.r) + Int(pixel.g) + Int(pixel.b))
        }
        func isolate(_ isShown: (SIMD3<Float>, SIMD3<Float>) -> Bool) {
            editor.isolation.end()
            editor.modeling.elementKind = .face
            editor.modeling.selection = ModelSelection(faces: editor.activeLayer!.mesh.faces(where: isShown))
            editor.isolation.begin()
        }
        let whole = try look()
        #expect(whole.moving == [Waterside.fire, Waterside.water])
        isolate { $1.y > 0.5 && $0.y > -0.05 }
        let ground = try look()
        #expect(ground.moving.isEmpty && ground.light < whole.light - 30, "\(ground.light) of \(whole.light)")
        isolate { center, normal in normal.y > 0.5 && center.y > -0.05 || distance(center, SIMD3(2.5, 0.5, 1.5)) < 0.1 }
        let lit = try look()
        #expect(lit.moving == [Waterside.fire] && lit.light > ground.light + 30, "\(lit.light) and \(ground.light)")
        editor.isolation.end()
        #expect(try look() == whole)
    }

    @Test func largeModelsStayFast() {
        let editor = Editor(document: ProjectDocument(project: Look.hills(tiles: 20_000))), modeling = editor.modeling!, mesh = editor.activeLayer!.mesh
        func measure(_ name: String, _ count: Int = 9, _ body: () -> Void) -> Duration {
            let times = (0..<count).map { _ in ContinuousClock().measure(body) }.sorted()
            print("ISOLATION \(name): \(times[count / 2].formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2))))")
            return times[count / 2]
        }
        modeling.tool = .select
        modeling.elementKind = .face
        for (name, share) in [("a few tiles", 100), ("nearly everything", 19_000)] {
            modeling.selection = ModelSelection(faces: Set(0..<share))
            editor.isolation.begin()
            let points = Set(mesh.vertices(of: 0..<40)), move = PointMove(mesh, points, keepsShape: true, mirror: nil)
            var height: Float = 0
            editor.beginChange()
            let step = measure("\(name), one step of a drag") {
                height += 0.01
                let next = move.moved { $0 + SIMD3(0, height, 0) }
                editor.changeMesh { $0 = next }
                _ = editor.visibleProject
            }
            let still = measure("\(name), an image without a change") { _ = editor.visibleProject }
            let touch = CanvasTouch(location: CGPoint(x: 600, y: 400), size: Self.size, camera: editor.camera)
            _ = measure("\(name), finding what is touched") { _ = modeling.sceneHit(touch) }
            editor.cancelChange()
            _ = measure("\(name), a step without hidden tiles") { _ = move.moved { $0 + SIMD3(0, 1, 0) } }
            #expect(editor.visibleProject.layers[0].mesh.faces.count == share)
            #expect(step < .milliseconds(25) && still < .milliseconds(1))
            editor.isolation.end()
        }
    }
}
