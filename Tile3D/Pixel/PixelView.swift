import SwiftUI

/// Tools and panels of Pixel mode.
struct PixelView: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    init(editor: Editor) {
        self.editor = editor
        pixels = editor.pixels
    }

    private func palette(onModel: Bool) -> some View {
        let groups = PixelTool.groups.map { group in onModel ? group.filter(\.worksOnModel) : group }.filter { !$0.isEmpty }
        return ToolPalette(groups: groups.map { $0.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) } }, selection: $pixels.tool, latest: $pixels.latestTools)
    }

    /// Room for the bar with options below the corner.
    private var barSpace: CGFloat { pixels.isNarrow ? PixelStage.barHeight : 0 }

    var body: some View {
        ZStack {
            // With the slider beside the tools and the buttons for a tile above them.
            let most = CGSize(width: Metrics.paletteWidth + 10 + BrushSlider.width, height: Metrics.paletteHeight(PixelTool.groups.count) + ToolColumnLayout.row)
            ToolColumn(below: pixels.bottomInset, most: most) {
                HStack(spacing: 10) {
                    // Every tool stays in its place, although some of them do not work on the model.
                    palette(onModel: false).hidden().overlay(alignment: .top) { palette(onModel: pixels.paintsOnModel) }
                    if pixels.usesBrush {
                        BrushSlider(pixels: pixels).coversCanvas().transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.25), value: pixels.usesBrush)
            }

            // A texture has no single tiles, and nothing on it moves.
            if pixels.sheet?.isUnwrapped != true, !pixels.paintsOnModel || pixels.motionArea != nil {
                TileBar(pixels: pixels)
                    .coversCanvas()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            }

            VStack(alignment: .trailing, spacing: 12) {
                ColorPanel(editor: editor, pixels: pixels)
                    .frame(maxHeight: .infinity, alignment: .top)
                CornerTitle(pixels: pixels)
                    .coversCanvas()
            }
            .padding(.top, editor.panelInset)
            .padding(.bottom, barSpace)
            .frame(maxWidth: .infinity, alignment: .trailing)

            PixelBar(editor: editor, pixels: pixels)
                .makesWay(in: editor)
                .padding(.leading, pixels.isNarrow ? 0 : CanvasSettings.shared.showsJoystick && pixels.paintsOnModel ? ToolColumnLayout.room : Metrics.toolSize + 12)
                .padding(.trailing, pixels.isNarrow ? 0 : PixelStage.cornerSize.width + 12 + (pixels.paintsOnModel ? 100 : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            LoupeView(editor: editor, pixels: pixels)
        }
        .onGeometryChange(for: Bool.self) { PixelStage.isNarrow($0.size.width + 2 * Metrics.margin) } action: { pixels.isNarrow = $0 }
        .onChange(of: pixels.lastTile) { pixels.turnPreview() }
        .onChange(of: pixels.lastFace) { pixels.turnPreview() }
        .background { PixelShortcuts(editor: editor, pixels: pixels) }
        .sensoryFeedback(.selection, trigger: pixels.focus)
        .sensoryFeedback(.impact(weight: .light), trigger: pixels.paintsOnModel)
    }
}

/// Switches between all tiles and a single one, and lets the chosen one move. That also works for a tile that was picked on the model.
private struct TileBar: View {
    @Bindable var pixels: PixelController

    var body: some View {
        let isOnSheet = !pixels.paintsOnModel, isInFocus = isOnSheet && pixels.focus != nil
        HStack(spacing: 2) {
            if isOnSheet {
                BarButton(
                    title: isInFocus ? "Show All Tiles" : "Work on One Tile", symbol: isInFocus ? "square.grid.3x3" : "plus.magnifyingglass") { pixels.toggleFocus() }
            }
            if isInFocus, !pixels.isTight {
                BarButton(title: "Repeat Tile", symbol: "repeat", isOn: pixels.isRepeating) { pixels.isRepeating.toggle() }
            }
            if let area = pixels.motionArea { TileMotionButton(editor: pixels.editor, area: area, edge: .top) }
            if isInFocus { TileMenu(pixels: pixels) }
        }
        .glassBar()
        .animation(.snappy(duration: 0.25), value: isInFocus)
        .animation(.snappy(duration: 0.25), value: pixels.motionArea == nil)
        .animation(.snappy(duration: 0.25), value: isOnSheet)
    }
}

/// Everything that can be done with the whole tile in focus.
private struct TileMenu: View {
    @Bindable var pixels: PixelController

    var body: some View {
        Menu {
            if pixels.isTight { Toggle("Repeat Tile", systemImage: "repeat", isOn: $pixels.isRepeating) }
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
                if pixels.canOutline { OutlineButton(pixels: pixels) }
                Button("Adjust Colors", systemImage: "slider.horizontal.3") { pixels.beginAdjusting() }
                Button("Swap with Another Tile", systemImage: "arrow.left.arrow.right") { pixels.beginSwapping() }
                MakeSolidButton(pixels: pixels)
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

/// Draws a line around the shapes of a tile or a selection.
struct OutlineButton: View {
    let pixels: PixelController

    var body: some View {
        Button { pixels.outlineShapes() } label: {
            Text("Add Outline")
            Text("Around the shape, in the current color")
            Image(systemName: Symbols.outline)
        }
    }
}

enum Symbols {
    static let flipHorizontally = "arrow.left.and.right.righttriangle.left.righttriangle.right"
    static let flipVertically = "arrow.up.and.down.righttriangle.up.righttriangle.down"
    /// A shape with a line around it.
    static let outline = "inset.filled.square"
    /// Something flat that gets a thickness.
    static let makeSolid = "view.3d"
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
            button("Trade Places", "\t") { pixels.paint(onModel: !pixels.paintsOnModel) }
            button("Swap Colors", "x") { pixels.swapColors() }
            button("Pick Color", "i") { pixels.isPicking = true }
            button("Smaller Brush", "[") { pixels.brushSize = max(1, pixels.brushSize - 1) }
            button("Larger Brush", "]") { pixels.brushSize = min(pixels.largestBrush, pixels.brushSize + 1) }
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
        case .move: "h"
        case .pencil: "b"
        case .eraser: "e"
        case .fill: "g"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .select: "m"
        case .lasso: "q"
        case .wand: "w"
        case .dither, .lighten, .darken, .replace, .gradient, .glow: nil
        }
    }
}
