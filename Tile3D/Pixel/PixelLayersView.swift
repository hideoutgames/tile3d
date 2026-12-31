import SwiftUI

/// The layers of the active sheet, with the topmost one first. It fills the space it is given, like the layers of the model.
struct PixelLayersView: View {
    let editor: Editor
    private var pixels: PixelController { editor.pixels }
    @State private var renaming: UUID?
    @State private var lastTap: (id: UUID, time: Date)?

    private static let optionsHeight: CGFloat = 54

    var body: some View {
        let layers = pixels.sheet?.layers ?? []
        PanelContent(title: "Layers") {
            Menu {
                Button("New Layer", systemImage: "square.3.layers.3d", action: add)
                // Nobody would see its tiles on a texture.
                if pixels.sheet?.isUnwrapped != true {
                    Menu("Color Palette", systemImage: "swatchpalette") { PaletteChoices(current: .current(in: editor.project)) { editor.addPixelLayer(with: $0) } }
                }
            } label: {
                Image(systemName: "plus").frame(width: 44, height: 46).contentShape(.rect)
            }
            .menuOrder(.fixed)
            .padding(.horizontal, -12)
            .accessibilityLabel("Add Layer")
        } content: {
            List {
                ForEach(layers.reversed()) { layer in
                    PixelLayerRow(
                        editor: editor, layer: layer, isActive: layer.id == pixels.layer?.id, count: layers.count, isLowest: layer.id == layers.first?.id,
                        renaming: $renaming, tap: { tap(layer.id) }) { act($0, on: layer) }
                        .equatable()
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .onMove(perform: move)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, PixelLayerRow.height)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            if let layer = pixels.layer { options(for: layer) }
        }
    }

    /// How opaque the active layer is.
    private func options(for layer: PixelLayer) -> some View {
        HStack(spacing: 14) {
            Text("Opacity").font(.callout).fixedSize().accessibilityHidden(true)
            Slider(value: Binding { layer.opacity } set: { value in update(layer.id, StepName("Opacity", "circle.lefthalf.filled")) { $0.opacity = value } }, in: 0...1) {
                Text("Opacity")
            } onEditingChanged: {
                wholePull($0) { if $0 { editor.beginChange(StepName("Opacity", "circle.lefthalf.filled")) } else { editor.endChange() } }
            }
            Text(Double(layer.opacity), format: .percent.precision(.fractionLength(0)))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .frame(height: Self.optionsHeight)
    }

    // MARK: Changes

    /// A second tap on a layer names it.
    private func tap(_ id: UUID) {
        if let lastTap, lastTap.id == id, lastTap.time.timeIntervalSinceNow > -0.4 {
            self.lastTap = nil
            renaming = id
        } else {
            lastTap = (id, .now)
            pixels.activeLayerID = id
        }
    }

    private func act(_ action: PixelLayerRow.Action, on layer: PixelLayer) {
        switch action {
        case .show: update(layer.id, .show) { $0.isVisible.toggle() }
        case .lock: update(layer.id, .lock) { $0.isLocked.toggle() }
        case .protect: update(layer.id, .lock) { $0.locksAlpha.toggle() }
        case .rename(let name): update(layer.id, .rename) { $0.name = name }
        case .duplicate: duplicate(layer)
        case .merge: mergeDown(layer.id)
        case .delete:
            change(.delete) { sheet in
                if sheet.layers.count > 1 { sheet.layers.removeAll { $0.id == layer.id } }
                sheet.dropLostGlow()
            }
        }
    }

    private func change(_ name: StepName, _ body: (inout Sheet) -> Void) {
        guard let index = editor.project.sheetIndex(pixels.sheet?.id) else { return }
        editor.change(name) { body(&$0.sheets[index]) }
    }

    private func update(_ id: UUID, _ name: StepName, _ body: (inout PixelLayer) -> Void) {
        change(name) { sheet in
            if let index = sheet.layerIndex(id) { body(&sheet.layers[index]) }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        change(.reorder) { sheet in
            var reversed = Array(sheet.layers.reversed())
            reversed.move(fromOffsets: source, toOffset: destination)
            sheet.layers = reversed.reversed()
        }
    }

    private func add() {
        guard let sheet = pixels.sheet else { return }
        let layer = PixelLayer(name: String(localized: "Layer \(sheet.layers.count + 1)"), image: PixelImage(width: sheet.width, height: sheet.height))
        let index = sheet.layerIndex(pixels.layer?.id).map { $0 + 1 } ?? sheet.layers.count
        change(.addLayer) { $0.layers.insert(layer, at: index) }
        pixels.activeLayerID = layer.id
    }

    private func duplicate(_ layer: PixelLayer) {
        var copy = layer
        copy.id = UUID()
        copy.name = String(localized: "\(layer.name) copy")
        change(.duplicate) { sheet in
            if let index = sheet.layerIndex(layer.id) { sheet.layers.insert(copy, at: index + 1) }
        }
        pixels.activeLayerID = copy.id
    }

    private func mergeDown(_ id: UUID) {
        guard let sheet = pixels.sheet, let index = sheet.layerIndex(id), index > 0 else { return }
        change(.merge) { $0.mergeLayerDown(at: index) }
        pixels.activeLayerID = sheet.layers[index - 1].id
    }
}

private struct PixelLayerRow: View, Equatable {
    enum Action {
        case show, lock, protect, rename(String), duplicate, merge, delete
    }

    let editor: Editor
    let layer: PixelLayer
    let isActive: Bool
    let count: Int
    let isLowest: Bool
    @Binding var renaming: UUID?
    let tap: () -> Void
    let act: (Action) -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool

    static let height: CGFloat = 44

    /// Moving the opacity slider must not draw every thumbnail again.
    static func == (a: PixelLayerRow, b: PixelLayerRow) -> Bool {
        a.isActive == b.isActive && a.count == b.count && a.isLowest == b.isLowest && a.renaming == b.renaming
            && a.layer.id == b.layer.id && a.layer.image.revision == b.layer.image.revision && a.layer.name == b.layer.name
            && a.layer.isVisible == b.layer.isVisible && a.layer.isLocked == b.layer.isLocked && a.layer.locksAlpha == b.layer.locksAlpha
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(decorative: layer.image.thumbnail(size: 96).cgImage, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 32, height: 32)
                .background(Color(uiColor: UIColor(patternImage: Checkerboard.image)))
                .clipShape(.rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)) }
                .opacity(layer.isVisible ? 1 : 0.4)
                .padding(.trailing, 9)
            // The system gives the eye the fingers that come down close to it as well. Where the row in hand has its menu, the row is meant.
            title.overlay(alignment: .trailing) {
                if !isActive { Color.clear.frame(width: 30, height: Self.height).contentShape(.rect).onTapGesture(perform: tap).accessibilityHidden(true) }
            }
            if layer.isLocked {
                button("Unlock", "lock.fill", size: .caption, width: 26) { act(.lock) }
            } else if layer.locksAlpha {
                button("Stop Protecting Empty Pixels", "checkerboard.shield", size: .footnote, width: 26) { act(.protect) }.foregroundStyle(.tint)
            }
            if isActive, renaming != layer.id {
                Menu { menu } label: { symbol("ellipsis", .callout, width: 30) }
                    .menuOrder(.fixed)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Layer Options")
            }
            button(layer.isVisible ? "Hide" : "Show", layer.isVisible ? "eye" : "eye.slash", size: .callout, width: 36) { act(.show) }
                .foregroundStyle(layer.isVisible ? .secondary : .tertiary)
        }
        .padding(.leading, 11)
        .padding(.trailing, 4)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isActive ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear))
                .padding(.vertical, 1)
        }
        .padding(.horizontal, 6)
        .contentShape(.rect)
        .onTapGesture(perform: tap)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(layer.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// The name, which turns into a text field in place.
    private var title: some View {
        Group {
            if renaming == layer.id {
                TextField("Name", text: $name)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(finishRenaming)
                    .onAppear {
                        name = layer.name
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if isFocused { editor.finishTyping = finishRenaming } else { finishRenaming() } }
            } else {
                Text(layer.name)
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(layer.isVisible ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finishRenaming() {
        guard renaming == layer.id else { return }
        (renaming, editor.finishTyping) = (nil, nil)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != layer.name { act(.rename(name)) }
    }

    /// Holding a row is for dragging it, so this opens from a button.
    @ViewBuilder private var menu: some View {
        Button("Rename", systemImage: "pencil") { renaming = layer.id }
        Button("Duplicate", systemImage: "plus.square.on.square") { act(.duplicate) }
        Section {
            Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") { act(.lock) }
            Toggle(isOn: Binding { layer.locksAlpha } set: { _ in act(.protect) }) {
                Text("Protect Empty Pixels")
                Text("Only paint over what is there")
                Image(systemName: "checkerboard.shield")
            }
            if !isLowest { Button("Merge Down", systemImage: "arrow.down.to.line") { act(.merge) } }
        }
        if count > 1 {
            Section { Button("Delete", systemImage: "trash", role: .destructive) { act(.delete) } }
        }
    }

    private func button(_ title: LocalizedStringKey, _ name: String, size: Font, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(name, size, width: width) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }

    private func symbol(_ name: String, _ size: Font, width: CGFloat) -> some View {
        Image(systemName: name)
            .font(size)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: width, height: Self.height)
            .contentShape(.rect)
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
