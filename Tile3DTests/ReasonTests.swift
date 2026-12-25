import Foundation
import SwiftUI
import Testing
@testable import Tile3D

/// Buttons that cannot be used say why.
@MainActor struct ReasonTests {
    private let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))

    private func text(_ reason: LocalizedStringResource?) -> String? { reason.map { String(localized: $0) } }

    @Test func pastingTellsWhatIsMissing() throws {
        UIPasteboard.general.items = []
        #expect(text(editor.modeling.pasteNeeds) == "Copy something first" && text(editor.levels.pasteNeeds) == "Copy something first")
        editor.modeling.select(faces: [0])
        editor.modeling.copySelection()
        #expect(editor.modeling.pasteNeeds == nil && text(editor.levels.pasteNeeds) == "Can’t paste model tiles here")
        editor.addCollision(nil, to: editor.project.activeObjectID)
        editor.activeLayerID = editor.project.layers.first(where: \.isCollision)?.id
        #expect(editor.modeling.editsCollision && text(editor.modeling.pasteNeeds) == "Can’t paste tiles into a collision")
        editor.modeling.select(objects: [editor.project.activeObjectID])
        editor.modeling.copySelection()
        #expect(editor.modeling.pasteNeeds == nil && editor.levels.pasteNeeds == nil)
        UIPasteboard.general.items = []
    }

    @Test func isolatingNeedsSomethingToHide() {
        editor.modeling.elementKind = .face
        editor.modeling.selectAll()
        #expect(text(editor.isolation.needs) == "Everything selected")
        editor.modeling.select(faces: [0])
        #expect(editor.isolation.needs == nil)
        editor.isolation.toggle()
        // Whoever has begun can always come back.
        editor.modeling.selectAll()
        #expect(editor.isolation.isOn && editor.isolation.needs == nil)
    }

    /// What is hidden is still there, so nobody should read that the scene is empty.
    @Test func exportsTellWhatIsMissing() throws {
        var project = Project.starter().withFirstCube()
        project.sheets.append(Sheet(name: "Second", image: PixelImage(width: 16, height: 16), tileSize: 16))
        let editor = Editor(document: ProjectDocument(project: project)), export = try #require(editor.export), object = project.activeObjectID
        #expect(export.needs == nil)
        editor.updateObject(object) { $0.isVisible = false }
        #expect(text(export.needs) == "Everything is hidden")
        editor.updateObject(object) { ($0.isVisible, $0.layers[0].isVisible) = (true, false) }
        #expect(text(export.needs) == "Everything is hidden")
        editor.updateObject(object) { ($0.layers[0].isVisible, $0.layers[0].mesh) = (true, Mesh()) }
        #expect(text(export.needs) == "The scene is empty")
        // Sheets have nothing to do with the scene.
        export.kind = .sheets
        #expect(export.needs == nil)
        project.sheets.forEach(export.toggle)
        #expect(text(export.needs) == "No sheet selected")
    }

    /// Each of these can be changed in another way, so the reason must be the right one.
    @Test func layersTellWhyTheyCannotBeChanged() throws {
        func object(_ change: (inout Project) -> Void) -> SceneObject {
            var project = editor.project
            change(&project)
            return project.activeObject
        }
        #expect(object { _ in }.editNeeds == nil && object { _ in }.layers[0].editNeeds == nil)
        let locked = object { $0.layers[0].isLocked = true }, hidden = object { $0.layers[0].isVisible = false }, empty = object { $0.layers[0].mesh = Mesh() }
        #expect(text(locked.editNeeds) == "This object is locked" && text(locked.layers[0].editNeeds) == "This layer is locked")
        #expect(text(hidden.editNeeds) == "This object is hidden" && text(hidden.layers[0].editNeeds) == "This layer is hidden")
        #expect(text(empty.editNeeds) == "This object is empty")
        let level = object { $0.layers[0].level = LevelMap() }
        #expect(text(level.editNeeds) == "Not available for levels" && text(level.layers[0].editNeeds) == "Not available for levels")
        // One layer that can be changed is enough.
        let mixed = object { project in
            var second = project.layers[0]
            (second.id, second.isLocked) = (UUID(), true)
            project.layers.append(second)
        }
        #expect(mixed.layers.count == 2 && mixed.editNeeds == nil)
    }

    @Test func reasonsBecomeNotes() {
        Explanation(editor: editor)("Copy something first")
        #expect(text(editor.notice?.text) == "Copy something first" && editor.notice?.symbol == "info.circle" && UIImage(systemName: "info.circle") != nil)
        #expect(Explanation(editor: editor) == Explanation(editor: editor) && Explanation() != Explanation(editor: editor))
        Explanation()("Nobody is there")
    }

    /// A tap on something grey does nothing but tell why, and everything else works as before.
    @Test func greyButtonsHaveTheSameSize() {
        func size(_ reason: LocalizedStringResource?) -> CGSize {
            UIHostingController(rootView: BarButton(title: "Paste", symbol: "doc.on.clipboard") {}.needs(reason)).sizeThatFits(in: CGSize(width: 500, height: 500))
        }
        #expect(size(nil) == size("Copy something first") && size(nil).width > 30)
    }
}
