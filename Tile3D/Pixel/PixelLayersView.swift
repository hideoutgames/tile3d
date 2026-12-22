import SwiftUI

/// The layers of the active sheet, with the topmost layer first.
struct PixelLayersView: View {
    let editor: Editor
    private var pixels: PixelController { editor.pixels }
    @State private var renaming: UUID?
    @State private var name = ""

    private static let rowHeight: CGFloat = 56

    var body: some View {
        let layers = pixels.sheet?.layers ?? []
        PopoverPanel(title: "Layers") {
            Button("Add Layer", systemImage: "plus", action: add)
        } content: {
            List {
                ForEach(layers.reversed()) { layer in
                    PixelLayerRow(layer: layer, isActive: layer.id == pixels.layer?.id) { update(layer.id) { $0.isVisible.toggle() } }
                        .equatable()
                        .contentShape(.rect)
                        .onTapGesture { pixels.activeLayerID = layer.id }
                        .contextMenu { menu(for: layer, count: layers.count) }
                        .swipeActions { if layers.count > 1 { deleteButton(layer.id) } }
                }
                .onMove(perform: move)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, Self.rowHeight)
            .scrollBounceBehavior(.basedOnSize)
            if let layer = pixels.layer { options(for: layer) }
        }
        .frame(width: 320, height: min(CGFloat(layers.count) * (Self.rowHeight + 1), 400) + 56 + 72)
        .alert("Rename Layer", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if let renaming, !name.isEmpty { update(renaming) { $0.name = name } }
            }
        }
    }

    /// The active layer: how opaque it is, and whether empty pixels stay empty.
    private func options(for layer: PixelLayer) -> some View {
        HStack(spacing: 12) {
            Slider(value: Binding { layer.opacity } set: { value in update(layer.id) { $0.opacity = value } }, in: 0...1) {
                Text("Opacity")
            } onEditingChanged: { editing in
                if editing { editor.beginChange() } else { editor.endChange() }
            }
            Text(Double(layer.opacity), format: .percent.precision(.fractionLength(0)))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
            BarButton(title: "Lock Empty Pixels", symbol: layer.locksAlpha ? "checkerboard.shield" : "checkerboard.rectangle", isOn: layer.locksAlpha) {
                update(layer.id) { $0.locksAlpha.toggle() }
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(height: 72)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder private func menu(for layer: PixelLayer, count: Int) -> some View {
        Button("Rename", systemImage: "pencil") {
            name = layer.name
            renaming = layer.id
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(layer) }
        Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") { update(layer.id) { $0.isLocked.toggle() } }
        if count > 1 {
            Button("Merge Down", systemImage: "arrow.down.to.line") { mergeDown(layer.id) }
                .disabled(layer.id == pixels.sheet?.layers.first?.id)
            deleteButton(layer.id)
        }
    }

    private func deleteButton(_ id: UUID) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) {
            change { sheet in
                if sheet.layers.count > 1 { sheet.layers.removeAll { $0.id == id } }
            }
        }
    }

    // MARK: Changes

    private func change(_ body: (inout Sheet) -> Void) {
        guard let index = editor.project.sheetIndex(pixels.sheet?.id) else { return }
        pixels.deselect()
        editor.change { body(&$0.sheets[index]) }
    }

    private func update(_ id: UUID, _ body: (inout PixelLayer) -> Void) {
        change { sheet in
            if let index = sheet.layerIndex(id) { body(&sheet.layers[index]) }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        change { sheet in
            var reversed = Array(sheet.layers.reversed())
            reversed.move(fromOffsets: source, toOffset: destination)
            sheet.layers = reversed.reversed()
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

    private func mergeDown(_ id: UUID) {
        guard let sheet = pixels.sheet, let index = sheet.layerIndex(id), index > 0 else { return }
        change { $0.mergeLayerDown(at: index) }
        pixels.activeLayerID = sheet.layers[index - 1].id
    }
}

private struct PixelLayerRow: View, Equatable {
    let layer: PixelLayer
    let isActive: Bool
    let toggleVisibility: () -> Void

    /// Moving the opacity slider must not draw every thumbnail again.
    static func == (a: PixelLayerRow, b: PixelLayerRow) -> Bool {
        a.isActive == b.isActive && a.layer.image.revision == b.layer.image.revision && a.layer.name == b.layer.name
            && a.layer.isVisible == b.layer.isVisible && a.layer.isLocked == b.layer.isLocked
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(decorative: layer.image.thumbnail(size: 120).cgImage, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 40, height: 40)
                .background(Color(uiColor: UIColor(patternImage: Checkerboard.image)))
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.15)), lineWidth: isActive ? 2 : 1) }
                .opacity(layer.isVisible ? 1 : 0.4)
            Text(layer.name)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(layer.isVisible ? .primary : .secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if layer.isLocked {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Locked")
            }
            Button(action: toggleVisibility) {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .foregroundStyle(layer.isVisible ? .secondary : .tertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(layer.isVisible ? "Hide" : "Show")
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 12))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

nonisolated extension Sheet {
    /// Paints a layer onto the one below it, so that the result looks the same as both did together.
    mutating func mergeLayerDown(at index: Int) {
        guard index > 0, layers.indices.contains(index) else { return }
        let top = layers.remove(at: index), opacity = layers[index - 1].opacity
        layers[index - 1].image.recolor(PixelMask(bounds)) { x, y, below in
            let below = below.over(.clear, opacity: opacity)
            return top.isVisible ? top.image[x, y].over(below, opacity: top.opacity) : below
        }
        layers[index - 1].opacity = 1
        layers[index - 1].isVisible = true
    }
}
