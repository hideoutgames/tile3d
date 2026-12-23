import CryptoKit
import Foundation
import Observation
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let tile3DProject = UTType(exportedAs: "no.hideout.tile3d.project", conformingTo: .package)
}

/// Holds the project that a window shows, with everything that belongs to it.
@Observable
final class ProjectDocument {
    var project: Project
    /// Every step that led here.
    @ObservationIgnored var history = ProjectHistory()
    /// How the tools were left when the project was saved.
    @ObservationIgnored var tools: ToolMemory?
    /// Pictures to build from. They belong to the project, but not to the model.
    var references: [Reference] = []

    init(project: Project) { self.project = project }
}

/// What gets written to disk.
nonisolated struct SavedProject: Sendable {
    var project: Project
    var preview: PixelImage?
    /// A `ToolMemory`, ready to be written.
    var tools: Data?
    var references: [Reference] = []
    var history = ProjectHistory()
}

/// The folder that a project is saved as: a JSON file, one PNG per pixel layer, a preview picture, how the tools were left, pictures to
/// build from, and the history.
nonisolated enum ProjectPackage {
    static let projectFile = "Project.json"
    static let previewFile = "Preview.png"
    static let toolsFile = "Tools.json"
    private static let imagesFolder = "Images"
    private static let referencesFolder = "References"
    private static let referencesFile = "References.json"
    private static let historyFolder = "History"
    private static let historyFile = "History.json"

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    // MARK: New packages

    /// A package without a history, for new projects, templates and the library.
    static func write(_ project: Project, preview: PixelImage? = nil) throws -> FileWrapper {
        var images: [String: FileWrapper] = [:]
        for layer in project.sheets.flatMap(\.bitmaps) {
            images["\(layer.id.uuidString).png"] = FileWrapper(regularFileWithContents: layer.image.pngData)
        }
        var files = [
            projectFile: FileWrapper(regularFileWithContents: try encoder.encode(project)),
            imagesFolder: FileWrapper(directoryWithFileWrappers: images)
        ]
        if let preview { files[previewFile] = FileWrapper(regularFileWithContents: preview.pngData) }
        return FileWrapper(directoryWithFileWrappers: files)
    }

    static func read(_ wrapper: FileWrapper) throws -> Project {
        guard let data = wrapper.fileWrappers?[projectFile]?.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var project = try JSONDecoder().decode(Project.self, from: data)
        let images = wrapper.fileWrappers?[imagesFolder]?.fileWrappers ?? [:]
        for sheet in project.sheets.indices {
            let width = project.sheets[sheet].width, height = project.sheets[sheet].height
            project.sheets[sheet].updateBitmaps { layer in
                let file = images["\(layer.id.uuidString).png"]?.regularFileContents
                let image = file.flatMap(PixelImage.init(data:)) ?? PixelImage(width: width, height: height)
                layer.image = image.width == width && image.height == height ? image : image.resized(width: width, height: height)
            }
        }
        return project
    }

    // MARK: Open projects

    /// Large files that are on disk already. The next time a project is saved, those that are still the same are not written again.
    struct Inventory: Sendable {
        fileprivate var stamps: [String: Stamp] = [:]
    }

    fileprivate enum Version: Hashable, Sendable { case revision(Revision), id(UUID) }

    /// What a file holds, and how to tell that nobody has replaced it since.
    fileprivate struct Stamp: Equatable, Sendable {
        var version: Version
        var size: Int?
        var modified: Date?

        init(_ version: Version, at url: URL) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            (self.version, size, modified) = (version, values?.fileSize, values?.contentModificationDate)
        }
    }

    /// A large file that always has the same content for the same version.
    private struct Part {
        var path: String
        var version: Version
        var content: () throws -> Data
    }

    private static func parts(of saved: SavedProject) -> [Part] {
        saved.project.sheets.flatMap(\.bitmaps).map { layer in
            Part(path: "\(imagesFolder)/\(layer.id.uuidString).png", version: .revision(layer.image.revision)) { layer.image.pngData }
        } + saved.references.map { reference in
            Part(path: "\(referencesFolder)/\(reference.id.uuidString)", version: .id(reference.id)) { reference.picture }
        } + saved.history.pages.map { page in
            Part(path: "\(historyFolder)/\(page.id.uuidString)", version: .id(page.id)) { try page.packed() }
        }
    }

    /// Writes everything into a new folder. Whatever has not changed since the last time is taken from the old one, which costs nothing.
    static func write(_ saved: SavedProject, to url: URL, reusing inventory: Inventory = Inventory(), from old: URL? = nil) throws -> Inventory {
        let files = FileManager.default, project = try encoder.encode(saved.project)
        func write(_ data: Data?, _ path: String) throws {
            let place = url.appending(path: path)
            try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data?.write(to: place)
        }
        try write(project, projectFile)
        try write(saved.preview?.pngData, previewFile)
        try write(saved.tools, toolsFile)
        if !saved.references.isEmpty { try write(encoder.encode(saved.references), "\(referencesFolder)/\(referencesFile)") }
        if !saved.history.isEmpty { try write(encoder.encode(HistoryIndex(saved.history, of: project)), "\(historyFolder)/\(historyFile)") }

        var result = Inventory()
        for part in parts(of: saved) {
            let place = url.appending(path: part.path)
            if let source = old?.appending(path: part.path), let stamp = inventory.stamps[part.path], stamp == Stamp(part.version, at: source) {
                try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Some places cannot do this, and then the file is written after all.
                if (try? files.linkItem(at: source, to: place)) == nil { try write(part.content(), part.path) }
            } else {
                try write(part.content(), part.path)
            }
            result.stamps[part.path] = Stamp(part.version, at: place)
        }
        return result
    }

    static func open(_ url: URL) throws -> (saved: SavedProject, inventory: Inventory) {
        let wrapper = try FileWrapper(url: url), files = wrapper.fileWrappers ?? [:]
        var saved = SavedProject(project: try read(wrapper), tools: files[toolsFile]?.regularFileContents, references: references(in: files))
        saved.history = history(in: url, of: files[projectFile]?.regularFileContents ?? Data())
        var inventory = Inventory()
        for part in parts(of: saved) { inventory.stamps[part.path] = Stamp(part.version, at: url.appending(path: part.path)) }
        return (saved, inventory)
    }

    /// Pictures that cannot be read are no reason to refuse a project.
    private static func references(in files: [String: FileWrapper]) -> [Reference] {
        guard let files = files[referencesFolder]?.fileWrappers, let list = files[referencesFile]?.regularFileContents,
              let references = try? JSONDecoder().decode([Reference].self, from: list) else { return [] }
        return references.compactMap { reference in
            files[reference.id.uuidString]?.regularFileContents.map { picture in
                var reference = reference
                reference.picture = picture
                return reference
            }
        }
    }

    // MARK: History

    /// Tells in which order the pages of a history follow each other.
    private struct HistoryIndex: Codable {
        struct Page: Codable {
            var id: UUID
            var count: Int
        }

        var version = 1
        /// Every step starts from the one after it, and the last one from this project. Together with any other they make no sense.
        var project: Data
        var past: [Page]
        var future: [Page]

        init(_ history: ProjectHistory, of project: Data) {
            self.project = Data(SHA256.hash(data: project))
            past = history.past.pages.map { Page(id: $0.id, count: $0.count) }
            future = history.future.pages.map { Page(id: $0.id, count: $0.count) }
        }
    }

    /// Empty when there is none, or when it belongs to another state of the project.
    private static func history(in url: URL, of project: Data) -> ProjectHistory {
        let folder = url.appending(path: historyFolder)
        guard let data = try? Data(contentsOf: folder.appending(path: historyFile)), let index = try? JSONDecoder().decode(HistoryIndex.self, from: data),
              index.version == 1, index.project == Data(SHA256.hash(data: project)) else { return ProjectHistory() }
        /// Older steps are of no use without the newer ones between them and the project.
        func steps(_ pages: [HistoryIndex.Page]) -> ProjectHistory.Steps {
            var result: [HistoryPage] = []
            for page in pages.reversed() {
                // Only looks at the file. It is read when somebody goes back that far.
                guard page.count > 0, let file = try? Data(contentsOf: folder.appending(path: page.id.uuidString), options: .mappedIfSafe) else { break }
                result.insert(HistoryPage(id: page.id, count: page.count, file: file), at: 0)
            }
            return ProjectHistory.Steps(result)
        }
        return ProjectHistory(past: steps(index.past), future: steps(index.future))
    }
}
