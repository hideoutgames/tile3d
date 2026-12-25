import SwiftUI

/// A picture that is about to become a tile sheet, with a first guess at its grid.
nonisolated struct SheetPicture: Hashable, Sendable {
    let id = UUID()
    var name: String
    var image: PixelImage
    var grid: TileGrid
    /// How many times larger it was in its file.
    var scale = 1
    var file: URL?

    static func == (a: SheetPicture, b: SheetPicture) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    @concurrent static func read(_ url: URL) async -> SheetPicture? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        var picture = await read(try? Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
        picture?.file = url
        return picture
    }

    @concurrent static func read(_ data: Data?, name: String) async -> SheetPicture? {
        guard let found = data.flatMap(PixelImage.init(data:)), case let image = found.withoutEnlargement,
              image.width >= TileGrid.sizes.lowerBound, image.height >= TileGrid.sizes.lowerBound else { return nil }
        return SheetPicture(name: name, image: image, grid: TileGrid(recognizing: image), scale: found.width / image.width)
    }

    /// A new project that uses the picture as its sheet, and follows its file.
    @MainActor func start(links: SheetFiles? = nil) -> NewProject {
        let sheet = Sheet(name: name.isEmpty ? String(localized: "Tiles") : name, image: grid.pack(image), tileSize: grid.tileSize)
        if let file { (links ?? .shared).note(file, for: sheet.id, cut: SheetCut(scale: scale, grid: grid)) }
        return NewProject(project: .starter(sheet).withFirstCube(), name: name)
    }
}

/// Shows how a picture will be cut into tiles, before a model is made with it.
struct SheetSetup: View {
    @State var picture: SheetPicture
    let create: (SheetPicture) -> Void

    private var largest: Int { min(picture.image.width, picture.image.height, TileGrid.sizes.upperBound) }

    var body: some View {
        VStack(spacing: 0) {
            GridPreview(image: picture.image, grid: picture.grid)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary.opacity(0.4))
            controls
        }
        .navigationTitle("From Image")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { create(picture) }
            }
        }
    }

    private var controls: some View {
        Form {
            TextField("Name", text: $picture.name)
            Section {
                Stepper(value: $picture.grid.tileSize, in: TileGrid.sizes.lowerBound...max(largest, TileGrid.sizes.lowerBound)) {
                    LabeledContent("Tile Size") {
                        Menu("\(picture.grid.tileSize) px") {
                            Picker("Tile Size", selection: $picture.grid.tileSize) {
                                ForEach([8, 16, 18, 24, 32, 48, 64, 128].filter { $0 <= largest }, id: \.self) { Text("\($0) px").tag($0) }
                            }
                        }
                        .monospacedDigit()
                    }
                }
                Stepper(value: $picture.grid.spacing, in: 0...16) { LabeledContent("Spacing", value: "\(picture.grid.spacing) px") }
                Stepper(value: $picture.grid.margin, in: 0...16) { LabeledContent("Margin", value: "\(picture.grid.margin) px") }
            }
        }
        .frame(height: 316)
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// A sheet with the outline of every tile on top.
private struct GridPreview: View {
    let image: PixelImage
    let grid: TileGrid

    var body: some View {
        GeometryReader { geometry in
            let scale = min((geometry.size.width - 48) / CGFloat(image.width), (geometry.size.height - 48) / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            Image(decorative: image.cgImage, scale: 1)
                .resizable()
                .interpolation(scale >= 1 ? .none : .medium)
                .background { Image(uiImage: Checkerboard.image).resizable(resizingMode: .tile) }
                .overlay { TileLines(grid: grid, columns: grid.columns(in: image.width), rows: grid.columns(in: image.height), scale: scale) }
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .accessibilityElement()
        .accessibilityLabel("Tile Sheet")
        .accessibilityValue("\(grid.columns(in: image.width)) by \(grid.columns(in: image.height))")
    }
}

private struct TileLines: View {
    let grid: TileGrid
    let columns: Int
    let rows: Int
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            let step = CGFloat(grid.tileSize + grid.spacing) * scale, tile = CGFloat(grid.tileSize) * scale, margin = CGFloat(grid.margin) * scale
            // Whatever lies between the tiles gets lost, so it is dimmed.
            var lost = Path(CGRect(origin: .zero, size: size)), lines = Path()
            for row in 0..<rows {
                for column in 0..<columns {
                    let cell = CGRect(x: margin + CGFloat(column) * step, y: margin + CGFloat(row) * step, width: tile, height: tile)
                    lost.addRect(cell)
                    lines.addRect(cell)
                }
            }
            context.fill(lost, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
            context.stroke(lines, with: .color(.black.opacity(0.5)), lineWidth: tile > 14 ? 2 : 1)
            context.stroke(lines, with: .color(.white), lineWidth: tile > 14 ? 1 : 0.5)
        }
        .allowsHitTesting(false)
    }
}
