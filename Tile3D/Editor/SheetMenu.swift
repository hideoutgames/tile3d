import SwiftUI

/// The name of the active sheet, with everything that can be done with sheets.
struct SheetMenu: View {
    let editor: Editor
    @State private var isAdding = false
    @State private var isEditing = false

    var body: some View {
        Menu {
            Picker("Sheets", selection: Binding { editor.activeSheet?.id } set: { editor.showSheet($0) }) {
                ForEach(editor.project.sheets) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            Section {
                Button("Add Sheet", systemImage: "plus") { isAdding = true }
                Menu("Color Palettes", systemImage: "swatchpalette") { PaletteChoices { editor.use($0) } }
                Button("Edit Sheet", systemImage: "pencil") { isEditing = true }
                if editor.mode == .pixel {
                    Button("Adjust Colors", systemImage: "slider.horizontal.3") { editor.pixels.beginAdjusting() }
                    Toggle("Show Used Tiles", systemImage: "cube", isOn: Bindable(editor.pixels).showsUsedTiles)
                }
            }
            Section {
                Button("Apply to Layer", systemImage: "square.3.layers.3d.middle.filled") { editor.useActiveSheet(forWholeModel: false) }
                Button("Apply to Model", systemImage: "cube") { editor.useActiveSheet(forWholeModel: true) }
            }
            if editor.project.sheets.count > 1 {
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
    }
}

extension Editor {
    /// Goes to another sheet. A tile that was in focus on the last one means nothing there.
    func showSheet(_ id: UUID?) {
        activeSheetID = id
        pixels.leaveFocus()
    }

    /// Shows the active sheet on the model instead of whatever sheet it used before.
    func useActiveSheet(forWholeModel: Bool) {
        guard let sheet = activeSheet else { return }
        let layers = forWholeModel ? Set(project.layers.map(\.id)) : Set([activeLayer?.id].compactMap(\.self))
        change { $0.swapSheet(nil, for: sheet.id, inLayers: layers) }
    }

    func add(_ sheet: Sheet) {
        change { $0.sheets.append(sheet) }
        showSheet(sheet.id)
        modeling.brush = TileBrush()
    }

    func updateSheet(_ id: UUID, name: String, tileSize: Int, columns: Int, rows: Int) {
        guard let index = project.sheetIndex(id) else { return }
        change { project in
            let sheet = project.sheets[index]
            if !name.isEmpty { project.sheets[index].name = name }
            project.sheets[index].tileSize = tileSize
            // Leave odd leftovers at the edges alone unless the size really changes.
            if columns != sheet.width / tileSize || rows != sheet.height / tileSize {
                project.sheets[index].resize(width: columns * tileSize, height: rows * tileSize)
            }
        }
        modeling.brush = TileBrush()
    }

    /// Removes the sheet. Faces that used it move to the next one.
    func deleteActiveSheet() {
        guard project.sheets.count > 1, let index = project.sheetIndex(activeSheet?.id) else { return }
        let removed = project.sheets[index].id
        let next = project.sheets[index == 0 ? 1 : index - 1].id
        change { project in
            project.swapSheet(removed, for: next, inLayers: Set(project.allLayers.map(\.id)))
            project.sheets.remove(at: index)
        }
        showSheet(next)
    }
}
