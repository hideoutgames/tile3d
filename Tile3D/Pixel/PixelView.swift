import SwiftUI

/// Tools and panels of Pixel mode.
struct PixelView: View {
    let editor: Editor
    @Bindable var pixels: PixelController
    @State private var isNarrow = false

    init(editor: Editor) {
        self.editor = editor
        pixels = editor.pixels
    }

    private var groups: [[ToolItem<PixelTool>]] {
        PixelTool.groups.compactMap { group in
            let tools = pixels.paintsOnModel ? group.filter(\.worksOnModel) : group
            return tools.isEmpty ? nil : tools.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) }
        }
    }

    /// Room at the bottom of the trailing edge: for the view compass, or in portrait for the bar below the preview.
    private var trailingSpace: CGFloat { pixels.paintsOnModel ? 100 : isNarrow ? 62 : 0 }

    var body: some View {
        ZStack {
            ToolPalette(groups: groups, selection: $pixels.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            SurfaceBar(editor: editor, pixels: pixels, isNarrow: isNarrow)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .trailing, spacing: 12) {
                ColorPanel(editor: editor, pixels: pixels)
                    .frame(maxHeight: .infinity, alignment: .top)
                if !pixels.paintsOnModel, !editor.project.isEmpty { ModelPreview(editor: editor, pixels: pixels) }
            }
            .padding(.bottom, trailingSpace)
            .frame(maxWidth: .infinity, alignment: .trailing)

            PixelBar(editor: editor, pixels: pixels)
                .padding(.trailing, isNarrow || pixels.paintsOnModel ? 0 : Metrics.panelWidth + 12)
                .padding(.leading, isNarrow ? 0 : Metrics.toolSize + 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            LoupeView(editor: editor, pixels: pixels)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 1000 - 2 * Metrics.margin } action: { isNarrow = $0 }
        .background { PixelShortcuts(editor: editor, pixels: pixels) }
        .sensoryFeedback(.selection, trigger: pixels.focus)
    }
}

/// Switches between the flat sheet and the model, and between all tiles and a single one.
private struct SurfaceBar: View {
    let editor: Editor
    @Bindable var pixels: PixelController
    let isNarrow: Bool

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Picker("Draw on", selection: Binding { pixels.paintsOnModel } set: { pixels.paint(onModel: $0) }) {
                    Text("Sheet").tag(false)
                    Text("Model").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(editor.project.isEmpty && !pixels.paintsOnModel)
                .frame(width: isNarrow ? 136 : 168)
                .padding(.horizontal, 6)
                .glassBar()

                if !pixels.paintsOnModel {
                    HStack(spacing: 2) {
                        BarButton(
                            title: pixels.focus == nil ? "Work on One Tile" : "Show All Tiles",
                            symbol: pixels.focus == nil ? "plus.magnifyingglass" : "square.grid.3x3") { pixels.toggleFocus() }
                        if pixels.focus != nil {
                            BarButton(title: "Repeat Tile", symbol: "repeat", isOn: pixels.isRepeating) { pixels.isRepeating.toggle() }
                            TileMenu(pixels: pixels)
                        }
                    }
                    .glassBar()
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: pixels.focus == nil)
        .animation(.snappy(duration: 0.25), value: pixels.paintsOnModel)
    }
}

/// Everything that can be done with the whole tile in focus.
private struct TileMenu: View {
    let pixels: PixelController

    var body: some View {
        Menu {
            Section {
                Button("Copy", systemImage: "doc.on.doc") {
                    pixels.deselect()
                    pixels.copySelection()
                }
                Button("Paste", systemImage: "doc.on.clipboard") { pixels.paste() }
            }
            Section {
                Button("Turn", systemImage: "rotate.right") { pixels.turnTile() }
                Button("Flip Horizontally", systemImage: Symbols.flipHorizontally) { pixels.flipTile(horizontally: true) }
                Button("Flip Vertically", systemImage: Symbols.flipVertically) { pixels.flipTile(horizontally: false) }
                shiftMenu
            }
            .menuActionDismissBehavior(.disabled)
            Section {
                Button("Outline", systemImage: "square.dashed") { pixels.outlineShapes() }
                Button("Adjust Colors", systemImage: "slider.horizontal.3") { pixels.beginAdjusting() }
                Button("Swap with Another Tile", systemImage: "arrow.left.arrow.right") { pixels.beginSwapping() }
            }
            Section {
                Button("Clear", systemImage: "trash", role: .destructive) { pixels.clearTile() }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Tile")
    }

    /// Stays open, because most shifts take more than one step.
    private var shiftMenu: some View {
        Menu("Shift", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
            Button("Left", systemImage: "arrow.left") { pixels.shiftTile(x: -1, y: 0) }
            Button("Right", systemImage: "arrow.right") { pixels.shiftTile(x: 1, y: 0) }
            Button("Up", systemImage: "arrow.up") { pixels.shiftTile(x: 0, y: -1) }
            Button("Down", systemImage: "arrow.down") { pixels.shiftTile(x: 0, y: 1) }
            Button("Half a Tile", systemImage: "square.split.2x2") {
                let half = (pixels.sheet?.tileSize ?? 0) / 2
                pixels.shiftTile(x: half, y: half)
            }
        }
        .menuActionDismissBehavior(.disabled)
    }
}

enum Symbols {
    static let flipHorizontally = "arrow.left.and.right.righttriangle.left.righttriangle.right"
    static let flipVertically = "arrow.up.and.down.righttriangle.up.righttriangle.down"
}

/// Single keys for a connected keyboard, the same ones that other pixel editors use.
private struct PixelShortcuts: View {
    let editor: Editor
    let pixels: PixelController

    var body: some View {
        Group {
            ForEach(PixelTool.allCases.filter { !pixels.paintsOnModel || $0.worksOnModel }) { tool in
                if let key = tool.key { button(tool.title, key) { pixels.tool = tool } }
            }
            button("Swap Colors", "x") { pixels.swapColors() }
            button("Pick Color", "i") { pixels.isPicking = true }
            button("Smaller Brush", "[") { pixels.brushSize = max(1, pixels.brushSize - 1) }
            button("Larger Brush", "]") { pixels.brushSize = min(PixelBar.largestBrush, pixels.brushSize + 1) }
            if !pixels.paintsOnModel {
                button("Work on One Tile", "z") { pixels.toggleFocus() }
                button("Repeat Tile", "t") { pixels.isRepeating.toggle() }
                button("Deselect", .escape) { pixels.selection == nil ? pixels.leaveFocus() : pixels.deselect() }
                ForEach([(KeyEquivalent.leftArrow, -1, 0), (.rightArrow, 1, 0), (.upArrow, 0, -1), (.downArrow, 0, 1)], id: \.0) { key, x, y in
                    // The arrows move what is selected, or else go to the next tile.
                    button("Move", key) { pixels.selection == nil ? pixels.step(x: x, y: y) : pixels.moveSelection(x: x, y: y) }
                }
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func button(_ title: LocalizedStringResource, _ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: [])
    }
}

private extension PixelTool {
    var key: KeyEquivalent? {
        switch self {
        case .pencil: "b"
        case .eraser: "e"
        case .fill: "g"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .select: "m"
        case .lasso: "q"
        case .wand: "w"
        case .dither, .lighten, .darken, .replace, .gradient: nil
        }
    }
}
