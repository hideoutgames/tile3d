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
        #expect(text(editor.modeling.pasteNeeds) == "Copy Something First" && text(editor.levels.pasteNeeds) == "Copy Something First")
        editor.modeling.select(faces: [0])
        editor.modeling.copySelection()
        #expect(editor.modeling.pasteNeeds == nil && text(editor.levels.pasteNeeds) == "Only Fits into a Model")
        editor.addCollision(nil, to: editor.project.activeObjectID)
        editor.activeLayerID = editor.project.layers.first(where: \.isCollision)?.id
        #expect(editor.modeling.editsCollision && text(editor.modeling.pasteNeeds) == "Collisions Have No Tiles")
        editor.modeling.select(objects: [editor.project.activeObjectID])
        editor.modeling.copySelection()
        #expect(editor.modeling.pasteNeeds == nil && editor.levels.pasteNeeds == nil)
        UIPasteboard.general.items = []
    }

    @Test func isolatingNeedsSomethingToHide() {
        editor.modeling.elementKind = .face
        editor.modeling.selectAll()
        #expect(text(editor.isolation.needs) == "There Is Nothing Else to Hide")
        editor.modeling.select(faces: [0])
        #expect(editor.isolation.needs == nil)
        editor.isolation.toggle()
        // Whoever has begun can always come back.
        editor.modeling.selectAll()
        #expect(editor.isolation.isOn && editor.isolation.needs == nil)
    }

    @Test func reasonsBecomeNotes() {
        Explanation(editor: editor)("Copy Something First")
        #expect(text(editor.notice?.text) == "Copy Something First" && editor.notice?.symbol == "info.circle" && UIImage(systemName: "info.circle") != nil)
        #expect(Explanation(editor: editor) == Explanation(editor: editor) && Explanation() != Explanation(editor: editor))
        Explanation()("Nobody is there")
    }

    /// A tap on something grey does nothing but tell why, and everything else works as before.
    @Test func greyButtonsHaveTheSameSize() {
        func size(_ reason: LocalizedStringResource?) -> CGSize {
            UIHostingController(rootView: BarButton(title: "Paste", symbol: "doc.on.clipboard") {}.needs(reason)).sizeThatFits(in: CGSize(width: 500, height: 500))
        }
        #expect(size(nil) == size("Copy Something First") && size(nil).width > 30)
    }
}
