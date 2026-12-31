import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Copying and pasting single tiles, cells of levels and pixels. Whole objects and layers have tests of their own.
@MainActor struct CopyingTests {
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var levels: LevelController { editor.levels }
    private var pixels: PixelController { editor.pixels }
    private var project: Project { editor.project }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(2, 0.5, 1), yaw: 0.5, pitch: 0.6, distance: 16)
        UIPasteboard.general.items = []
    }

    private func inOneStep(_ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private var lastStep: StepName? { editor.lastStepName }

    /// Tiles that lie on the floor in a row along x.
    private func row(_ count: Int, sheet: UUID, at x: Int = 0) -> Mesh {
        var builder = MeshBuilder()
        for x in x..<x + count {
            let corners = [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)].map { $0 + SIMD3(Float(x), 0, 0) }
            _ = builder.add(corners, uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero], sheet: sheet)
        }
        return builder.mesh
    }

    private func setMesh(_ mesh: Mesh) { inOneStep { editor.change { $0.layers[0].mesh = mesh } } }
    private func places(_ mesh: Mesh) -> [Float] { mesh.faces.indices.map { mesh.center(of: $0).x }.sorted() }

    // MARK: Tiles

    @Test func tilesAreAddedBesideTheirOriginal() {
        setMesh(row(3, sheet: editor.activeSheet!.id))
        modeling.select(faces: [0, 1])
        #expect(modeling.canCopy && !modeling.canPaste)
        modeling.copySelection()
        #expect(ClipboardWatch.shared.content == .tiles && modeling.canPaste && project.layers[0].mesh.faces.count == 3)
        inOneStep { modeling.paste() }
        #expect(places(project.layers[0].mesh) == [0.5, 1.5, 2.5, 3.5, 4.5])
        #expect(modeling.selection == ModelSelection(faces: [3, 4]) && modeling.elementKind == .face)
        #expect(lastStep == .paste)
        // They can go anywhere without pulling the others along.
        #expect(project.layers[0].mesh.vertices.count == 8 + 6)
        inOneStep { modeling.paste() }
        #expect(places(project.layers[0].mesh).last == 6.5)
        editor.undo()
        editor.undo()
        #expect(project.layers[0].mesh.faces.count == 3)
    }

    /// In a layer of their own, tiles stay in their place. That is how they get from one layer to another.
    @Test func tilesKeepTheirPlaceInAnotherLayer() {
        setMesh(row(3, sheet: editor.activeSheet!.id))
        modeling.select(faces: [1])
        modeling.copySelection()
        inOneStep { editor.addLayer() }
        inOneStep { modeling.paste() }
        #expect(project.objects.map(\.layers.count) == [1, 1] && places(project.layers[0].mesh) == [1.5] && project.objects[0].layers[0].mesh.faces.count == 3)
    }

    /// Walls that look into opposite directions are no obstacle, so a block stands right beside its copy.
    @Test func blocksStandSideBySide() {
        var mesh = Mesh()
        mesh.addBlocks(at: .zero, count: SIMD3(2, 2, 2), size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
        #expect(mesh.freeWay(for: mesh, by: .right) == SIMD3(2, 0, 0))
        #expect(mesh.freeWay(for: mesh, by: .right / 2) == SIMD3(0.5, 0, 0))
        #expect(Mesh().freeWay(for: mesh, by: .right) == .zero && mesh.freeWay(for: Mesh(), by: .right) == .zero)
        // Whatever was lost to rounding changes nothing.
        var turned = mesh
        let matrix = simd_float4x4(simd_quatf(angle: 0.4, axis: .up)), back = matrix.inverse
        for matrix in [matrix, back] { turned.updateVertices(turned.vertices.indices) { $1.position = matrix.transform(point: $1.position) } }
        #expect(mesh.freeWay(for: turned, by: .right) == SIMD3(2, 0, 0))
    }

    @Test func manyTilesArePastedQuickly() {
        var mesh = Mesh()
        for z in 0..<120 {
            var row = row(120, sheet: editor.activeSheet!.id)
            row.updateVertices(row.vertices.indices) { $1.position.z += Float(z) }
            mesh.append(row)
        }
        let time = ContinuousClock().measure { #expect(mesh.freeWay(for: mesh, by: .right) == SIMD3(120, 0, 0)) }
        #expect(time < .seconds(1), "\(time)")
    }

    @Test func tilesBringTheirSheetToAnotherProject() throws {
        var image = PixelImage(width: 32, height: 32)
        image.recolor(PixelMask(image.bounds)) { x, y, _ in RGBA(r: UInt8(x), g: UInt8(y), b: 90, a: 255) }
        let sheet = Sheet(name: "Mine", image: image, tileSize: 16)
        inOneStep { editor.change { $0.sheets.append(sheet) } }
        setMesh(row(2, sheet: sheet.id))
        modeling.select(faces: [0])
        modeling.copySelection()
        let other = Editor(document: ProjectDocument(project: .starter()))
        other.modeling.paste()
        other.endMoment()
        #expect(other.project.sheets.count == 2 && other.project.layers[0].mesh.faces.count == 1)
        #expect(other.project.sheet(other.project.layers[0].mesh.faces[0].sheet)?.name == "Mine")
        other.undo()
        #expect(other.project.sheets.count == 1)
    }

    @Test func tilesOnlyGoWhereTheyCanStay() throws {
        setMesh(row(1, sheet: editor.activeSheet!.id))
        modeling.select(faces: [0])
        modeling.copySelection()
        let old = project
        inOneStep { editor.change { $0.layers[0].isVisible = false } }
        editor.notice = nil
        inOneStep { modeling.paste() }
        #expect(project.layers[0].mesh.faces.count == 1 && editor.notice.map { String(localized: $0.text) } == "This layer is hidden")
        inOneStep { editor.change { $0 = old } }
        // What is locked stays as it is, and the tiles get a layer beside it.
        inOneStep { editor.change { $0.layers[0].isLocked = true } }
        inOneStep { modeling.paste() }
        #expect(project.objects.count == 2 && project.objects[0].layers[0].mesh.faces.count == 1 && project.layers[0].mesh.faces.count == 1 && !project.layers[0].isLocked)
        inOneStep { editor.change { $0 = old } }
        // A collision has no pictures.
        inOneStep { editor.change { $0.layers[0].collision = Collision() } }
        modeling.select(faces: [0])
        #expect(modeling.editsCollision && !modeling.canCopy && modeling.canDuplicate && !modeling.canPaste)
        inOneStep { modeling.paste() }
        #expect(project.layers[0].mesh.faces.count == 1)
    }

    @Test func edgesAndPointsAreNoThings() {
        setMesh(row(2, sheet: editor.activeSheet!.id))
        modeling.select(faces: [0])
        modeling.elementKind = .point
        #expect(modeling.selection.points.count == 4 && !modeling.canCopy && !modeling.canDuplicate)
        modeling.copySelection()
        #expect(Clipboard.content == nil)
    }

    @Test func onlyTheLastCopyCounts() {
        setMesh(row(2, sheet: editor.activeSheet!.id))
        modeling.select(faces: [0])
        modeling.copySelection()
        #expect(Clipboard.content == .tiles)
        modeling.select(objects: [project.activeObjectID])
        modeling.copySelection()
        #expect(Clipboard.content == .objects)
        modeling.select(faces: [0])
        modeling.copySelection()
        #expect(Clipboard.content == .tiles && !ClipboardWatch.shared.hasPicture)
        UIPasteboard.general.image = UIImage(systemName: "star")
        #expect(Clipboard.content == nil && ClipboardWatch.shared.hasPicture && ClipboardWatch.shared.content == nil)
    }

    // MARK: Levels

    /// Ground with a wall on it that shows something else on one side.
    private func makeLevel(_ editor: Editor) {
        editor.mode = .level
        editor.levels.addLevel()
        let sheet = editor.activeSheet!.id
        editor.levels.change { map in
            let ground = map.number(of: LevelPaint(sheet: sheet, x: 0, y: 0, size: 16)), wall = map.number(of: LevelPaint(sheet: sheet, x: 16, y: 0, size: 16))
            map.update((0..<6).flatMap { x in (0..<6).map { SIMD2(x, $0) } }) { $1.floor = ground }
            map.update([SIMD2(1, 1), SIMD2(1, 2)]) { ($1.solid, $1.side) = (LevelCell.steps(2), wall) }
            map[SIMD2(1, 2), .south, 1] = ground
        }
        editor.endMoment()
        editor.levels.tool = .select
        editor.levels.selection = [SIMD2(1, 1), SIMD2(1, 2)]
    }

    private func cell(_ editor: Editor, _ x: Int, _ z: Int) -> LevelCell { editor.levels.layer!.level![SIMD2(x, z)] }

    @Test func cellsAreAddedBesideTheirOriginal() {
        makeLevel(editor)
        levels.copySelected()
        #expect(ClipboardWatch.shared.content == .cells && levels.canPaste && modeling.pasteNeeds.map { String(localized: $0) } == "Can’t paste level tiles here")
        for x in [2, 3] {
            inOneStep { levels.paste() }
            #expect(cell(editor, x, 1).height == 2 && cell(editor, x, 2).height == 2 && cell(editor, x + 1, 1).height == 0)
            #expect(levels.selection == [SIMD2(x, 1), SIMD2(x, 2)])
            let map = levels.layer!.level!
            #expect(map.paint(map[SIMD2(x, 2), .south, 1]) == map.paint(cell(editor, 0, 0).floor))
        }
        #expect(lastStep == .paste)
        inOneStep { levels.raiseSelection(by: 1) }
        #expect(lastStep.map { String(localized: $0.title) } == "Height")
        inOneStep { levels.turnSelection() }
        #expect(lastStep == .turn)
        editor.undo()
        editor.undo()
        // They float, so that the ground comes back where they go away.
        let ground = cell(editor, 0, 0)
        inOneStep { levels.duplicateSelection() }
        editor.undo()
        editor.undo()
        editor.undo()
        #expect(cell(editor, 2, 1) == ground && cell(editor, 3, 2) == ground && cell(editor, 1, 1).height == 2)
        // Without the original, the copy takes its place.
        levels.selection = [SIMD2(1, 1), SIMD2(1, 2)]
        inOneStep { levels.deleteSelection() }
        inOneStep { levels.paste() }
        #expect(cell(editor, 1, 1).height == 2 && cell(editor, 1, 2).height == 2 && cell(editor, 2, 1).height == 0)
    }

    /// The first cells of a level bring their grid along and are in the middle, where people look.
    @Test func cellsMakeALevelInAnotherProject() throws {
        makeLevel(editor)
        inOneStep { levels.change { $0.step = 8 } }
        levels.selection = [SIMD2(1, 1), SIMD2(1, 2), SIMD2(5, 5)]
        levels.copySelected()
        var image = PixelImage(width: 32, height: 32)
        image.recolor(PixelMask(image.bounds)) { x, y, _ in RGBA(r: UInt8(x), g: 9, b: UInt8(y), a: 255) }
        let other = Editor(document: ProjectDocument(project: .starter(Sheet(name: "Other", image: image, tileSize: 32))))
        other.mode = .level
        #expect(other.levels.layer == nil && other.levels.canPaste)
        other.levels.paste()
        other.endMoment()
        let map = try #require(other.levels.layer?.level)
        #expect(map.cell == 16 && map.step == 8 && other.project.sheets.count == 2)
        #expect(other.levels.selection == [SIMD2(-2, -2), SIMD2(-2, -1), SIMD2(2, 2)])
        #expect(map[SIMD2(-2, -2)].height == 2 && map[SIMD2(2, 2)].exists && map[SIMD2(2, 2)].height == 0)
        #expect(map.paints.allSatisfy { other.project.sheet($0.sheet) != nil })
        #expect(other.project.layers[0].mesh.faces.isEmpty == false)
        other.undo()
        #expect(other.levels.layer == nil && other.project.sheets.count == 1)
    }

    /// Only the copied cells and the sheets they need are on the clipboard.
    @Test func aFewCellsAreNoWholeLevel() throws {
        makeLevel(editor)
        let unused = Sheet(name: "Unused", image: PixelImage(width: 16, height: 16, fill: .black), tileSize: 16)
        inOneStep { editor.change { $0.sheets.append(unused) } }
        levels.selection = [SIMD2(1, 2)]
        levels.copySelected()
        let copied = try #require(Clipboard.take(.cells)), map = try #require(copied.layers.first?.level)
        var count = 0
        map.forEachCell { _, _ in count += 1 }
        #expect(count == 1 && map.paints.count == 2 && copied.sheets.count == 1 && copied.objects.count == 1)
        #expect(copied.layers[0].mesh.faces.count < 10)
    }

    @Test func modelsAreCopiedInLevelsToo() throws {
        makeLevel(editor)
        var tree = ModelLayer(name: "Tree")
        tree.mesh = row(1, sheet: editor.activeSheet!.id)
        inOneStep { editor.change { $0.add(SceneObject(name: "Tree", layers: [tree])) } }
        _ = levels.take([project.objects[1].id])
        #expect(levels.held == project.objects[1].id && levels.canCopy)
        levels.copySelected()
        #expect(ClipboardWatch.shared.content == .objects)
        inOneStep { levels.paste() }
        #expect(project.objects.count == 3 && levels.held == project.objects[2].id)
    }

    // MARK: Pixels

    /// A sheet of 64 by 64 pixels with one drawn block of 4 by 4.
    private func makeSheet() {
        var image = PixelImage(width: 64, height: 64)
        image.recolor(PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4))) { x, y, _ in RGBA(r: UInt8(x * 20), g: UInt8(y * 20), b: 200, a: 255) }
        inOneStep { editor.change { $0.sheets = [Sheet(name: "Sketch", image: image, tileSize: 16)] } }
        editor.mode = .pixel
        pixels.tool = .select
    }

    private var image: PixelImage { project.sheets[0].layers[0].image }
    private func select(_ x: Int, _ y: Int, _ width: Int, _ height: Int) { pixels.selection = PixelMask(PixelRect(x: x, y: y, width: width, height: height)) }

    @Test func pixelsAreDuplicatedBesideTheirOriginal() {
        makeSheet()
        select(2, 2, 4, 4)
        inOneStep { pixels.duplicateSelection() }
        #expect(image[2, 2] == image[6, 2] && image[5, 5] == image[9, 5] && image[10, 2].a == 0)
        #expect(pixels.selection?.bounds == PixelRect(x: 6, y: 2, width: 4, height: 4))
        #expect(lastStep == .duplicate)
        // The copy goes on alone and leaves nothing behind.
        inOneStep { pixels.moveSelection(x: 10, y: 0) }
        #expect(image[6, 2].a == 0 && image[2, 2].a == 255 && image[16, 2] == image[2, 2])
        editor.undo()
        editor.undo()
        #expect(image[6, 2].a == 0)
    }

    @Test func copiesOfPixelsStayInside() {
        makeSheet()
        func copy(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> PixelRect? {
            select(x, y, width, height)
            inOneStep { pixels.duplicateSelection() }
            return pixels.selection?.bounds
        }
        #expect(copy(58, 2, 6, 4) == PixelRect(x: 52, y: 2, width: 6, height: 4))
        #expect(copy(0, 0, 64, 16) == PixelRect(x: 0, y: 16, width: 64, height: 16))
        #expect(copy(0, 48, 64, 16) == PixelRect(x: 0, y: 32, width: 64, height: 16))
        // As far as there is room when it is not enough for a whole one.
        #expect(copy(10, 0, 40, 60) == PixelRect(x: 24, y: 0, width: 40, height: 60))
        select(0, 0, 64, 64)
        #expect(!pixels.canDuplicate)
        // A tile in focus has its own borders.
        pixels.focus(on: PixelPoint(x: 0, y: 0))
        #expect(copy(12, 2, 4, 4) == PixelRect(x: 8, y: 2, width: 4, height: 4))
        select(0, 0, 16, 16)
        #expect(!pixels.canDuplicate)
        let old = image.pixels
        inOneStep { pixels.duplicateSelection() }
        #expect(image.pixels == old)
    }

    @Test func duplicatesShineLikeTheirOriginal() {
        makeSheet()
        inOneStep {
            editor.change { project in
                project.sheets[0].updateGlow { $0.recolor(PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4))) { _, _, _ in RGBA(r: 255, g: 255, b: 255, a: 255) } }
            }
        }
        select(2, 2, 4, 4)
        inOneStep { pixels.duplicateSelection() }
        let sheet = project.sheets[0]
        #expect(sheet.glow(at: PixelPoint(x: 3, y: 3)) == 255 && sheet.glow(at: PixelPoint(x: 7, y: 3)) == 255 && sheet.glow(at: PixelPoint(x: 11, y: 3)) == 0)
        inOneStep { pixels.moveSelection(x: 10, y: 0) }
        #expect(project.sheets[0].glow(at: PixelPoint(x: 7, y: 3)) == 0 && project.sheets[0].glow(at: PixelPoint(x: 3, y: 3)) == 255)
    }

    /// Every one of them is a step with the name of its button.
    @Test func changesOfPixelsHaveTheirName() {
        makeSheet()
        select(2, 2, 4, 4)
        let steps: [(StepName, () -> Void)] = [
            (.flip, { pixels.flipSelection(horizontally: true) }), (.turn, { pixels.turnSelection() }), (.move, { pixels.moveSelection(x: 1, y: 0) }),
            (.scale, { pixels.scaleSelection(by: 2) }), (.duplicate, { pixels.duplicateSelection() }), (.delete, { pixels.deleteSelection() })
        ]
        for (name, action) in steps {
            inOneStep(action)
            #expect(lastStep == name)
        }
        select(2, 2, 4, 4)
        pixels.copySelection()
        select(30, 30, 4, 4)
        inOneStep { pixels.paste() }
        #expect(lastStep == .paste)
    }
}
