import Foundation

/// Folders with projects that the app offers for reuse. They are visible in Files, so that things can be shared.
enum Shelf {
    static let templates = ProjectStore(folder: .documentsDirectory.appending(path: "Templates", directoryHint: .isDirectory))
    /// The library. It may hold hundreds of objects, and their cards are small.
    static let objects = ProjectStore(folder: .documentsDirectory.appending(path: "Library", directoryHint: .isDirectory), pictureSize: 320)
}

extension Shelf {
    /// What was opened from Files: an object of the library, or a project, which is easy to find again from then on.
    static func item(at url: URL) -> ProjectItem {
        let id = ProjectItem(url: url, modified: .now).id
        return objects.items.first { $0.id == id } ?? ProjectStore.shared.add(url)
    }
}

/// How the cards of projects and objects are sorted.
enum ProjectOrder: String {
    case date, name
}

/// A project that is ready on disk, with a picture of itself, and only needs its place in a folder.
nonisolated struct PackedProject: Sendable {
    let name: String
    let file: URL

    init(name: String, file: URL) { (self.name, self.file) = (name, file) }

    @MainActor init(_ project: Project, name: String) async throws {
        self.name = name
        file = try await Self.write(project, preview: project.isSceneEmpty ? nil : Renderer.picture(of: project))
    }

    @concurrent private static func write(_ project: Project, preview: PixelImage?) async throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).tile3d", directoryHint: .isDirectory)
        try ProjectPackage.write(project, preview: preview).write(to: url, originalContentsURL: nil)
        return url
    }
}

extension ProjectStore {
    /// Adds a project with a picture of itself. Everything that takes time happens in the background.
    @discardableResult
    func save(_ project: Project, name: String) async throws -> ProjectItem {
        try add([await PackedProject(project, name: name)])[0]
    }

    /// Moves finished projects to their places, and lists them in their order as if they had changed at that time.
    @discardableResult
    func add(_ projects: [PackedProject], at date: Date = .now) throws -> [ProjectItem] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var places: [URL] = [], problem: (any Error)?
        for project in projects {
            let place = freeURL(for: project.name)
            do {
                try FileManager.default.moveItem(at: project.file, to: place)
                places.append(place)
            } catch { problem = error }
        }
        let items = insert(places, at: date)
        if let problem { throw problem }
        return items
    }
}
