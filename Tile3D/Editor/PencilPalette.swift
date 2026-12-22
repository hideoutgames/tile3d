import SwiftUI

/// A tool that the palette of the current mode offers, without its type.
struct QuickTool: Identifiable {
    let id: AnyHashable
    let title: LocalizedStringResource
    let symbol: String
    let isSelected: Bool
    let select: () -> Void
}

/// Lets a tool palette tell the editor what it holds.
struct QuickTools: PreferenceKey {
    struct Value: Equatable {
        var tools: [QuickTool] = []

        static func == (a: Value, b: Value) -> Bool {
            a.tools.map(\.id) == b.tools.map(\.id) && a.tools.map(\.isSelected) == b.tools.map(\.isSelected)
        }
    }

    static let defaultValue = Value()

    static func reduce(value: inout Value, nextValue: () -> Value) { value.tools += nextValue().tools }
}

extension View {
    /// Shows the tools of the current mode at the tip of an Apple Pencil that is squeezed.
    func pencilPalette(editor: Editor) -> some View { modifier(PencilPaletteModifier(editor: editor)) }
}

private struct PencilPaletteModifier: ViewModifier {
    let editor: Editor
    @State private var tools: [QuickTool] = []
    @State private var place: CGPoint?
    @Environment(\.preferredPencilSqueezeAction) private var preferred

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(QuickTools.self) { value in MainActor.assumeIsolated { tools = value.tools } }
            .overlay {
                GeometryReader { proxy in
                    if let place {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { close() }
                            .accessibilityHidden(true)
                        PencilPalette(editor: editor, tools: tools, close: close)
                            .fixedSize()
                            .modifier(KeptInside(place: place, size: proxy.size))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            .onPencilSqueeze { phase in
                guard case .ended(let value) = phase, preferred != .ignore, preferred != .runSystemShortcut else { return }
                switch preferred {
                case .switchEraser, .switchPrevious: editor.switchEraser()
                default: withAnimation(.snappy(duration: 0.22)) { place = place == nil ? value.hoverPose?.location ?? editor.lastTouch : nil }
                }
            }
            .onChange(of: editor.mode) { place = nil }
    }

    private func close() { withAnimation(.snappy(duration: 0.18)) { place = nil } }
}

/// Puts a view above a point without letting it leave the screen.
private struct KeptInside: ViewModifier {
    let place: CGPoint
    let size: CGSize
    @State private var own = CGSize.zero

    func body(content: Content) -> some View {
        let x = min(max(place.x, own.width / 2 + Metrics.margin), size.width - own.width / 2 - Metrics.margin)
        let above = place.y - own.height / 2 - 34
        let y = above - own.height / 2 > Metrics.margin ? above : place.y + own.height / 2 + 34
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { own = $0 }
            .position(x: x, y: y)
    }
}

private struct PencilPalette: View {
    let editor: Editor
    let tools: [QuickTool]
    let close: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: "Undo", symbol: "arrow.uturn.backward") { editor.undo() }.disabled(!editor.canUndo)
            BarButton(title: "Redo", symbol: "arrow.uturn.forward") { editor.redo() }.disabled(!editor.canRedo)
            if !tools.isEmpty { Divider().frame(height: 24).padding(.horizontal, 6) }
            ForEach(tools) { tool in
                BarButton(title: tool.title, symbol: tool.symbol, isOn: tool.isSelected) {
                    tool.select()
                    close()
                }
            }
        }
        .glassBar()
    }
}
