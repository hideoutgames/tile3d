import SwiftUI
import UniformTypeIdentifiers

/// What an export of a model or of sheets depends on, so that it can be done again later.
nonisolated struct ExportOrder: Codable, Equatable, Sendable {
    var kind: ExportKind
    /// The name of the project. A copy of it has another one, and never touches the files of the first.
    var name: String
    var destination: ModelDestination
    var settings: ModelSettings
    var subject: ExportSubject
    var skippedSheets: Set<UUID>
}

/// Remembers on this device into which folder a project is exported. The project itself only has a number for it, because it may be given away.
@Observable
final class ExportPlaces {
    static let shared = ExportPlaces(defaults: .standard)

    struct Place: Codable, Identifiable {
        let id: UUID
        /// The name of the folder.
        var name: String
        fileprivate var bookmark: Data
        /// What each project has put there, by its name.
        fileprivate(set) var projects: [String: Exports] = [:]
    }

    struct Exports: Codable {
        /// No other file is ever replaced without asking.
        fileprivate(set) var files: Set<String> = []
        fileprivate(set) var last: ExportOrder?
    }

    private static let key = "exportPlaces", most = 100
    @ObservationIgnored private let defaults: UserDefaults
    /// The latest ones come last.
    private var places: [Place] {
        didSet { defaults.set(try? JSONEncoder().encode(places), forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        places = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
    }

    func place(_ id: UUID?) -> Place? { places.last { $0.id == id } }

    /// Returns the number of the place, or nil when nothing can be kept there.
    func add(_ folder: URL) -> UUID? {
        guard let bookmark = folder.scopedBookmark else { return nil }
        // Somebody may choose the same one for another project, or once more.
        let known = places.first { $0.name == folder.lastPathComponent && $0.url?.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path }
        var place = known ?? Place(id: UUID(), name: folder.lastPathComponent, bookmark: bookmark)
        place.bookmark = bookmark
        places = (places.filter { $0.id != place.id } + [place]).suffix(Self.most)
        return place.id
    }

    private func folder(of id: UUID) throws -> URL {
        guard let index = places.lastIndex(where: { $0.id == id }) else { throw ExportPlaceError.folderIsGone("") }
        var isOld = false
        guard let url = try? URL(resolvingBookmarkData: places[index].bookmark, bookmarkDataIsStale: &isOld) else { throw ExportPlaceError.folderIsGone(places[index].name) }
        if isOld, let bookmark = url.scopedBookmark { places[index].bookmark = bookmark }
        if places[index].name != url.lastPathComponent { places[index].name = url.lastPathComponent }
        return url
    }

    /// The names of those files that would replace something else that this project has not put there.
    func strangers(among files: [URL], in id: UUID, for project: String) async throws -> [String] {
        let folder = try folder(of: id), known = place(id)?.projects[project]?.files ?? []
        return await Self.different(files.filter { !known.contains($0.lastPathComponent) }, in: folder)
    }

    /// Puts finished files into the folder, where they take the place of those from before. Returns where they are, and whether any is different now.
    func write(_ files: [URL], to id: UUID, as order: ExportOrder) async throws -> (files: [URL], isNew: Bool) {
        let result = try await Self.copy(files, into: folder(of: id))
        if let index = places.lastIndex(where: { $0.id == id }) {
            var exports = places[index].projects[order.name] ?? Exports()
            exports.files.formUnion(files.map(\.lastPathComponent))
            exports.last = order
            places[index].projects[order.name] = exports
        }
        return result
    }

    /// Links to files in the folder can only be made while it is open.
    func open(_ id: UUID, _ body: () async -> Void) async {
        let access = (try? folder(of: id)).map(ScopedAccess.init)
        defer { withExtendedLifetime(access) {} }
        await body()
    }

    @concurrent private nonisolated static func different(_ files: [URL], in folder: URL) async -> [String] {
        let access = ScopedAccess(folder)
        defer { withExtendedLifetime(access) {} }
        let others = files.filter { file in
            let there = folder.appending(path: file.lastPathComponent)
            return FileManager.default.fileExists(atPath: there.path(percentEncoded: false)) && (try? Data(contentsOf: there)) != (try? Data(contentsOf: file))
        }
        return others.map(\.lastPathComponent)
    }

    @concurrent private nonisolated static func copy(_ files: [URL], into folder: URL) async throws -> (files: [URL], isNew: Bool) {
        let access = ScopedAccess(folder)
        defer { withExtendedLifetime(access) {} }
        var written: [URL] = [], isNew = false
        for file in files {
            let data = try Data(contentsOf: file), target = folder.appending(path: file.lastPathComponent)
            written.append(target)
            // Another app would take everything in again for nothing.
            if (try? Data(contentsOf: target)) == data { continue }
            var problem: NSError?, failure: (any Error)?
            NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &problem) { url in
                do { try data.write(to: url, options: .atomic) } catch { failure = error }
            }
            if let error = failure ?? problem { throw error }
            isNew = true
        }
        return (written, isNew)
    }
}

private extension ExportPlaces.Place {
    var url: URL? {
        var isOld = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isOld)
    }
}

nonisolated enum ExportPlaceError: LocalizedError {
    case folderIsGone(String)

    var errorDescription: String? {
        switch self {
        case .folderIsGone(let name): name.isEmpty ? String(localized: "The folder is gone. Choose another one.") : String(localized: "The folder “\(name)” is gone. Choose another one.")
        }
    }
}

extension Editor {
    /// Does the last export into the folder once more, with the model the way it is now. What the Export panel shows has nothing to do with it.
    func exportAgain(_ project: String) {
        guard repeatedExport?.isWorking != true, let order = lastExport(of: project) else { return }
        let export = ExportController(editor: self, order: order)
        repeatedExport = export
        export.start(named: order.name)
    }

    /// Nil when this project has not been exported into its folder yet.
    func lastExport(of project: String) -> ExportOrder? { ExportPlaces.shared.place(exportPlace)?.projects[project]?.last }
}

/// One tap, and the app that has the model gets it the way it is now.
struct ExportAgainButton: View {
    static let symbol = "arrow.up.folder"
    let editor: Editor
    let name: String

    var body: some View {
        // Most of them are done right away.
        let takesLonger = editor.repeatedExport.map { $0.work != .none } ?? false
        Button { editor.exportAgain(name) } label: {
            Label { Text("Export Again") } icon: { if takesLonger { ProgressView() } else { Image(systemName: Self.symbol) } }
        }
    }
}

extension View {
    /// Files that a project has not written itself are only replaced after a yes.
    func asksToReplace(_ export: ExportController?) -> some View {
        let files = export?.strangers ?? [], folder = ExportPlaces.shared.place(export?.editor.exportPlace)?.name ?? ""
        return alertInTurn(
            Text(files.count == 1 ? "Replace “\(files[0])”?" : "Replace \(files.count) Files?"),
            isPresented: Binding { export?.asksAboutStrangers ?? false } set: { export?.asksAboutStrangers = $0 }, presenting: export
        ) { export in
            Button("Cancel", role: .cancel) {}
            Button("Replace", role: .destructive) { export.replaceStrangers() }
        } message: { _ in
            Text(files.count == 1 ? "“\(folder)” already has a file with this name." : "“\(folder)” already has files with these names.")
        }
    }
}

/// Where the files go: to the share sheet, or always into the same folder.
struct ExportPlaceRow: View {
    let editor: Editor
    @State private var isChoosing = false

    var body: some View {
        let place = ExportPlaces.shared.place(editor.exportPlace)
        HStack {
            Text("Save to")
            Spacer()
            Menu {
                Picker("Save to", selection: Binding { place?.id } set: { editor.exportPlace = $0 }) {
                    Text("Ask Every Time").tag(UUID?.none)
                    if let place { Text(place.name).tag(Optional(place.id)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button("Choose Folder", systemImage: "folder") { isChoosing = true }
            } label: {
                HStack(spacing: 6) {
                    if place != nil { Image(systemName: "folder") }
                    Text(place?.name ?? String(localized: "Ask Every Time")).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
        }
        .frame(minHeight: 44)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if let folder = try? result.get(), let id = ExportPlaces.shared.add(folder) { editor.exportPlace = id }
        }
    }
}
