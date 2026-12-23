import SwiftUI
import Testing
@testable import Tile3D

/// The bar at the bottom gets its longest when everything is selected, and it still has to fit on the smallest iPad.
@MainActor struct BarWidthTests {
    /// An iPad mini that is held upright, without the margins.
    private static let room = 744 - 2 * Metrics.margin

    private func width(_ editor: Editor) -> CGFloat {
        UIHostingController(rootView: ModelBar(editor: editor, modeling: editor.modeling)).sizeThatFits(in: CGSize(width: 1, height: 100)).width
    }

    @Test func selectionsFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!
        modeling.tool = .select
        for isCollision in [false, true] {
            if isCollision { editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) } }
            for kind in ElementKind.allCases {
                modeling.elementKind = kind
                modeling.selectAll()
                #expect(!modeling.selection.isEmpty && width(editor) <= Self.room, "\(kind), collision: \(isCollision), \(width(editor))")
            }
        }
    }

    @Test func toolsFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!
        for tool in ModelTool.groups(shape: modeling.shape).flatMap(\.self) + ModelTool.shapes {
            modeling.tool = tool
            #expect(width(editor) <= Self.room, "\(tool), \(width(editor))")
        }
    }
}
