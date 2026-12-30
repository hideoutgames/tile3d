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
            if tool.isShape, modeling.tool.isShape { modeling.showsShapes = true } else { modeling.tool = tool }
        }
    }

    private var showsTiles: Bool { modeling.showsTiles }
    /// How tall the sheet may get. It leaves enough room for the list of the scene below it, and for the titles of the other panels.
    private var sheetHeight: CGFloat {
        Self.sheetHeight(in: size.height - editor.panelInset, hasScene: settings.showsLayers, others: [settings.showsLibrary, settings.showsHistory].count(where: \.self), hasRecent: modeling.showsRecentTiles)
    }

    nonisolated static func sheetHeight(in height: CGFloat, hasScene: Bool, others: Int, hasRecent: Bool) -> CGFloat {
        guard hasScene || others > 0 else { return max(height * 0.5, 160) }
        let below = (hasScene ? SidePanels.leastLayers + PanelLayout.gap : 0) + CGFloat(others) * (PanelLayout.title + PanelLayout.gap)
        // What is above and below the sheet in its own panel, and what is below all panels. On a small iPad with several panels, four rows are left.
        return max(min(height * 0.5, height - 272 - (hasRecent ? 41 : 0) - below), others > 0 ? 130 : 160)
    }

    /// How far the tools move up, so that the bar does not cover the last one in a small window.
    private var toolLift: CGFloat { Self.toolLift(tools: toolHeight, in: size, barHeight: modeling.barHeight) }

    /// The bar gets a second row there as soon as something is selected. Room for it is left from the start, so that the tools never jump.
    nonisolated static func toolLift(tools: CGFloat, in size: CGSize, barHeight: CGFloat) -> CGFloat {
        guard size.width < 600 else { return 0 }
        let bar = max(barHeight, 2 * 50 + SteadyBar.spacing), overlap = (size.height + tools) / 2 - (size.height - bar - SteadyBar.spacing)
        return max(min(overlap, (size.height - tools) / 2), 0)
    }

    /// Where the handles stand in their corner. Nil when they have to be in the bar instead.
    private var handlePlace: HandleBar.Place? { HandleBar.place(in: size, tools: toolHeight, barHeight: modeling.barHeight) }

    /// For a connected keyboard. The menu bar has the ones that work in several modes.
    private var shortcuts: some View {
        Group {
            Button("Copy") { modeling.copySelection() }.keyboardShortcut("c").disabled(!modeling.canCopy)
            Button("Paste") { modeling.paste() }.keyboardShortcut("v")
            Button("Select All") { modeling.selectAll() }.keyboardShortcut("a")
            // The same keys as in most game engines.
            ForEach(Array(zip(TransformGizmo.Mode.allCases, "qwer")), id: \.0) { mode, key in
                Button("Handles") { modeling.handleMode = mode }.keyboardShortcut(KeyEquivalent(key), modifiers: []).disabled(!modeling.canChooseHandles)
            }
        }
        .disabled(editor.isTyping)
        .opacity(0)
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            ToolPalette(
                groups: ModelTool.groups(shape: modeling.tool.isShape ? modeling.tool : modeling.nextShape).map { $0.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) } },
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

            if modeling.numbers != nil, let handlePlace {
                HandleBar(modeling: modeling)
                    .coversCanvas()
                    .padding(.bottom, handlePlace.lift)
                    .makesWay(in: editor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity.combined(with: .scale(0.9, anchor: .bottomLeading)))
            }

            ModelBar(editor: editor, modeling: modeling, handles: handlePlace)
                .makesWay(in: editor)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .background { shortcuts }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .animation(.snappy(duration: 0.25), value: modeling.tool)
        .animation(.snappy(duration: 0.25), value: showsTiles)
        .animation(.snappy(duration: 0.25), value: modeling.canChooseHandles)
        .animation(.snappy(duration: 0.25), value: modeling.numbers != nil)
        .animation(.snappy(duration: 0.25), value: handlePlace)
    }
}
