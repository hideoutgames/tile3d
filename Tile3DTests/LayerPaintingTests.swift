import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Whole layers and parts get another tile or color at once.
@MainActor struct LayerPaintingTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Boxes next to each other, each of them a layer of its own.
    private func editor(_ count: Int = 2, partsInFirst: Int = 1) -> Editor {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        func box(_ x: Float) -> Mesh {
            var mesh = Mesh()
            mesh.addBlocks(at: SIMD3(x, 0, 0), count: .one, size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
            return mesh
        }
        project.layers[0].mesh = box(0)
        for part in 1..<partsInFirst + 1 where part > 1 { project.layers[0].mesh.append(box(-Float(part) * 2)) }
        for number in 1..<max(count, 1) { project.add(SceneObject(name: "Box \(number)", layers: [ModelLayer(name: "Box \(number)", mesh: box(Float(number) * 3))])) }
        return Editor(document: ProjectDocument(project: project))
    }

    private func areas(_ editor: Editor, _ object: Int) -> Set<SIMD4<Float>> {
        Set(editor.project.objects[object].layers.flatMap(\.mesh.faces).map { SIMD4(lowHalf: $0.uvBounds.min, highHalf: $0.uvBounds.max) })
    }

    @Test func aTapOnATileGivesItToEverything() {
        let editor = editor(3), modeling = editor.modeling!, ids = editor.project.objects.map(\.id)
        modeling.select(objects: [ids[0], ids[1]])
        // Selecting something never opens a panel by itself.
        #expect(!modeling.showsTiles && !modeling.editsTexture && modeling.paintNeeds == nil)
        modeling.togglePainting()
        #expect(modeling.showsTiles && modeling.editsTexture && modeling.textureArea == TextureArea(min: .zero, max: SIMD2(16, 16)) && modeling.textureOutlines.count == 1)
        modeling.brush.area = PixelRect(x: 3, y: 2, width: 1, height: 1)
        editor.inOneStep { modeling.paintSelection() }
        let red = SIMD4<Float>(48, 32, 64, 48)
        #expect(areas(editor, 0) == [red] && areas(editor, 1) == [red] && areas(editor, 2) != [red])
        // It is one step, and the same things are still selected.
        #expect(editor.document.history.past.count == 1 && modeling.selection.objects == [ids[0], ids[1]] && modeling.textureArea?.min == SIMD2(48, 32))
        editor.undo()
        #expect(areas(editor, 0) == [SIMD4(0, 0, 16, 16)] && areas(editor, 1) == areas(editor, 2) && modeling.editsTexture)
        // Without a selection there is nothing to paint, and the next one does not open the tiles again.
        modeling.clearSelection()
        #expect(!modeling.showsTiles && !modeling.paintsWhole)
        modeling.select(objects: [ids[2]])
        #expect(!modeling.showsTiles)
    }

    /// Everything can move to another part of the sheet together, where the same picture has other colors.
    @Test func allColorsMoveTogether() {
        let editor = editor(2), modeling = editor.modeling!, ids = editor.project.objects.map(\.id)
        editor.change { project in
            for object in 0..<2 { project.objects[object].layers[0].mesh.updateFaces { index, face in if index % 2 == object { for corner in 0..<4 { face.setUV(face.uv(at: corner) + SIMD2(16, 0), at: corner) } } } }
        }
        editor.endMoment()
        modeling.select(objects: Set(ids))
        modeling.togglePainting()
        let area = modeling.textureArea!
        #expect(area == TextureArea(min: .zero, max: SIMD2(32, 16)) && modeling.textureOutlines.count == 2 && modeling.texturedTiles.count == 2)
        editor.inOneStep {
            modeling.beginTextureDrag()
            modeling.dragTexture(from: area, to: TextureArea(min: SIMD2(0, 7), max: SIMD2(32, 23)))
            modeling.dragTexture(from: area, to: TextureArea(min: SIMD2(32, 16), max: SIMD2(64, 32)))
            modeling.endTextureDrag()
        }
        let moved: Set<SIMD4<Float>> = [SIMD4(32, 16, 48, 32), SIMD4(48, 16, 64, 32)]
        #expect(areas(editor, 0) == moved && areas(editor, 1) == moved)
        editor.undo()
        #expect(modeling.textureArea == area)
        // Turning goes through all of them as well.
        let before = editor.project.objects.map { $0.layers[0].mesh.faces.map(\.uv) }
        editor.inOneStep { modeling.turnTexture() }
        #expect(zip(before, editor.project.objects).allSatisfy { old, object in zip(old, object.layers[0].mesh.faces).allSatisfy { $0 != $1.uv } })
        editor.inOneStep { modeling.unfoldTexture() }
        // They were turned, so the paper boxes lie on their side.
        #expect(editor.project.objects.map { $0.layers[0].mesh.textureArea(of: 0..<6)!.size } == [SIMD2(48, 64), SIMD2(48, 64)])
    }

    /// The sheet that most of it shows is there right away, and a tile of another sheet can go on everything.
    @Test func theRightSheetIsShown() {
        let editor = editor(2), modeling = editor.modeling!, ids = editor.project.objects.map(\.id), old = editor.project.sheets[0].id
        let other = Sheet(name: "Other", image: PixelImage(width: 32, height: 32, fill: .white), tileSize: 16)
        editor.add(other)
        editor.endMoment()
        modeling.select(objects: [ids[1]])
        #expect(editor.activeSheet?.id == other.id)
        modeling.togglePainting()
        #expect(editor.activeSheet?.id == old && modeling.textureArea != nil)
        editor.showSheet(other.id)
        #expect(modeling.textureArea == nil && modeling.editsTexture)
        modeling.brush.area = PixelRect(x: 1, y: 1, width: 1, height: 1)
        editor.inOneStep { modeling.paintSelection() }
        #expect(editor.project.objects[1].layers[0].mesh.faces.allSatisfy { $0.sheet == other.id } && editor.project.objects[0].layers[0].mesh.faces.allSatisfy { $0.sheet == old })
    }

    @Test func partsAndLinkedCopiesArePaintedToo() {
        let editor = editor(1, partsInFirst: 2), modeling = editor.modeling!, layer = editor.project.layers[0].id
        modeling.select(parts: Set(0..<6), of: layer)
        #expect(modeling.takesParts && !modeling.showsTiles && modeling.paintNeeds == nil)
        modeling.togglePainting()
        modeling.brush.area = PixelRect(x: 1, y: 0, width: 1, height: 1)
        editor.inOneStep { modeling.paintSelection() }
        #expect(modeling.editsTexture && areas(editor, 0) == [SIMD4(0, 0, 16, 16), SIMD4(16, 0, 32, 16)])
        modeling.select(objects: [editor.project.objects[0].id])
        editor.inOneStep { modeling.duplicateSelection() }
        modeling.brush.area = PixelRect(x: 2, y: 0, width: 1, height: 1)
        if !modeling.paintsWhole { modeling.togglePainting() }
        editor.inOneStep { modeling.paintSelection() }
        #expect(editor.project.objects.count == 2 && areas(editor, 0) == [SIMD4(32, 0, 48, 16)] && areas(editor, 1) == areas(editor, 0))
    }

    /// What cannot be changed says why, and in a mixed selection it is only left out.
    @Test func lockedLayersKeepTheirColors() {
        let editor = editor(2), modeling = editor.modeling!, ids = editor.project.objects.map(\.id)
        modeling.select(objects: Set(ids))
        editor.setLocked(true, ModelSelection(objects: [ids[0]]))
        editor.endMoment()
        #expect(modeling.paintNeeds == nil)
        modeling.togglePainting()
        modeling.brush.area = PixelRect(x: 1, y: 0, width: 1, height: 1)
        editor.inOneStep { modeling.paintSelection() }
        #expect(areas(editor, 0) == [SIMD4(0, 0, 16, 16)] && areas(editor, 1) == [SIMD4(16, 0, 32, 16)])
        modeling.select(objects: [ids[0]])
        #expect(modeling.paintNeeds.map { String(localized: $0) } == "This layer is locked" && !modeling.editsTexture)
        // Hidden tiles stay as they are.
        editor.setLocked(false, ModelSelection(objects: [ids[0]]))
        editor.endMoment()
        #expect(modeling.paintNeeds == nil)
    }

    /// With thousands of tiles in hand, the panel still opens at once.
    @Test func largeSelectionsAreQuick() {
        let editor = editor(2), modeling = editor.modeling!, sheet = editor.project.sheets[0].id
        editor.change { project in
            var mesh = Mesh()
            mesh.addBlocks(at: .zero, count: SIMD3(60, 20, 60), size: 1, uv: { side, cell in Self.uv.map { $0 + SIMD2(Float((cell.x + side.axis) % 8), Float(cell.y % 8)) * 16 } }, sheet: sheet)
            project.objects[0].layers[0].mesh = mesh
        }
        editor.endMoment()
        modeling.select(objects: [editor.project.objects[0].id])
        modeling.togglePainting()
        let time = ContinuousClock().measure { for _ in 0..<5 { _ = (modeling.textureArea, modeling.textureOutlines, modeling.textureTiles) } } / 5
        #expect(modeling.textureOutlines.count == 64 && time < .milliseconds(60), "\(time)")
    }
}
