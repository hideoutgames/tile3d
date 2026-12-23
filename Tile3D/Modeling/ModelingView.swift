import SwiftUI

/// Tools and panels of Modeling mode.
struct ModelingView: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    @State private var size = CGSize(width: 1000, height: 800)
    @State private var toolHeight: CGFloat = 0
    private let settings = CanvasSettings.shared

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

    private var showsTiles: Bool { modeling.showsTiles }
    /// How tall the sheet may get. It leaves enough room for the scene panel below it, which would cover the model otherwise.
    private var sheetHeight: CGFloat {
        let height = size.height - editor.panelInset, half = height * 0.5
        guard settings.showsLayers else { return max(half, 160) }
        return max(min(half, height - 424), 160)
    }

    /// How far the tools move up, so that the bar does not cover the last one in a small window.
    private var toolLift: CGFloat { Self.toolLift(tools: toolHeight, in: size, barHeight: modeling.barHeight) }

    /// The bar gets a second row there as soon as something is selected. Room for it is left from the start, so that the tools never jump.
    nonisolated static func toolLift(tools: CGFloat, in size: CGSize, barHeight: CGFloat) -> CGFloat {
        guard size.width < 600 else { return 0 }
        let bar = max(barHeight, 2 * 50 + SteadyBar.spacing), overlap = (size.height + tools) / 2 - (size.height - bar - SteadyBar.spacing)
        return max(min(overlap, (size.height - tools) / 2), 0)
    }

    /// For a connected keyboard. The menu bar has the ones that work in several modes.
    private var shortcuts: some View {
        Group {
            Button("Copy") { modeling.copyWhole() }.keyboardShortcut("c").disabled(!modeling.selectsObjects)
            Button("Paste") { modeling.paste() }.keyboardShortcut("v")
            Button("Select All") { modeling.selectAll() }.keyboardShortcut("a")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            ToolPalette(
                groups: ModelTool.groups(shape: modeling.shape).map { $0.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) } },
                selection: tool, latest: $modeling.latestTools)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { toolHeight = $0 }
                .offset(y: -toolLift)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if showsTiles {
                TilePanel(editor: editor, modeling: modeling, maxHeight: sheetHeight)
                    .padding(.top, editor.panelInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            ModelBar(editor: editor, modeling: modeling)
                .makesWay(for: editor.references)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .background { shortcuts }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in modeling.canPaste = editor.canPasteObjects || editor.canPasteLayers }
        // Something may have been copied in another window or app.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in modeling.canPaste = editor.canPasteObjects || editor.canPasteLayers }
        .onAppear { modeling.canPaste = editor.canPasteObjects || editor.canPasteLayers }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .animation(.snappy(duration: 0.25), value: modeling.tool)
        .animation(.snappy(duration: 0.25), value: showsTiles)
    }
}
