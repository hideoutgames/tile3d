import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Painting on unwrapped faces, on the model and on the flat texture.
@MainActor struct TexturePaintingTests {
    private typealias Shapes = UnwrapTests
    private let editor: Editor
    private var pixels: PixelController { editor.pixels }
    private var texture: Sheet { editor.project.sheets.first { $0.isUnwrapped }! }
    private var mesh: Mesh { editor.project.layers[0].mesh }
    private static let size = CGSize(width: 800, height: 600)
    private static let ink = RGBA(r: 1, g: 2, b: 3, a: 255)

    init() throws {
        CanvasSettings.shared.asksToConvert = false
        editor = Editor(document: ProjectDocument(project: Shapes.project(Shapes.blocks([.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)], Shapes.plain), [Shapes.plain])))
        editor.change { project in
            // One color everywhere, so that nothing but edges can stop a fill.
            project.layers[0].mesh.updateFaces { _, face in for (corner, place) in Shapes.tile(2, 1).enumerated() { face.setUV(place, at: corner) } }
        }
        editor.endMoment()
    }

    private func unwrap(_ detail: Int = 1) {
        editor.unwrap(editor.unwrapSubject(layers: [editor.project.layers[0].id]), detail: detail)
        editor.endMoment()
        editor.mode = .pixel
        pixels.color = Self.ink
        pixels.paintsOnModel = true
    }

    /// A finger that comes from the direction in which a place looks.
    private func touch(_ point: SIMD3<Float>, from way: SIMD3<Float>) -> CanvasTouch {
        var camera = OrbitCamera(target: point, distance: 6)
        (camera.yaw, camera.pitch) = (atan2(way.x, way.z), asin(min(max(way.y, -0.99), 0.99)))
        return CanvasTouch(location: CGPoint(x: Self.size.width / 2, y: Self.size.height / 2), size: Self.size, camera: camera)
    }

    /// How many pixels have the ink by now, on every face.
    private func inked() -> [Int: Int] {
        let image = texture.composite
        return Dictionary(uniqueKeysWithValues: mesh.faces.indices.compactMap { face in
            let area = mesh.faces[face].pixelArea, count = (area.y..<area.maxY).reduce(0) { sum, y in sum + (area.x..<area.maxX).count { image[$0, y] == Self.ink } }
            return count > 0 ? (face, count) : nil
        })
    }

    private func faces(_ way: SIMD3<Float>) -> Set<Int> { Set(mesh.faces.indices.filter { dot(mesh.normal(of: $0), way) > 0.9 }) }

    // MARK: On the model

    /// With tiles, a dot shows up everywhere. On a texture it is only where the finger was, and nobody gets asked about others.
    @Test func aDotIsOnlyInOnePlace() {
        pixels.color = Self.ink
        editor.mode = .pixel
        pixels.paintsOnModel = true
        pixels.tool = .pencil
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        #expect(pixels.offer?.bystanders.count == mesh.faces.count - 1)
        editor.undoStep()
        unwrap()
        pixels.tool = .pencil
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        #expect(pixels.offer == nil && inked().count == 1 && inked().values.first == 1)
        #expect(faces(.forward).contains(inked().keys.first ?? -1) && pixels.lastFace?.face == inked().keys.first)
    }

    /// Colors run over a whole side, whatever number of faces it has, and stop at its edges.
    @Test func fillStopsAtEdges() {
        unwrap()
        pixels.tool = .fill
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        #expect(Set(inked().keys) == faces(.forward) && inked().values.allSatisfy { $0 == 256 })
        // Around the corner, it needs another tap. This side is as large as the block is wide, and the step in it has an edge as well.
        pixels.tap(touch(SIMD3(0, 0.5, 0.5), from: -.right))
        #expect(Set(inked().keys) == faces(.forward).union(faces(-.right).filter { mesh.center(of: $0).x < 0.1 }))
    }

    /// Replacing a color means the whole layer.
    @Test func replacingReachesEverything() {
        unwrap(2)
        pixels.tool = .replace
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        #expect(inked().count == mesh.faces.count && inked().values.allSatisfy { $0 == 1024 })
        editor.undoStep()
        #expect(inked().isEmpty)
    }

    /// Something round has no edges, so one tap paints all around it.
    @Test(arguments: [true, false]) func fillGoesAroundRoundThings(isSmooth: Bool) {
        editor.changeMesh { mesh in
            mesh = Shapes.solid(.cylinder, SIMD3(2, 1, 2), detail: isSmooth ? 6 : 16, Shapes.plain)
            mesh.weld()
            if isSmooth { let old = mesh; mesh.updateFaces { index, face in face.isSmooth = abs(old.normal(of: index).y) < 0.1 } }
        }
        unwrap()
        pixels.tool = .fill
        let wall = mesh.faces.indices.filter { abs(mesh.normal(of: $0).y) < 0.1 }
        pixels.tap(touch(mesh.center(of: wall[0]), from: mesh.normal(of: wall[0])))
        #expect(Set(inked().keys).isSuperset(of: wall) && faces(.up).allSatisfy { inked()[$0, default: 0] < 40 })
    }

    /// A brush goes on around an edge of the model, although both sides are far apart on the texture.
    @Test func brushesGoAroundEdges() {
        unwrap()
        pixels.tool = .pencil
        pixels.brushSize = 6
        pixels.tap(touch(SIMD3(0, 1.99, 1), from: simd_normalize(SIMD3(-1, 1, 1))))
        #expect(inked().count == 3 && inked().values.reduce(0, +) > 20)
    }

    /// Sheets and textures remember their brush each. A fine texture has larger ones.
    @Test func everyDetailHasItsBrush() {
        pixels.brushSize = 3
        unwrap(8)
        #expect(pixels.largestBrush == 128 && pixels.brushSize == 24)
        pixels.brushSize = 100
        editor.showSheet(Shapes.plain.id)
        #expect(pixels.largestBrush == 16 && pixels.brushSize == 3)
        editor.showSheet(texture.id)
        #expect(pixels.brushSize == 100)
    }

    /// A stroke that runs on to other pixels stays as wide on the model, although they are larger or smaller there.
    @Test(arguments: [true, false]) func strokesKeepTheirWidth(beginsOnTexture: Bool) throws {
        let front = try #require(faces(.forward).first { mesh.center(of: $0).x < 1 && mesh.center(of: $0).y < 1 })
        editor.unwrap(UnwrapSubject(faces: [editor.project.layers[0].id: [front]], isWhole: false, name: "Door"), detail: 4)
        editor.mode = .pixel
        (pixels.color, pixels.tool) = (Self.ink, .pencil)
        let places = [SIMD3<Float>(0.5, 0.5, 1), SIMD3(1.5, 0.5, 1)].map { touch($0, from: .forward) }
        editor.showSheet(Shapes.plain.id)
        pixels.brushSize = 1
        editor.showSheet(texture.id)
        pixels.brushSize = 8
        // Before the first touch, the brush shows with the size that a stroke is going to have there.
        for (place, size) in zip(places, [64, 1]) {
            pixels.hover(place)
            #expect(pixels.hovered.values.reduce(0) { $0 + $1.count } == size)
        }
        pixels.beginStroke(places[beginsOnTexture ? 0 : 1])
        pixels.moveStroke(places[beginsOnTexture ? 1 : 0])
        pixels.endStroke()
        let tiles = editor.project.sheets[0].composite.pixels.count { $0 == Self.ink }
        #expect(inked()[front] == (beginsOnTexture ? 64 : 16) && tiles == (beginsOnTexture ? 4 : 1), "\(inked()[front] ?? 0), \(tiles)")
    }

    // MARK: Copies

    /// Linked copies always look the same, so there is nothing to offer. Others can get a texture of their own afterwards.
    @Test func copiesCanBePaintedOnTheirOwn() throws {
        unwrap()
        let first = editor.project.activeObjectID, id = texture.id
        let copy = try #require(editor.duplicateObjects([first]).first)
        editor.change { project in project.updateObject(copy) { $0.transform(by: simd_float4x4(translation: SIMD3(0, 0, -8))) } }
        editor.endMoment()
        pixels.tool = .pencil
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        #expect(pixels.offer == nil && editor.project.sheets.count == 2)
        editor.unlinkObjects([copy])
        editor.endMoment()
        pixels.tap(touch(SIMD3(1.5, 0.5, 1), from: .forward))
        let offer = try #require(pixels.offer)
        #expect(offer.bystanders.count == 1)
        pixels.acceptOffer()
        let layers = editor.project.allLayers, painted = try #require(layers.first { $0.texture != id }), other = try #require(layers.first { $0.texture == id })
        #expect(editor.project.sheets.count == 3 && painted.mesh.faces.allSatisfy { $0.sheet == painted.texture } && other.mesh.faces.allSatisfy { $0.sheet == id })
        func count(_ sheet: UUID?) -> Int { sheet.flatMap(editor.project.sheet)?.composite.pixels.count { $0 == Self.ink } ?? 0 }
        #expect(count(painted.texture) == 2 && count(id) == 1)
        editor.undoStep()
        #expect(editor.project.sheets.count == 2 && editor.project.allLayers.allSatisfy { $0.texture == id })
        // Whoever only wants to change what is under the finger gets that right away.
        pixels.makesUnique = true
        pixels.tap(touch(SIMD3(0.5, 1.5, 1), from: .forward))
        #expect(pixels.offer == nil && editor.project.sheets.count == 3)
    }

    // MARK: On the flat texture

    /// Only what a face shows can be painted, so nothing gets lost beside it.
    @Test func nothingIsPaintedBesideFaces() throws {
        unwrap()
        pixels.paintsOnModel = false
        pixels.tool = .fill
        let isShown = editor.project.shownPixels(of: texture), empty = try #require(isShown.firstIndex(of: false)), before = texture.composite.pixels
        pixels.begin(at: PixelPoint(x: empty % texture.width, y: empty / texture.width), isTap: true)
        pixels.end()
        #expect(texture.composite.pixels == before)
        pixels.tool = .pencil
        pixels.brushSize = 16
        let area = mesh.faces[0].pixelArea
        pixels.begin(at: area.corner)
        pixels.move(to: PixelPoint(x: area.maxX + 30, y: area.y))
        pixels.end()
        #expect(zip(texture.composite.pixels, isShown).allSatisfy { $1 || $0.a == 0 } && !inked().isEmpty)
    }

    /// A stroke can also stay in the piece that it begins on.
    @Test func strokesStayInTheirPiece() throws {
        editor.changeMesh { $0.append(Shapes.blocks([SIMD3(5, 0, 0)], Shapes.plain)) }
        unwrap()
        pixels.paintsOnModel = false
        (pixels.tool, pixels.staysInTile, pixels.brushSize) = (.pencil, true, 3)
        let first = mesh.faces[0].pixelArea, last = mesh.faces[mesh.faces.count - 1].pixelArea
        pixels.begin(at: PixelPoint(x: first.x + 5, y: first.y + 5))
        pixels.move(to: PixelPoint(x: last.x + 8, y: last.y + 8))
        pixels.end()
        let parts = mesh.pieces.map(Set.init), touched = try #require(parts.first { $0.contains(0) })
        #expect(!inked().isEmpty && inked().keys.allSatisfy(touched.contains))
        // A texture has no tiles to work on, and no mirror.
        pixels.focus(on: .zero)
        #expect(pixels.focus == nil && !pixels.symmetry.isActive && pixels.motionArea == nil)
    }

    /// Only sheets have tiles to build with. Whoever goes back to building has the last one in hand again.
    @Test func buildingNeedsTiles() {
        unwrap()
        #expect(editor.activeSheet?.id == texture.id)
        editor.mode = .model
        #expect(editor.activeSheet?.id == texture.id && editor.modeling.tileLength == 1 && editor.gridLength == 1)
        editor.modeling.tool = .tile
        #expect(editor.activeSheet?.id == Shapes.plain.id)
        editor.showSheet(texture.id)
        editor.mode = .pixel
        editor.mode = .model
        #expect(editor.activeSheet?.id == Shapes.plain.id)
    }

    /// The same after coming back to a project that was closed with a texture in hand. The tile that was chosen is still there, too.
    @Test func theChosenTileSurvives() throws {
        editor.changeMesh { $0 = Shapes.blocks([.zero], Shapes.plain) }
        editor.change { $0.sheets.append(Shapes.sheet) }
        editor.showSheet(Shapes.sheet.id)
        editor.modeling.brush = TileBrush(area: PixelRect(x: 7, y: 7, width: 1, height: 1))
        unwrap()
        let saved = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), other = Editor(document: ProjectDocument(project: editor.project))
        other.toolMemory = saved
        #expect(other.activeSheet?.id == texture.id && texture.columns < 8 && other.modeling.brush == editor.modeling.brush)
        other.mode = .model
        other.modeling.tool = .tile
        #expect(other.activeSheet?.id == Shapes.sheet.id)
    }

    /// A tap with the glow tool lights what looks like one thing, but only on its own piece.
    @Test func lightStaysOnItsPiece() throws {
        unwrap()
        pixels.tool = .glow
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), from: .forward))
        let glow = try #require(texture.glow?.image), piece = try #require(editor.textureLooks.piece(at: mesh.faces[faces(.forward).first!].pixelArea.corner, of: texture, in: editor.project))
        let lit = glow.pixels.indices.filter { glow.pixels[$0].a > 0 }
        #expect(!lit.isEmpty && lit.allSatisfy { piece.contains($0 % texture.width, $0 / texture.width) })
    }

    // MARK: The menu

    /// Everything that is chosen together shares a texture, which has the name of the layer or of the folder around all of them.
    @Test func whatUnwrapMeans() throws {
        var other = SceneObject.empty(named: "Tower"), hidden = SceneObject.empty(named: "Hidden")
        (other.layers[0].mesh, hidden.layers[0].mesh, hidden.layers[0].isVisible) = (Shapes.blocks([SIMD3(4, 0, 0)], Shapes.plain), Shapes.blocks([SIMD3(8, 0, 0)], Shapes.plain), false)
        editor.change { project in
            project.objects[0].rename("House")
            project.add(other)
            project.add(hidden)
        }
        let layers = editor.project.allLayers.map(\.id), house = editor.project.objects[0].id
        #expect(editor.unwrapSubject(layers: [layers[0]]).name == "House" && editor.unwrapSubject(layers: [layers[0]]).isWhole)
        #expect(editor.unwrapSubject(layers: Set(layers)).faces.count == 2 && editor.unwrapNeeds(layers: [layers[2]]) != nil && editor.unwrapNeeds(layers: Set(layers)) == nil)
        let folder = editor.group(ModelSelection(objects: [house, other.id]))
        editor.change { project in if let index = project.folders.firstIndex(where: { $0.id == folder }) { project.folders[index].name = "Village" } }
        let subject = editor.unwrapSubject(layers: Set(layers))
        #expect(subject.name == "Village" && editor.unwrapDetail(of: subject) == nil)
        editor.endMoment()
        editor.unwrap(subject, detail: 2)
        #expect(pixels.paintsOnModel)
        #expect(editor.project.sheets.map(\.name).last == "Village" && editor.unwrapDetail(of: subject) == 2 && editor.unwrapDetail(of: editor.unwrapSubject(layers: [layers[0]])) == 2)
        #expect(editor.project.allLayers.filter { $0.texture == texture.id }.count == 2 && editor.activeSheet?.id == texture.id && editor.lastStepName == .unwrap)
        // One of them alone gets another texture, because the first one belongs to both.
        editor.unwrap(editor.unwrapSubject(layers: [layers[0]]), detail: 4)
        #expect(editor.project.sheets.filter(\.isUnwrapped).map(\.name).sorted() == ["House", "Village"] && editor.project.sheets.filter(\.isUnwrapped).map(\.tileSize).sorted() == [32, 64])
    }

    /// Selected faces mean only themselves, also on the other side of the mirror.
    @Test func selectedFacesAlone() throws {
        let modeling = editor.modeling!
        modeling.elementKind = .face
        #expect(modeling.unwrapSubject == nil)
        modeling.selection = ModelSelection(faces: faces(.up))
        let subject = try #require(modeling.unwrapSubject)
        #expect(!subject.isWhole && subject.faces == [editor.project.layers[0].id: faces(.up)])
        editor.unwrap(subject, detail: 1)
        #expect(editor.project.layers[0].texture == nil && modeling.selection.faces == faces(.up) && editor.unwrapDetail(of: subject) == 1)
        #expect(mesh.faces.count { $0.sheet == texture.id } == faces(.up).count)
        // The panel shows where they are, and there is nothing to choose on it.
        #expect(modeling.textureOutlines.count == faces(.up).count && editor.activeSheet?.id == texture.id)
        modeling.elementKind = .object
        modeling.select(objects: [editor.project.activeObjectID])
        #expect(modeling.unwrapSubject?.isWhole == true)
    }

    /// The menu tells which texture is as fine as what is there now. Whatever was painted loses no pixels with that one.
    @Test func asFineAsNow() {
        editor.changeMesh { $0 = Shapes.blocks([.zero, SIMD3(1, 0, 0)]) }
        editor.change { $0.sheets.append(Shapes.sheet) }
        let layer = editor.project.layers[0].id
        #expect(editor.detail(keeping: editor.unwrapSubject(layers: [layer])) == 1)
        editor.unwrap(UnwrapSubject(faces: [layer: [0]], isWhole: false, name: "Door"), detail: 4)
        #expect(editor.detail(keeping: editor.unwrapSubject(layers: [layer])) == 4 && editor.detail(keeping: UnwrapSubject(faces: [layer: [1]], isWhole: false, name: "")) == 1)
    }

    /// Shapes become tiles, and people agree to that first. Without a question, they do so right away.
    @Test func shapesAskFirst() throws {
        CanvasSettings.shared.asksToConvert = true
        defer { CanvasSettings.shared.asksToConvert = false }
        var project = Project(layers: [ModelLayer(name: "Layer 1")], sheets: [Shapes.plain], palette: Palette.standard)
        project.addFirstCube(on: Shapes.plain)
        let editor = Editor(document: ProjectDocument(project: project))
        let layer = try #require(editor.project.allLayers.first)
        #expect(layer.shape != nil)
        editor.unwrap(editor.unwrapSubject(layers: [layer.id]), detail: 1)
        let question = try #require(editor.convertQuestion)
        #expect(editor.project.sheets.count == 1)
        editor.convertQuestion = nil
        editor.convertShapes(question.layers, then: question.action)
        #expect(editor.project.allLayers[0].shape == nil && editor.project.allLayers[0].texture != nil && editor.project.sheets.count == 2)
    }

    /// After undo, the sheet from before is in hand again.
    @Test func undoLeadsBackToTheTiles() {
        unwrap()
        editor.undoStep()
        #expect(editor.project.sheets.count == 1 && editor.activeSheet?.id == Shapes.plain.id && editor.project.layers[0].texture == nil)
        editor.redo()
        #expect(editor.project.sheets.count == 2 && editor.project.layers[0].texture == editor.project.sheets[1].id)
    }

    /// A whole layer can be painted with a tile. That goes onto its texture.
    @Test func tilesAreStampsOnATexture() {
        unwrap()
        editor.mode = .model
        let modeling = editor.modeling!
        modeling.select(objects: [editor.project.activeObjectID])
        editor.showSheet(Shapes.plain.id)
        modeling.brush = TileBrush(area: PixelRect(x: 5, y: 2, width: 1, height: 1))
        modeling.paintSelection()
        let color = Shapes.plain.composite[5 * 16 + 3, 2 * 16 + 3], image = texture.composite
        #expect(mesh.faces.allSatisfy { $0.sheet == texture.id } && image.pixels.allSatisfy { $0.a == 0 || $0 == color } && image.pixels.contains(color))
    }
}
