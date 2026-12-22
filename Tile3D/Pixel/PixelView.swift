import SwiftUI

/// Passes everything the flat canvas shows, so that only the canvas updates while drawing.
struct PixelCanvasHost: View {
    let editor: Editor

    var body: some View {
        if let sheet = editor.pixels.sheet {
            PixelCanvas(editor: editor, sheet: sheet, selection: editor.pixels.selection, picked: editor.pixels.pickedPoint, color: editor.pixels.color)
        }
    }
}

/// Tools and panels of Pixel mode.
struct PixelView: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    init(editor: Editor) {
        self.editor = editor
        pixels = editor.pixels
    }

    private var tools: [PixelTool] { pixels.paintsOnModel ? [.pencil, .eraser, .fill, .picker] : PixelTool.allCases }

    var body: some View {
        ZStack {
            ToolPalette(items: tools.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) }, selection: $pixels.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            ColorPanel(editor: editor, pixels: pixels)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            if !pixels.paintsOnModel {
                ModelPreview(editor: editor, pixels: pixels)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }

            PixelBar(editor: editor, pixels: pixels)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

/// The active sheet, the current color and the palette.
private struct ColorPanel: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    var body: some View {
        VStack(spacing: 0) {
            SheetMenu(editor: editor)
                .padding(.horizontal, 8)
            Divider().padding(.horizontal, 16)
            HStack(spacing: 4) {
                ColorPicker("Color", selection: Binding { pixels.color.color } set: { pixels.color = RGBA($0.resolve(in: EnvironmentValues()).cgColor) })
                    .labelsHidden()
                    .padding(.leading, 6)
                RoundedRectangle(cornerRadius: 8)
                    .fill(pixels.color.color)
                    .strokeBorder(.separator)
                    .frame(height: 28)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
                Menu {
                    Button("Add to Palette", systemImage: "plus") { pixels.addColorToPalette() }
                    Button("Use Colors from Sheet", systemImage: "square.grid.3x3") { pixels.useSheetColorsAsPalette() }
                } label: {
                    BarSymbol(symbol: "ellipsis")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Palette Options")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            PaletteGrid(colors: editor.project.palette, selection: $pixels.color, remove: pixels.removeFromPalette)
                .padding([.horizontal, .bottom], 14)
        }
        .frame(width: Metrics.panelWidth)
        .glassPanel()
    }
}

private struct PaletteGrid: View {
    let colors: [RGBA]
    @Binding var selection: RGBA
    let remove: (RGBA) -> Void
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 8)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Self.columns, spacing: 0) {
                ForEach(colors, id: \.self) { color in
                    Button { selection = color } label: {
                        Rectangle()
                            .fill(color.color)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if color == selection {
                                    Rectangle()
                                        .strokeBorder(.white, lineWidth: 2.5)
                                        .background(Rectangle().strokeBorder(.black.opacity(0.5), lineWidth: 4))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(color.color.description))
                    .accessibilityAddTraits(color == selection ? .isSelected : [])
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) { remove(color) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12))
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat((colors.count + 7) / 8) * 27, 218))
    }
}

/// Shows the model while the sheet is being drawn. Tapping the button paints right on the model.
private struct ModelPreview: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    var body: some View {
        if pixels.showsPreview {
            SceneCanvas(editor: editor, isPreview: true)
                .clipShape(.rect(cornerRadius: Metrics.panelRadius - 6))
                .padding(6)
                .frame(width: Metrics.panelWidth, height: 210)
                .glassPanel()
                .overlay(alignment: .topTrailing) {
                    BarButton(title: "Paint on Model", symbol: "arrow.up.left.and.arrow.down.right") {
                        editor.camera = editor.previewCamera
                        if pixels.tool == .select || pixels.tool == .shape { pixels.tool = .pencil }
                        withAnimation(.snappy) { pixels.paintsOnModel = true }
                    }
                    .padding(6)
                }
                .overlay(alignment: .topLeading) {
                    BarButton(title: "Hide Preview", symbol: "xmark") { withAnimation(.snappy) { pixels.showsPreview = false } }
                        .padding(6)
                }
        } else {
            BarButton(title: "Show Preview", symbol: "cube") { withAnimation(.snappy) { pixels.showsPreview = true } }
                .frame(width: 50, height: 50)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

/// Options of the current tool.
private struct PixelBar: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if pixels.paintsOnModel {
                    BarButton(title: "Show Sheet", symbol: "square.grid.3x3") {
                        editor.previewCamera = editor.camera
                        withAnimation(.snappy) { pixels.paintsOnModel = false }
                    }
                    .glassBar()
                }
                if pixels.tool == .shape { shapeOptions }
                if pixels.tool == .select { selectionOptions }
                if [.pencil, .eraser, .shape].contains(pixels.tool) {
                    HStack(spacing: 10) {
                        Slider(value: Binding { Double(pixels.brushSize) } set: { pixels.brushSize = Int($0.rounded()) }, in: 1...16) { Text("Size") }
                            .frame(width: 140)
                            .padding(.leading, 10)
                        Text(pixels.brushSize, format: .number)
                            .font(.callout.monospacedDigit())
                            .frame(width: 24, alignment: .leading)
                    }
                    .padding(.horizontal, 6)
                    .glassBar()
                }
                if pixels.tool != .picker, pixels.tool != .select {
                    HStack(spacing: 2) {
                        BarButton(title: "Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", isOn: pixels.isMirrored) {
                            pixels.isMirrored.toggle()
                        }
                        BarButton(title: "Stay Inside Tile", symbol: pixels.staysInTile ? "lock.square.fill" : "lock.square", isOn: pixels.staysInTile) {
                            pixels.staysInTile.toggle()
                        }
                    }
                    .glassBar()
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: pixels.tool)
        .animation(.snappy(duration: 0.25), value: pixels.selection == nil)
    }

    private var shapeOptions: some View {
        HStack(spacing: 2) {
            BarButton(title: "Line", symbol: "line.diagonal", isOn: pixels.shape == .line) { pixels.shape = .line }
            BarButton(title: "Rectangle", symbol: "rectangle", isOn: pixels.shape == .rectangle) { pixels.shape = .rectangle }
            BarButton(title: "Ellipse", symbol: "circle", isOn: pixels.shape == .ellipse) { pixels.shape = .ellipse }
            if pixels.shape != .line {
                Divider().frame(height: 24).padding(.horizontal, 4)
                BarButton(title: "Filled", symbol: "paintbrush.pointed", isOn: pixels.isShapeFilled) { pixels.isShapeFilled.toggle() }
            }
        }
        .glassBar()
    }

    private var selectionOptions: some View {
        HStack(spacing: 2) {
            if let selection = pixels.selection {
                BarButton(title: "Flip Horizontally", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { pixels.flipSelection(horizontally: true) }
                BarButton(title: "Flip Vertically", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down") { pixels.flipSelection(horizontally: false) }
                if selection.width == selection.height {
                    BarButton(title: "Turn", symbol: "rotate.right") { pixels.turnSelection() }
                }
                BarButton(title: "Copy", symbol: "doc.on.doc") { pixels.copySelection() }
            }
            BarButton(title: "Paste", symbol: "doc.on.clipboard") { pixels.paste() }
            if pixels.selection != nil {
                BarButton(title: "Delete", symbol: "trash") { pixels.deleteSelection() }
            }
        }
        .glassBar()
    }
}

/// The layers of the active sheet, with the topmost layer first.
struct PixelLayersView: View {
    let editor: Editor
    private var pixels: PixelController { editor.pixels }
    @State private var renaming: UUID?
    @State private var name = ""

    var body: some View {
        let sheet = pixels.sheet
        PopoverPanel(title: "Layers") {
            Button("Add Layer", systemImage: "plus", action: add)
        } content: {
            List {
                ForEach(sheet?.layers.reversed() ?? []) { layer in
                    LayerRow(
                        name: layer.name, isActive: layer.id == pixels.layer?.id, isVisible: layer.isVisible, isLocked: layer.isLocked,
                        toggleVisibility: { update(layer.id) { $0.isVisible.toggle() } })
                    .contentShape(.rect)
                    .onTapGesture { pixels.activeLayerID = layer.id }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            name = layer.name
                            renaming = layer.id
                        }
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(layer) }
                        Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") { update(layer.id) { $0.isLocked.toggle() } }
                        if (sheet?.layers.count ?? 0) > 1 {
                            Button("Merge Down", systemImage: "arrow.down.to.line") { mergeDown(layer.id) }
                                .disabled(layer.id == sheet?.layers.first?.id)
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(layer.id) }
                        }
                    }
                    .swipeActions {
                        if (sheet?.layers.count ?? 0) > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(layer.id) }
                        }
                    }
                }
                .onMove { source, destination in
                    change { sheet in
                        var reversed = Array(sheet.layers.reversed())
                        reversed.move(fromOffsets: source, toOffset: destination)
                        sheet.layers = reversed.reversed()
                    }
                }
                if let layer = pixels.layer {
                    LabeledContent("Opacity") {
                        Slider(value: Binding { layer.opacity } set: { value in update(layer.id) { $0.opacity = value } }, in: 0...1) { editing in
                            if editing { editor.beginChange() } else { editor.endChange() }
                        }
                    }
                    .frame(height: LayerRow.height)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                    .listRowSeparator(.hidden, edges: .bottom)
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, LayerRow.height)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 300, height: min(CGFloat((sheet?.layers.count ?? 1) + 1) * (LayerRow.height + 1) + 74, 460))
        .alert("Rename Layer", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if let renaming, !name.isEmpty { update(renaming) { $0.name = name } }
            }
        }
    }

    private func change(_ body: (inout Sheet) -> Void) {
        guard let index = editor.project.sheetIndex(pixels.sheet?.id) else { return }
        editor.change { body(&$0.sheets[index]) }
    }

    private func update(_ id: UUID, _ body: (inout PixelLayer) -> Void) {
        change { sheet in
            if let index = sheet.layerIndex(id) { body(&sheet.layers[index]) }
        }
    }

    private func add() {
        guard let sheet = pixels.sheet else { return }
        let layer = PixelLayer(name: String(localized: "Layer \(sheet.layers.count + 1)"), image: PixelImage(width: sheet.width, height: sheet.height))
        let index = sheet.layerIndex(pixels.layer?.id).map { $0 + 1 } ?? sheet.layers.count
        change { $0.layers.insert(layer, at: index) }
        pixels.activeLayerID = layer.id
    }

    private func duplicate(_ layer: PixelLayer) {
        var copy = layer
        copy.id = UUID()
        copy.name = String(localized: "\(layer.name) copy")
        change { sheet in
            if let index = sheet.layerIndex(layer.id) { sheet.layers.insert(copy, at: index + 1) }
        }
        pixels.activeLayerID = copy.id
    }

    private func delete(_ id: UUID) {
        change { sheet in
            if sheet.layers.count > 1 { sheet.layers.removeAll { $0.id == id } }
        }
    }

    private func mergeDown(_ id: UUID) {
        guard let sheet = pixels.sheet, let index = sheet.layerIndex(id), index > 0 else { return }
        change { sheet in
            let top = sheet.layers[index]
            if top.isVisible {
                sheet.layers[index - 1].image.edit { out in
                    for pixel in out.indices { out[pixel] = top.image.pixels[pixel].over(out[pixel], opacity: top.opacity) }
                }
            }
            sheet.layers.remove(at: index)
        }
        pixels.activeLayerID = sheet.layers[index - 1].id
    }
}
