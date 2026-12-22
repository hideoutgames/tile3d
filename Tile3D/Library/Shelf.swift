import Observation
import SwiftUI

/// Something saved for later use, stored as a normal project file.
struct ShelfItem: Identifiable, Hashable {
    var name: String
    var url: URL
    var modified: Date
    var isBuiltIn = false

    var id: URL { url }
}

/// A folder of saved projects that the app offers for reuse. The folder is visible in Files, so items can be shared.
@Observable
final class Shelf {
    static let templates = Shelf(folder: "Templates")
    static let objects = Shelf(folder: "Library")

    private(set) var items: [ShelfItem] = []
    private let folder: URL
    @ObservationIgnored private var previews: [URL: (date: Date, image: UIImage)] = [:]

    private init(folder: String) {
        self.folder = URL.documentsDirectory.appending(path: folder, directoryHint: .isDirectory)
        reload()
    }

    func reload() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        items = files.filter { $0.pathExtension == "tile3d" }.map { url in
            let date = (try? url.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            return ShelfItem(name: url.deletingPathExtension().lastPathComponent, url: url, modified: date)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(_ project: Project, name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let wrapper = try ProjectPackage.write(project, preview: Renderer.thumbnail(of: project))
        try wrapper.write(to: freeURL(for: name), options: .atomic, originalContentsURL: nil)
        reload()
    }

    func open(_ item: ShelfItem) throws -> Project { try ProjectPackage.read(FileWrapper(url: item.url)) }

    func rename(_ item: ShelfItem, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != item.name else { return }
        try? FileManager.default.moveItem(at: item.url, to: freeURL(for: name))
        reload()
    }

    func delete(_ item: ShelfItem) {
        try? FileManager.default.removeItem(at: item.url)
        reload()
    }

    func preview(of item: ShelfItem) -> UIImage? {
        if let cached = previews[item.url], cached.date == item.modified { return cached.image }
        guard let image = UIImage(contentsOfFile: item.url.appending(path: ProjectPackage.previewFile).path()) else { return nil }
        previews[item.url] = (item.modified, image)
        return image
    }

    /// A file name that is not taken yet.
    private func freeURL(for name: String) -> URL {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-").replacing(":", with: "-")
        let base = clean.isEmpty ? String(localized: "Untitled") : clean
        var url = folder.appending(path: "\(base).tile3d", directoryHint: .isDirectory), number = 2
        while FileManager.default.fileExists(atPath: url.path()) {
            url = folder.appending(path: "\(base) \(number).tile3d", directoryHint: .isDirectory)
            number += 1
        }
        return url
    }
}

/// Empty models that differ in their sheets.
nonisolated enum BuiltInTemplate: String, CaseIterable, Identifiable, Sendable {
    case empty, colors, blocks

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .empty: "Empty"
        case .colors: "Colors"
        case .blocks: "Blocks"
        }
    }

    var project: Project {
        switch self {
        case .empty:
            return .tileSet()
        case .colors:
            return .starter()
        case .blocks:
            // Four materials with the same layout, so that swapping sheets shows the same tiles in another material.
            let sheets = ["Stone", "Sand", "Marble", "Rock"].compactMap { name -> Sheet? in
                guard let url = Bundle.main.url(forResource: "Blocks \(name)", withExtension: "png"),
                      let image = (try? Data(contentsOf: url)).flatMap(PixelImage.init(data:)) else { return nil }
                return Sheet(name: name, image: image, tileSize: 18)
            }
            guard let first = sheets.first else { return .starter() }
            var project = Project(
                layers: [ModelLayer(name: String(localized: "Layer 1"))], sheets: sheets,
                palette: Array(sheets.flatMap { $0.composite.dominantColors(limit: 8) }.reduce(into: [RGBA]()) { if !$0.contains($1) { $0.append($1) } }))
            project.pixelsPerUnit = first.tileSize
            return project
        }
    }

    /// Some blocks for the picture in the template picker.
    @MainActor var sample: Project {
        let places = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)]
        let tiles: [(sheet: Int, top: SIMD2<Int>, side: SIMD2<Int>)] = switch self {
        case .empty: [(0, SIMD2(0, 0), SIMD2(0, 1)), (0, SIMD2(3, 3), SIMD2(3, 4)), (0, SIMD2(6, 0), SIMD2(6, 1)), (0, SIMD2(0, 0), SIMD2(0, 1))]
        case .colors: [(0, SIMD2(0, 1), SIMD2(0, 2)), (0, SIMD2(5, 1), SIMD2(5, 2)), (0, SIMD2(3, 1), SIMD2(3, 2)), (0, SIMD2(6, 1), SIMD2(6, 2))]
        case .blocks: [(0, SIMD2(3, 1), SIMD2(3, 1)), (1, SIMD2(6, 1), SIMD2(6, 1)), (2, SIMD2(2, 1), SIMD2(2, 1)), (3, SIMD2(3, 0), SIMD2(3, 0))]
        }
        return .sample(project, blocks: zip(places, tiles).map { ($0, $1.sheet, $1.top, $1.side) })
    }
}
