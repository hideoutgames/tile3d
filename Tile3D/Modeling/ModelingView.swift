import SwiftUI

/// Tools and panels of Modeling mode.
struct ModelingView: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    @State private var height: CGFloat = 800

    init(editor: Editor) {
        self.editor = editor
        modeling = editor.modeling
    }

    /// Choosing shapes once more opens their gallery.
    private var tool: Binding<ModelTool> {
        Binding { modeling.tool } set: { tool in
            if tool == modeling.tool, tool.isShape { modeling.showsShapes = true } else { modeling.tool = tool }
        }
    }

    private var showsTiles: Bool { modeling.tool.usesBrush || modeling.editsTexture }

    var body: some View {
        ZStack {
            ToolPalette(
                groups: ModelTool.groups(shape: modeling.shape).map { $0.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) } },
                selection: tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if showsTiles {
                TilePanel(editor: editor, modeling: modeling, maxHeight: max(height * 0.5, 160))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            ModelBar(editor: editor, modeling: modeling)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(.snappy(duration: 0.25), value: modeling.tool)
        .animation(.snappy(duration: 0.25), value: showsTiles)
    }
}
