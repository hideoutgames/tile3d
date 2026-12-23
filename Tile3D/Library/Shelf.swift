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
    static let templates = Shelf(folder: .documentsDirectory.appending(path: "Templates", directoryHint: .isDirectory))
    static let objects = Shelf(folder: .documentsDirectory.appending(path: "Library", directoryHint: .isDirectory))

    private(set) var items: [ShelfItem] = []
    private let folder: URL
    @ObservationIgnored private var previews: [URL: (date: Date, image: UIImage)] = [:]

    init(folder: URL) {
        self.folder = folder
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
        guard let image = UIImage(contentsOfFile: item.url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)) else { return nil }
        previews[item.url] = (item.modified, image)
        return image
    }

    /// A file name that is not taken yet.
    private func freeURL(for name: String) -> URL {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-").replacing(":", with: "-")
        let base = clean.isEmpty ? String(localized: "Untitled") : clean
        var url = folder.appending(path: "\(base).tile3d", directoryHint: .isDirectory), number = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) \(number).tile3d", directoryHint: .isDirectory)
            number += 1
        }
        return url
    }
}
