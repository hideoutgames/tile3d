import SwiftUI

/// The name of the active sheet, with everything that can be done with sheets.
struct SheetMenu: View {
    let editor: Editor
    @State private var isAdding = false
    @State private var isEditing = false
    @State private var asksForFiles = false
    @State private var asksForPhoto = false

    /// Nobody can build with a texture, because it has no tiles.
    private var sheets: [Sheet] { editor.buildsWithTiles ? editor.project.sheets.filter { !$0.isUnwrapped } : editor.project.sheets }

    var body: some View {
        let isTexture = editor.activeSheet?.isUnwrapped == true
        Menu {
            Picker("Sheets", selection: Binding { editor.activeSheet?.id } set: { editor.showSheet($0) }) {
                ForEach(sheets) { sheet in
                    Group { if sheet.isUnwrapped { Label(sheet.name, systemImage: Unwrapping.symbol) } else { Text(sheet.name) } }.tag(Optional(sheet.id))
                }
            }
            .pickerStyle(.inline)
            Section {
                Button("Add Sheet", systemImage: "plus") { isAdding = true }
                Menu("Add Color Palette", systemImage: "swatchpalette") { PaletteChoices(current: .current(in: editor.project)) { editor.use($0) } }
                Button("Edit Sheet", systemImage: "pencil") { isEditing = true }
                if editor.mode == .pixel {
                    Button("Adjust Colors", systemImage: "slider.horizontal.3") { editor.pixels.beginAdjusting() }
                    if !isTexture { Toggle("Show Used Tiles", systemImage: "cube", isOn: Bindable(editor.pixels).showsUsedTiles) }
                }
            }
            Section {
                if let sheet = editor.activeSheet, let file = SheetFiles.shared.name(of: sheet.id) {
                    Button { Task { await editor.reloadSheet() } } label: {
                        Text("Reload")
                        Text(file)
                        Image(systemName: "arrow.clockwise")
                    }
                    Toggle("Update Automatically", systemImage: "arrow.trianglehead.2.clockwise", isOn: Binding { SheetFiles.shared.follows(sheet.id) } set: { SheetFiles.shared.setFollows(sheet.id, $0) })
                }
                Menu("Replace Picture", systemImage: "photo.badge.arrow.down") {
                    Button("Photos", systemImage: "photo.on.rectangle") { asksForPhoto = true }
                    Button("Files", systemImage: "folder") { asksForFiles = true }
                    if !isTexture { Menu("Color Palette", systemImage: "swatchpalette") { PaletteChoices(current: .current(in: editor.project)) { editor.replaceSheet(with: $0) } } }
                }
            }
            if !isTexture {
                Section {
                    MenuItem(title: "Apply to Layer", symbol: "square.3.layers.3d.middle.filled", needs: editor.activeLayerIsPainted ? "This layer is unwrapped" : nil) { editor.useActiveSheet(forWholeModel: false) }
                    Button("Apply to Model", systemImage: "cube") { editor.useActiveSheet(forWholeModel: true) }
                }
            }
            // A texture goes away by itself, together with the last of its faces.
            if !isTexture, editor.project.sheets.count > 1 {
                Section {
                    Button("Delete Sheet", systemImage: "trash", role: .destructive) { editor.deleteActiveSheet() }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(editor.activeSheet?.name ?? "")
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Tile Sheet"))
        .accessibilityValue(editor.activeSheet?.name ?? "")
        .menuOrder(.fixed)
        .sheet(isPresented: $isAdding) { AddSheetView(editor: editor) }
        .sheet(isPresented: $isEditing) {
            if let sheet = editor.activeSheet { EditSheetView(editor: editor, sheet: sheet) }
        }
        .modifier(SheetReplacing(editor: editor, asksForFiles: $asksForFiles, asksForPhoto: $asksForPhoto))
    }
}

/// Chooses another sheet for objects or layers. When they show several sheets, each of them can be exchanged on its own.
struct SheetChoice: View {
    let editor: Editor
    let layers: Set<UUID>

    var body: some View {
        let project = editor.project
        // Nothing can be chosen when there is only one.
        if project.sheets.count(where: { !$0.isUnwrapped }) > 1 {
            let ids = project.sheets(ofLayers: layers), used = project.sheets.filter { ids.contains($0.id) && !$0.isUnwrapped }
            if used.count == 1 {
                picker(for: used[0]) { Label("Sheet", systemImage: Self.symbol) }
            } else if !used.isEmpty {
                Menu("Sheet", systemImage: Self.symbol) { ForEach(used) { sheet in picker(for: sheet) { Text(sheet.name) } } }
            }
        }
    }

    private static let symbol = "square.grid.3x3"

    private func picker(for sheet: Sheet, @ViewBuilder label: () -> some View) -> some View {
        Picker(selection: Binding { sheet.id } set: { editor.exchangeSheet(sheet.id, for: $0, inLayers: layers) }) {
            ForEach(editor.project.sheets.filter { !$0.isUnwrapped }) { Text($0.name).tag($0.id) }
        } label: {
            label()
        }
        .pickerStyle(.menu)
    }
}

extension Editor {
    /// Goes to another sheet. A tile that was in focus on the last one means nothing there.
    func showSheet(_ id: UUID?) {
        activeSheetID = id
        pixels.leaveFocus()
    }

    /// Whether every face of the layer in hand has pixels of its own.
    var activeLayerIsPainted: Bool {
        let textures = Set(project.sheets.filter(\.isUnwrapped).map(\.id))
        return !textures.isEmpty && activeLayer.map { !$0.mesh.isEmpty && $0.mesh.faces.allSatisfy { textures.contains($0.sheet) } } == true
    }

    /// Shows the active sheet on the model instead of whatever sheet it used before.
    func useActiveSheet(forWholeModel: Bool) {
        guard let sheet = activeSheet else { return }
        let layers = forWholeModel ? Set(project.layers.map(\.id)) : Set([activeLayer?.id].compactMap(\.self))
        change(.exchangeSheet) { $0.swapSheet(nil, for: sheet.id, inLayers: layers) }
    }

    /// Shows one sheet instead of another. The layers may belong to any object.
    func exchangeSheet(_ old: UUID, for new: UUID, inLayers layers: Set<UUID>) {
        guard new != old else { return }
        change(.exchangeSheet) { $0.swapSheet(old, for: new, inLayers: layers) }
        showSheet(new)
    }

    func add(_ sheet: Sheet) {
        change(.addSheet) { $0.sheets.append(sheet) }
        showSheet(sheet.id)
        modeling.brush = TileBrush()
    }

    func updateSheet(_ id: UUID, name: String, tileSize: Int, columns: Int, rows: Int) {
        guard let index = project.sheetIndex(id) else { return }
        let oldSize = project.sheets[index].tileSize
        change(StepName("Sheet Settings", "square.grid.3x3")) { project in
            let sheet = project.sheets[index]
            if !name.isEmpty { project.sheets[index].name = name }
            project.sheets[index].tileSize = tileSize
            // Leave odd leftovers at the edges alone unless the size really changes.
            if columns != sheet.width / tileSize || rows != sheet.height / tileSize {
                project.sheets[index].resize(width: columns * tileSize, height: rows * tileSize)
            }
        }
        // The chosen tile is still the same one, unless the tiles have another size now or it was cut off.
        let sheet = project.sheets[index], area = modeling.brush.area
        if sheet.tileSize != oldSize || area.x + area.width > sheet.columns || area.y + area.height > sheet.rows { modeling.brush = TileBrush() }
    }

    /// Removes the sheet. Faces that used it move to the next one.
    func deleteActiveSheet() {
        guard project.sheets.count > 1, let index = project.sheetIndex(activeSheet?.id) else { return }
        let removed = project.sheets[index].id
        let next = project.sheets[index == 0 ? 1 : index - 1].id
        change(StepName("Delete Sheet", "trash")) { project in
            project.swapSheet(removed, for: next, inLayers: Set(project.allLayers.map(\.id)))
            project.sheets.remove(at: index)
        }
        showSheet(next)
    }
}
