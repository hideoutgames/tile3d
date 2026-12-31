import PhotosUI
import SwiftUI

/// Creates an empty sheet or brings one in from Photos, Files or the clipboard.
struct AddSheetView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var name = String(localized: "Tiles")
    @State private var grid: SheetGrid
    @State private var columns = 8
    @State private var rows = 8
    @State private var image: PixelImage?
    /// Where the picture is, for as long as it is a file of its own.
    @State private var file: URL?
    @State private var photo: PhotosPickerItem?
    /// What was in a ZIP file, and what is taken from it.
    @State private var packed: PackedPictures?
    @State private var chosen: PackedPictures.Picture?
    @State private var isImportingFile = false
    @State private var failed = false
    @State private var reason = ""

    init(editor: Editor) {
        self.editor = editor
        _grid = State(initialValue: SheetGrid(tileSize: editor.activeSheet?.plainTileSize ?? 16))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SheetPreview(image: image ?? PixelImage(width: columns * grid.tileSize, height: rows * grid.tileSize), grid: grid)
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                }
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) { SourceLabel(title: "Photos", symbol: "photo.on.rectangle") }
                    Button { isImportingFile = true } label: { SourceLabel(title: "Files", symbol: "folder") }
                    PasteControl(look: .capsule, paste: paste)
                        .id(colorScheme)
                        .frame(height: 48)
                        .opacity(PasteControl.hasPicture ? 1 : 0.35)
                        .allowsHitTesting(PasteControl.hasPicture)
                    if image != nil { Button { (image, chosen) = (nil, nil) } label: { SourceLabel(title: "Blank", symbol: "square.dashed") } }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    Group {
                        if let packed {
                            PackedPictureRow(pictures: packed.all, chosen: chosen, choose: choose)
                        } else {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(BuiltInSheet.allCases) { sheet in
                                    ReadySheet(sheet: sheet) {
                                        editor.add(sheet)
                                        dismiss()
                                    }
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    LabeledContent("Name") { TextField("Name", text: $name).multilineTextAlignment(.trailing) }
                    PixelStepper(title: "Tile Size", value: $grid.tileSize, range: 4...256, unit: "px")
                    if image == nil {
                        PixelStepper(title: "Columns", value: $columns, range: 1...64)
                        PixelStepper(title: "Rows", value: $rows, range: 1...64)
                    } else {
                        PixelStepper(title: "Spacing", value: $grid.spacing, range: 0...32, unit: "px")
                        PixelStepper(title: "Margin", value: $grid.margin, range: 0...64, unit: "px")
                    }
                }
            }
            .listSectionSpacing(16)
            .navigationTitle("Add Sheet")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(role: .confirm, action: add) }
            }
            .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.image, .zip]) { result in
                guard let url = try? result.get() else { return }
                if ZipArchive.isArchive(url) { return unpack(url) }
                let access = ScopedAccess(url)
                defer { withExtendedLifetime(access) {} }
                use(try? Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent, in: url)
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { use(try? await item.loadTransferable(type: Data.self), name: nil) }
            }
            .alert("The image can’t be opened.", isPresented: $failed) {} message: { if !reason.isEmpty { Text(reason) } }
        }
        .presentationDetents([.large])
    }

    private func paste(_ providers: [NSItemProvider]) {
        guard let picture = providers.first(where: \.isPicture)?.picture else { return fail() }
        Task { use(await picture.value, name: nil) }
    }

    /// Shows what is in a ZIP file, and takes the first picture of it.
    private func unpack(_ file: URL) {
        Task {
            do {
                let pictures = try await PackedPictures(in: file)
                guard let first = pictures.all.first else { return fail(String(localized: "There is no picture in the ZIP file.")) }
                packed = pictures
                choose(first)
            } catch { fail(error.localizedDescription) }
        }
    }

    private func choose(_ picture: PackedPictures.Picture) {
        use(try? Data(contentsOf: picture.file), name: packed?.title(of: picture), from: picture)
    }

    private func use(_ data: Data?, name: String?, from picture: PackedPictures.Picture? = nil, in file: URL? = nil) {
        guard let image = data.flatMap(PixelImage.init(data:)), max(image.width, image.height) <= Project.largestSheet else { return fail() }
        (self.image, self.file, chosen) = (image, file, picture)
        grid = SheetGrid.guess(for: image)
        if let name { self.name = name }
    }

    private func fail(_ reason: String = "") { (failed, self.reason) = (true, reason) }

    private func add() {
        let name = name.isEmpty ? String(localized: "Tiles") : name
        if let image {
            let packed = grid.pack(image), sheet = Sheet(name: name, image: packed, tileSize: min(grid.tileSize, packed.width, packed.height)), hasGaps = grid.spacing > 0 || grid.margin > 0
            if let file { SheetFiles.shared.note(file, for: sheet.id, cut: hasGaps ? SheetCut(grid: TileGrid(tileSize: grid.tileSize, spacing: grid.spacing, margin: grid.margin)) : nil) }
            editor.add(sheet)
        } else {
            editor.add(Sheet(name: name, width: columns * grid.tileSize, height: rows * grid.tileSize, tileSize: grid.tileSize))
        }
        dismiss()
    }
}

/// The first tiles of a sheet that comes with the app. One tap adds it.
private struct ReadySheet: View {
    let sheet: BuiltInSheet
    let add: () -> Void
    @State private var image: PixelImage?

    var body: some View {
        Button(action: add) {
            VStack(spacing: 6) {
                Color(uiColor: .secondarySystemGroupedBackground)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        if let image { Image(decorative: image.cgImage, scale: 1).interpolation(.none).resizable().aspectRatio(contentMode: .fill) }
                    }
                    .clipShape(.rect(cornerRadius: 14))
                Text(sheet.title).font(.caption).lineLimit(1)
            }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel(Text(sheet.title))
        .task {
            // Four by four tiles are enough to recognize a sheet.
            guard let sheet = sheet.open() else { return }
            let side = min(sheet.tileSize * 4, sheet.width, sheet.height)
            image = sheet.composite.resized(width: side, height: side)
        }
    }
}

struct SourceLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .capsule)
            .contentShape(.capsule)
            .hoverEffect(.highlight)
    }
}

/// A number that can be typed or changed step by step.
struct PixelStepper: View {
    let title: LocalizedStringResource
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit: String?

    private var limited: Binding<Int> { Binding { value } set: { value = min(max($0, range.lowerBound), range.upperBound) } }

    var body: some View {
        Stepper(value: limited, in: range) {
            HStack(spacing: 4) {
                Text(title)
                Spacer()
                NumberField(title, written: String(value), box: CGSize(width: 62, height: 34)) { if let typed = Int($0) { limited.wrappedValue = typed } }
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
            .padding(.trailing, 6)
        }
    }
}

/// A picture with the tiles that it is going to be divided into.
struct SheetPreview: View {
    let image: PixelImage
    let grid: SheetGrid
    /// A texture has no tiles.
    var showsTiles = true
    /// The part that is kept. Everything outside of it looks faded.
    var kept: PixelSize?
    /// Tiles that the model shows.
    var usedTiles: Set<PixelPoint> = []

    var body: some View {
        let picture = Image(decorative: image.cgImage, scale: 1).interpolation(.none)
        let full = PixelSize(width: max(image.width, kept?.width ?? 0), height: max(image.height, kept?.height ?? 0))
        Canvas { context, size in
            let scale = min((size.width - 32) / CGFloat(full.width), (size.height - 32) / CGFloat(full.height))
            let origin = CGPoint(x: (size.width - CGFloat(full.width) * scale) / 2, y: (size.height - CGFloat(full.height) * scale) / 2)
            func rect(_ area: PixelRect) -> CGRect {
                CGRect(x: origin.x + CGFloat(area.x) * scale, y: origin.y + CGFloat(area.y) * scale, width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
            }
            let area = kept.map { PixelRect(x: 0, y: 0, width: $0.width, height: $0.height) } ?? image.bounds
            context.opacity = kept == nil ? 1 : 0.25
            context.draw(picture, in: rect(image.bounds))
            context.opacity = 1
            context.clip(to: Path(rect(area)))
            let square = CGFloat(Checkerboard.side(forTile: grid.tileSize, pointsPerPixel: scale)) * scale
            context.fill(Path(rect(area)), with: .tiledImage(Image(uiImage: Checkerboard.image), origin: rect(area).origin, scale: square / 8))
            context.draw(picture, in: rect(image.bounds))

            let columns = grid.columns(in: area.width), rows = grid.rows(in: area.height)
            guard showsTiles, columns * rows <= 10_000, CGFloat(grid.tileSize) * scale > 2 else { return }
            var tiles = Path(), used = Path()
            for row in 0..<rows {
                for column in 0..<columns {
                    let tile = rect(grid.tile(column: column, row: row))
                    tiles.addRect(tile)
                    if usedTiles.contains(PixelPoint(x: column, y: row)) { used.addRect(tile.insetBy(dx: 1, dy: 1)) }
                }
            }
            // A dark line inside a light one shows on any picture.
            context.stroke(tiles, with: .color(.white.opacity(0.6)), lineWidth: 1.5)
            context.stroke(tiles, with: .color(.black.opacity(0.55)), lineWidth: 0.5)
            context.stroke(used, with: .style(.tint), lineWidth: 2)
        }
        .accessibilityLabel("Preview")
    }
}

/// Changes the name, tile size and dimensions of a sheet.
struct EditSheetView: View {
    let editor: Editor
    let sheet: Sheet
    private let usedTiles: Set<PixelPoint>
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var tileSize: Int
    @State private var columns: Int
    @State private var rows: Int

    init(editor: Editor, sheet: Sheet) {
        (self.editor, self.sheet) = (editor, sheet)
        usedTiles = sheet.isUnwrapped ? [] : editor.project.usedTiles(of: sheet)
        _name = State(initialValue: sheet.name)
        _tileSize = State(initialValue: sheet.tileSize)
        _columns = State(initialValue: sheet.columns)
        _rows = State(initialValue: sheet.rows)
    }

    /// Whether the model would lose some of its texture.
    private var cutsUsedTiles: Bool {
        // Odd leftovers at the edges stay as long as the number of tiles does.
        let width = columns == sheet.width / tileSize ? sheet.width : columns * tileSize, height = rows == sheet.height / tileSize ? sheet.height : rows * tileSize
        return usedTiles.contains { ($0.x + 1) * sheet.tileSize > width || ($0.y + 1) * sheet.tileSize > height }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SheetPreview(
                        image: sheet.composite, grid: SheetGrid(tileSize: tileSize), showsTiles: !sheet.isUnwrapped,
                        kept: sheet.isUnwrapped ? PixelSize(width: sheet.width, height: sheet.height) : PixelSize(width: columns * tileSize, height: rows * tileSize),
                        usedTiles: tileSize == sheet.tileSize ? usedTiles : [])
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                } footer: {
                    if cutsUsedTiles { Label("The model uses tiles that would be cut off.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                Section {
                    LabeledContent("Name") { TextField("Name", text: $name).multilineTextAlignment(.trailing) }
                    // The app itself decides how large a texture is.
                    if !sheet.isUnwrapped {
                        PixelStepper(title: "Tile Size", value: $tileSize, range: 4...256, unit: "px")
                        PixelStepper(title: "Columns", value: $columns, range: 1...max(128, sheet.columns))
                        PixelStepper(title: "Rows", value: $rows, range: 1...max(128, sheet.rows))
                    }
                }
                if !sheet.isUnwrapped { Section { Button("Remove Empty Edges", action: trim) } }
            }
            .onChange(of: tileSize) { _, size in
                // A new tile size divides the same picture differently.
                columns = max(1, sheet.width / size)
                rows = max(1, sheet.height / size)
            }
            .listSectionSpacing(16)
            .navigationTitle("Edit Sheet")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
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
        .presentationDetents([.large])
    }

    /// Leaves just enough tiles for everything that is drawn or used.
    private func trim() {
        let size = sheet.filledSize(keeping: usedTiles)
        columns = max(1, (size.width + tileSize - 1) / tileSize)
        rows = max(1, (size.height + tileSize - 1) / tileSize)
    }
}

nonisolated extension Sheet {
    /// The smallest size that still holds every drawn pixel and some tiles.
    func filledSize(keeping tiles: Set<PixelPoint>) -> PixelSize {
        var size = PixelSize(width: 1, height: 1)
        for tile in tiles { size = PixelSize(width: max(size.width, (tile.x + 1) * tileSize), height: max(size.height, (tile.y + 1) * tileSize)) }
        for layer in layers {
            for y in 0..<height {
                for x in 0..<width where layer.image.pixels[y * width + x].a > 0 { size = PixelSize(width: max(size.width, x + 1), height: max(size.height, y + 1)) }
            }
        }
        return size
    }
}
