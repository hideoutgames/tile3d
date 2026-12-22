import SwiftUI

/// The name of the active sheet, with everything that can be done with sheets.
struct SheetMenu: View {
    let editor: Editor
    @State private var isAdding = false
    @State private var isRenaming = false
    @State private var name = ""

    var body: some View {
        Menu {
            Picker("Sheets", selection: Binding { editor.activeSheet?.id } set: { editor.activeSheetID = $0 }) {
                ForEach(editor.project.sheets) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            Section {
                Button("Add Sheet", systemImage: "plus") { isAdding = true }
                Button("Rename", systemImage: "pencil") {
                    name = editor.activeSheet?.name ?? ""
                    isRenaming = true
                }
            }
            Section {
                Button("Use for Layer", systemImage: "square.3.layers.3d.middle.filled") { editor.useActiveSheet(forWholeModel: false) }
                Button("Use for Whole Model", systemImage: "cube") { editor.useActiveSheet(forWholeModel: true) }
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
        .sheet(isPresented: $isAdding) { AddSheetView(editor: editor) }
        .alert("Rename Sheet", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { editor.renameActiveSheet(name) }
        }
    }
}

extension Editor {
    /// Shows the active sheet on the model instead of whatever sheet it used before.
    func useActiveSheet(forWholeModel: Bool) {
        guard let sheet = activeSheet else { return }
        let layers = forWholeModel ? Set(project.layers.map(\.id)) : Set([activeLayer?.id].compactMap(\.self))
        change { $0.swapSheet(nil, for: sheet.id, inLayers: layers) }
    }

    func add(_ sheet: Sheet) {
        change { $0.sheets.append(sheet) }
        activeSheetID = sheet.id
        modeling.brush = TileBrush()
    }

    func renameActiveSheet(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = project.sheetIndex(activeSheet?.id) else { return }
        change { $0.sheets[index].name = name }
    }

    /// Removes the sheet. Faces that used it move to the next one.
    func deleteActiveSheet() {
        guard project.sheets.count > 1, let index = project.sheetIndex(activeSheet?.id) else { return }
        let removed = project.sheets[index].id
        let next = project.sheets[index == 0 ? 1 : index - 1].id
        change { project in
            project.swapSheet(removed, for: next, inLayers: Set(project.layers.map(\.id)))
            project.sheets.remove(at: index)
        }
        activeSheetID = next
    }
}
