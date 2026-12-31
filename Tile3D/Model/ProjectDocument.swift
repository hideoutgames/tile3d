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
        /// How many bytes had to be written the last time.
        fileprivate(set) var written = 0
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
        var result = Inventory()
        func write(_ data: Data?, _ path: String) throws {
            let place = url.appending(path: path)
            try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data?.write(to: place)
            result.written += data?.count ?? 0
        }
        try write(project, projectFile)
        try write(saved.preview?.pngData, previewFile)
        try write(saved.tools, toolsFile)
        if !saved.references.isEmpty { try write(encoder.encode(saved.references), "\(referencesFolder)/\(referencesFile)") }
        if !saved.history.isEmpty { try write(encoder.encode(HistoryIndex(saved.history, of: project)), "\(historyFolder)/\(historyFile)") }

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
            /// What its steps are called, as places in the list of names. Those of older versions have none, and neither does -1.
            var names: [Int]?
            /// When its steps were made, in seconds since 1970. Nobody knows that where it is 0.
            var times: [Int]?
            /// From where people looked at the model. Steps of older versions do not know.
            var views: StoredViews?
            var branches: [Branch]?
        }

        /// Other steps that begin at the state that a step keeps.
        struct Branch: Codable {
            var step: Int
            var pages: [Page]
        }

        var version = 1
        /// Every step starts from the one after it, and the last one from this project. Together with any other they make no sense.
        var project: Data
        var past: [Page]
        var future: [Page]
        /// Those that begin at the present state.
        var branches: [[Page]]?
        /// Every name once. There are few of them, and a list with thousands of steps is written with every save.
        var names: [StepName]?

        init(_ history: ProjectHistory, of project: Data) {
            var places: [StepName: Int] = [:], names: [StepName] = []
            func place(_ name: StepName?) -> Int {
                guard let name else { return -1 }
                if let known = places[name] { return known }
                (places[name], names) = (names.count, names + [name])
                return names.count - 1
            }
            func pages(_ steps: ProjectHistory.Steps) -> [Page] {
                steps.pages.map { page in
                    let branches = page.notes.enumerated().flatMap { step, note in note.branches.map { Branch(step: step, pages: pages($0)) } }
                    return Page(
                        id: page.id, count: page.count, names: page.namedNotes.map { place($0.name) }, times: page.notes.map { $0.time.map { Int($0.timeIntervalSince1970) } ?? 0 },
                        views: StoredViews(page.notes.map(\.view)), branches: branches.isEmpty ? nil : branches)
                }
            }
            self.project = Data(SHA256.hash(data: project))
            (past, future) = (pages(history.past), pages(history.future))
            branches = history.branches.isEmpty ? nil : history.branches.map(pages)
            self.names = names
        }

        /// What is known about the steps of a page without looking into it. Older versions only left the time when all of them were saved.
        func notes(of page: Page, saved: Date?, _ steps: ([Page]) -> ProjectHistory.Steps) -> [StepNote] {
            let views = page.views?.views(of: page.count)
            var notes = (0..<page.count).map { step in
                let place = page.names?.count == page.count ? page.names![step] : -1, time = page.times?.count == page.count ? page.times![step] : 0
                return StepNote(
                    name: names.flatMap { $0.indices.contains(place) ? $0[place] : nil }, time: page.times == nil ? saved : time > 0 ? Date(timeIntervalSince1970: TimeInterval(time)) : nil,
                    view: views?[step])
            }
            for branch in page.branches ?? [] where notes.indices.contains(branch.step) {
                let others = steps(branch.pages)
                if !others.isEmpty { notes[branch.step].branches.append(others) }
            }
            return notes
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
            let places = pages.map { folder.appending(path: $0.id.uuidString) }
            let dates = places.map { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
            for (number, page) in pages.enumerated().reversed() {
                // Only looks at the file. It is read when somebody goes back that far.
                guard page.count > 0, let file = try? Data(contentsOf: places[number], options: .mappedIfSafe) else { break }
                // Files that were written at once, such as by a copy, tell nothing about when their steps were made.
                let isOwn = [number - 1, number + 1].filter(dates.indices.contains).allSatisfy { abs((dates[$0] ?? .distantPast).timeIntervalSince(dates[number] ?? .distantPast)) > 1 }
                result.insert(HistoryPage(id: page.id, notes: index.notes(of: page, saved: isOwn ? dates[number] : nil, steps), file: file), at: 0)
            }
            return ProjectHistory.Steps(result)
        }
        return ProjectHistory(past: steps(index.past), future: steps(index.future), branches: (index.branches ?? []).map(steps).filter { !$0.isEmpty })
    }
}
