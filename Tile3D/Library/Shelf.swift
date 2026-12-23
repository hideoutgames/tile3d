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

    /// Where something has to be renamed, copied and looked up again: the library for its objects, and the main menu for everything else.
    static func store(of item: ProjectItem) -> ProjectStore { objects.items.contains { $0.id == item.id } ? objects : .shared }
}

/// How the cards of projects and objects are sorted.
enum ProjectOrder: String {
    case date, name
}

/// A project that is ready on disk, with a picture of itself, and only needs its place in a folder.
nonisolated struct PackedProject: Sendable {
    let name: String
    let file: URL

    /// Takes a project that came from somewhere else. It is new here, whatever its age.
    init(name: String, file: URL) {
        (self.name, self.file) = (name, file)
        ProjectStore.setModificationDate(.now, of: file)
    }

    /// The project counts as changed at that time, which decides about its place in the list.
    @MainActor init(_ project: Project, name: String, date: Date = .now) async throws {
        self.name = name
        file = try await Self.write(project, preview: project.isSceneEmpty ? nil : Renderer.picture(of: project), date: date)
    }

    @concurrent private static func write(_ project: Project, preview: PixelImage?, date: Date) async throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).tile3d", directoryHint: .isDirectory)
        try ProjectPackage.write(project, preview: preview).write(to: url, originalContentsURL: nil)
        ProjectStore.setModificationDate(date, of: url)
        return url
    }
}

extension ProjectStore {
    /// Adds a project with a picture of itself. Everything that takes time happens in the background.
    @discardableResult
    func save(_ project: Project, name: String) async throws -> ProjectItem {
        try add([await PackedProject(project, name: name)])[0]
    }

    /// Moves finished projects to their places.
    @discardableResult
    func add(_ projects: [PackedProject]) throws -> [ProjectItem] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var places: [URL] = [], problem: (any Error)?
        for project in projects {
            let place = freeURL(for: project.name)
            do {
                try FileManager.default.moveItem(at: project.file, to: place)
                places.append(place)
            } catch { problem = error }
        }
        let items = insert(places)
        if let problem { throw problem }
        return items
    }
}
