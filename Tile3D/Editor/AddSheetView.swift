import PhotosUI
import SwiftUI

/// Creates an empty sheet or brings one in from Photos or Files.
struct AddSheetView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var name = String(localized: "Tiles")
    @State private var tileSize: Int
    @State private var columns = 8
    @State private var rows = 8
    @State private var spacing = 0
    @State private var image: PixelImage?
    @State private var photo: PhotosPickerItem?
    @State private var isImportingFile = false
    @State private var failed = false

    init(editor: Editor) {
        self.editor = editor
        _tileSize = State(initialValue: editor.activeSheet?.tileSize ?? 16)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let image {
                        Image(decorative: image.cgImage, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .listRowBackground(Color(uiColor: UIColor(patternImage: Checkerboard.image)))
                    }
                    TextField("Name", text: $name)
                }
                Section {
                    Stepper(value: $tileSize, in: 4...256, step: 1) { LabeledContent("Tile Size", value: "\(tileSize) px") }
                    if image == nil {
                        Stepper(value: $columns, in: 1...64) { LabeledContent("Columns", value: columns.formatted()) }
                        Stepper(value: $rows, in: 1...64) { LabeledContent("Rows", value: rows.formatted()) }
                    } else {
                        Stepper(value: $spacing, in: 0...16) { LabeledContent("Spacing", value: "\(spacing) px") }
                    }
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                        Label("Choose from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button("Choose from Files", systemImage: "folder") { isImportingFile = true }
                }
            }
            .navigationTitle("Add Sheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(role: .confirm, action: add) }
            }
            .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.image]) { result in
                guard let url = try? result.get() else { return }
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                use(try? Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { use(try? await item.loadTransferable(type: Data.self), name: nil) }
            }
            .alert("The image can’t be opened.", isPresented: $failed) {}
        }
        .presentationDetents([.medium, .large])
    }

    private func use(_ data: Data?, name: String?) {
        guard let image = data.flatMap(PixelImage.init(data:)) else { return failed = true }
        self.image = image
        if let name { self.name = name }
    }

    private func add() {
        let name = name.isEmpty ? String(localized: "Tiles") : name
        if let image {
            let packed = image.removingSpacing(spacing, tileSize: tileSize)
            editor.add(Sheet(name: name, image: packed, tileSize: min(tileSize, packed.width, packed.height)))
        } else {
            editor.add(Sheet(name: name, width: columns * tileSize, height: rows * tileSize, tileSize: tileSize))
        }
        dismiss()
    }
}

/// Changes the name, tile size and dimensions of a sheet.
struct EditSheetView: View {
    let editor: Editor
    let sheet: Sheet
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var tileSize: Int
    @State private var columns: Int
    @State private var rows: Int

    init(editor: Editor, sheet: Sheet) {
        (self.editor, self.sheet) = (editor, sheet)
        _name = State(initialValue: sheet.name)
        _tileSize = State(initialValue: sheet.tileSize)
        _columns = State(initialValue: sheet.columns)
        _rows = State(initialValue: sheet.rows)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Section {
                    Stepper(value: $tileSize, in: 4...256) { LabeledContent("Tile Size", value: "\(tileSize) px") }
                    Stepper(value: $columns, in: 1...128) { LabeledContent("Columns", value: columns.formatted()) }
                    Stepper(value: $rows, in: 1...128) { LabeledContent("Rows", value: rows.formatted()) }
                }
            }
            .onChange(of: tileSize) { _, size in
                // A new tile size divides the same picture differently.
                columns = max(1, sheet.width / size)
                rows = max(1, sheet.height / size)
            }
            .navigationTitle("Edit Sheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        editor.updateSheet(sheet.id, name: name, tileSize: tileSize, columns: columns, rows: rows)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

nonisolated extension PixelImage {
    /// Closes the gaps that some sheets have between tiles.
    func removingSpacing(_ spacing: Int, tileSize: Int) -> PixelImage {
        guard spacing > 0 else { return self }
        let step = tileSize + spacing
        let columns = max(1, (width + spacing) / step), rows = max(1, (height + spacing) / step)
        let packedWidth = columns * tileSize, packedHeight = rows * tileSize
        var out = [RGBA](repeating: .clear, count: packedWidth * packedHeight)
        for y in 0..<packedHeight {
            for x in 0..<packedWidth {
                out[y * packedWidth + x] = self[x / tileSize * step + x % tileSize, y / tileSize * step + y % tileSize]
            }
        }
        return PixelImage(width: packedWidth, height: packedHeight, pixels: out)
    }
}
