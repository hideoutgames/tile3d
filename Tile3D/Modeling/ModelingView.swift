import SwiftUI

/// Tools and panels of Modeling mode.
struct ModelingView: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    init(editor: Editor) {
        self.editor = editor
        modeling = editor.modeling
    }

    private var showsTiles: Bool { modeling.tool.usesBrush || modeling.editsTexture }

    var body: some View {
        ZStack {
            PlaneHandle(editor: editor, modeling: modeling)

            ToolPalette(
                groups: ModelTool.groups.map { $0.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) } },
                selection: $modeling.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if showsTiles {
                TilePanel(editor: editor, modeling: modeling)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            ModelBar(editor: editor, modeling: modeling)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: modeling.tool)
        .animation(.snappy(duration: 0.25), value: showsTiles)
    }
}
