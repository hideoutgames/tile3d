import SwiftUI

/// Tools and panels of Modeling mode.
struct ModelingView: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    @State private var showsSheet = true

    init(editor: Editor) {
        self.editor = editor
        modeling = editor.modeling
    }

    var body: some View {
        ZStack {
            ToolPalette(
                items: ModelTool.allCases.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) },
                selection: $modeling.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if modeling.tool.usesBrush {
                TilePanel(editor: editor, modeling: modeling)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            bottomBar
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: modeling.tool)
    }

    @ViewBuilder private var bottomBar: some View {
        switch modeling.tool {
        case .select: SelectionBar(editor: editor, modeling: modeling)
        case .tile: PlaneBar(editor: editor, modeling: modeling)
        default: EmptyView()
        }
    }
}

/// The active sheet with the tile that gets drawn.
struct TilePanel: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        if let sheet = editor.activeSheet {
            FoldingPanel("Tiles") {
                SheetMenu(editor: editor)
                    .padding(.horizontal, 8)
                SheetCanvas(sheet: sheet, area: $modeling.brush.area)
                    .aspectRatio(max(CGFloat(sheet.width) / CGFloat(sheet.height), 0.75), contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 14))
                    .padding(.horizontal, 12)
                HStack(spacing: 8) {
                    BarButton(title: "Turn", symbol: "rotate.right") { modeling.brush.turn() }
                    BarButton(title: "Flip Horizontally", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", isOn: modeling.brush.isFlippedX) {
                        modeling.brush.flipHorizontally()
                    }
                    BarButton(title: "Flip Vertically", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", isOn: modeling.brush.isFlippedY) {
                        modeling.brush.flipVertically()
                    }
                    Spacer()
                    BrushPreview(sheet: sheet, brush: modeling.brush)
                        .frame(width: 32, height: 32)
                        .padding(.trailing, 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            } swatch: {
                BrushPreview(sheet: sheet, brush: modeling.brush)
            }
        }
    }
}

/// The current tile the way it will be placed.
struct BrushPreview: View {
    let sheet: Sheet
    let brush: TileBrush

    var body: some View {
        let area = PixelRect(
            x: brush.area.x * sheet.tileSize, y: brush.area.y * sheet.tileSize,
            width: brush.area.width * sheet.tileSize, height: brush.area.height * sheet.tileSize)
        Image(decorative: sheet.composite.cropped(to: area).cgImage, scale: 1)
            .interpolation(.none)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .rotationEffect(.degrees(Double(brush.turns) * 90))
            .scaleEffect(x: brush.isFlippedX ? -1 : 1, y: brush.isFlippedY ? -1 : 1)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
    }
}

/// Which way new tiles face.
struct PlaneBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                directions
                SnapMenu(editor: editor)
            }
        }
    }

    private var directions: some View {
        Picker("Direction", selection: Binding { modeling.plane.orientation } set: { modeling.setPlane($0) }) {
            Text("Auto").tag(WorkPlane.Orientation.automatic)
            Text("Floor").tag(WorkPlane.Orientation.floor)
            Text("Front").tag(WorkPlane.Orientation.front)
            Text("Side").tag(WorkPlane.Orientation.side)
        }
        .pickerStyle(.segmented)
        .frame(width: 300)
        .padding(.horizontal, 6)
        .glassBar()
    }
}

/// How finely things line up with the pixels of the sheet.
struct SnapMenu: View {
    let editor: Editor
    @Bindable private var settings = CanvasSettings.shared

    /// Halves of a tile, down to single pixels.
    private var steps: [Int] {
        let tile = editor.activeSheet?.tileSize ?? editor.project.pixelsPerUnit
        let halves = sequence(first: tile) { $0 % 2 == 0 ? $0 / 2 : nil }.filter { $0 > 1 }
        return Set([1] + halves + (settings.snapPixels > 0 ? [settings.snapPixels] : [])).sorted()
    }

    var body: some View {
        Menu {
            Picker("Snap", selection: $settings.snapPixels) {
                Text("Off").tag(0)
                ForEach(steps, id: \.self) { Text("\($0) px").tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "grid")
                Text(settings.snapPixels > 0 ? "\(settings.snapPixels) px" : "Off").monospacedDigit()
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(settings.snapPixels > 0 ? .primary : .secondary)
            .padding(.horizontal, 12)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Snap")
    }
}

/// What to select and what to do with it.
struct SelectionBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Picker("Select", selection: $modeling.elementKind) {
                    ForEach(ElementKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                .padding(.horizontal, 6)
                .glassBar()

                SnapMenu(editor: editor)

                if !modeling.selection.isEmpty {
                    HStack(spacing: 2) {
                        BarButton(title: "Move", symbol: "move.3d", isOn: modeling.gizmoMode == .move) { modeling.gizmoMode = .move }
                        BarButton(title: "Rotate", symbol: "rotate.3d", isOn: modeling.gizmoMode == .rotate) { modeling.gizmoMode = .rotate }
                        BarButton(title: "Scale", symbol: "scale.3d", isOn: modeling.gizmoMode == .scale) { modeling.gizmoMode = .scale }
                    }
                    .glassBar()

                    HStack(spacing: 2) {
                        if modeling.canExtrude {
                            BarButton(title: "Extrude", symbol: "arrow.up.square") { modeling.extrude() }
                        }
                        if !modeling.selection.faces.isEmpty {
                            BarButton(title: "Duplicate", symbol: "plus.square.on.square") { modeling.duplicateSelection() }
                        }
                        BarButton(title: "Delete", symbol: "trash") { modeling.deleteSelection() }
                        moreMenu
                    }
                    .glassBar()
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: modeling.selection.isEmpty)
    }

    private var moreMenu: some View {
        Menu {
            if !modeling.selection.faces.isEmpty {
                Button("Turn Texture", systemImage: "rotate.right") { modeling.turnSelectionTexture() }
                Button("Flip Direction", systemImage: "arrow.up.arrow.down") { modeling.flipSelection() }
                Menu("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    Button("Left to Right") { modeling.mirrorSelection(axis: 0) }
                    Button("Top to Bottom") { modeling.mirrorSelection(axis: 1) }
                    Button("Front to Back") { modeling.mirrorSelection(axis: 2) }
                }
                Button("Move to New Layer", systemImage: "square.3.layers.3d.top.filled") { modeling.moveSelectionToNewLayer() }
            }
            if modeling.selection.points.count > 1 {
                Button("Merge", systemImage: "arrow.triangle.merge") { modeling.mergeSelection() }
            }
            Button("Snap to Grid", systemImage: "grid") { modeling.snapSelection() }
            Divider()
            Button("Select All", systemImage: "checkmark.circle") { modeling.selectAll() }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }
}
