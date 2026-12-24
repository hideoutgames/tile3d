import Foundation
import Observation

/// Brings 3D files into the library while people go on with something else.
@Observable
final class LibraryImport {
    static let shared = LibraryImport(into: Shelf.objects)

    /// What people have to know when something did not work.
    struct Report: Equatable {
        var title: String
        var message = ""
    }

    struct Failure: Equatable {
        var file: String
        var reason: String
    }

    private(set) var isRunning = false
    /// Most imports are over before anyone could read how far they are.
    private(set) var isSlow = false
    /// How many files were found so far, and how many of them are done.
    private(set) var total = 0
    private(set) var done = 0
    /// What people want to see: the first object of an import, or one that they have just saved.
    private(set) var arrival: ProjectItem.ID?
    /// What people should know about a model that did come in, such as that its texture is missing. It is there for a while after an import.
    private(set) var note: String?
    /// They wait until somebody can see them.
    private(set) var reports: [Report] = []

    typealias Finder = @Sendable ([URL]) async -> [ModelSource]
    typealias Reader = @Sendable (ModelSource) async throws -> ImportedModel

    @ObservationIgnored private let library: ProjectStore
    @ObservationIgnored private let find: Finder
    @ObservationIgnored private let read: Reader
    /// Counts up with every import, so that a stopped one notices.
    @ObservationIgnored private var run = 0
    /// Files that nobody has looked into yet.
    @ObservationIgnored private var arrived: [URL] = []
    /// What keeps the files readable until the end.
    @ObservationIgnored private var access: [AnyObject] = []
    @ObservationIgnored private var search: Task<(found: [ModelSource], failures: [Failure]), Never>?
    @ObservationIgnored private var waiting: [ModelSource] = []
    @ObservationIgnored private var working: [(source: ModelSource, task: Task<(project: PackedProject, note: String?), any Error>)] = []
    @ObservationIgnored private var finished: [PackedProject] = []
    /// When the next object counts as changed. Each one is a little older than the one before, so they line up behind the first one, and
    /// no card moves again once it is there.
    @ObservationIgnored private var date = Date.now
    @ObservationIgnored private var failures: [Failure] = []
    /// The first thing that is missing. What helps against it helps against all others.
    @ObservationIgnored private var firstNote: String?

    /// How many files are read at the same time.
    private static let width = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 1), 4)

    init(into library: ProjectStore, find: @escaping Finder = ModelImport.sources, read: @escaping Reader = ModelImport.read) {
        (self.library, self.find, self.read) = (library, find, read)
    }

    // MARK: Importing

    /// Imports files, and everything in folders. They may lie in a folder that only exists for them.
    func add(_ urls: [URL], in folder: TemporaryFolder? = nil) {
        guard !urls.isEmpty else { return }
        arrived += urls
        access += folder.map { [$0] } ?? urls.map(ScopedAccess.init)
        guard !isRunning else { return }
        run += 1
        (isRunning, isSlow, total, done, arrival, failures, date) = (true, false, 0, 0, nil, [], .now)
        (note, firstNote) = (nil, nil)
        Task { [run] in await work(run) }
        Task { [run] in
            try? await Task.sleep(for: .milliseconds(500))
            if run == self.run { isSlow = isRunning }
        }
    }

    /// Imports what somebody has chosen.
    func add(_ choice: Result<[URL], any Error>) {
        do { add(try choice.get()) } catch { report(String(localized: "The files can’t be opened."), error) }
    }

    /// What is in the library already stays there.
    func stop() {
        guard isRunning else { return }
        run += 1
        search?.cancel()
        for (_, task) in working { task.cancel() }
        (arrived, search, waiting, working) = ([], nil, [], [])
        end()
    }

    private func work(_ run: Int) async {
        let clock = ContinuousClock()
        var lastArrival: ContinuousClock.Instant?
        while !(arrived.isEmpty && waiting.isEmpty && working.isEmpty) {
            if !arrived.isEmpty {
                let files = arrived
                arrived = []
                let search = Task { await sources(in: files) }
                self.search = search
                let (found, problems) = await search.value
                guard run == self.run else { return }
                // It would hold on to all files that were unpacked.
                self.search = nil
                failures += problems
                total += found.count
                waiting += found
            }
            while working.count < Self.width, !waiting.isEmpty {
                let source = waiting.removeFirst()
                working.append((source, Task { [read, date] in
                    let model = try await Self.model(from: source, read: read)
                    return (try await PackedProject(model.project, name: model.name, date: date), model.note)
                }))
                date.addTimeInterval(-0.00001)
            }
            if let (source, task) = working.first {
                let result = await task.result
                guard run == self.run else { return }
                working.removeFirst()
                done += 1
                switch result {
                case .success(let model):
                    finished.append(model.project)
                    firstNote = firstNote ?? model.note
                case .failure(let error): failures.append(Failure(file: source.file.lastPathComponent, reason: error.localizedDescription))
                }
            }
            // Older cards make room for the new ones. That is only pleasant to look at when it does not happen all the time.
            if lastArrival.map({ $0.duration(to: clock.now) > .milliseconds(250) }) ?? true, !finished.isEmpty {
                deliver()
                lastArrival = clock.now
            }
        }
        end()
    }

    /// Everything that is in some files, folders and ZIP files, in the order of the names, and what could not be opened.
    private func sources(in urls: [URL]) async -> (found: [ModelSource], failures: [Failure]) {
        var files: [URL] = [], rooms: [TemporaryFolder] = [], failures: [Failure] = []
        for url in urls {
            guard ZipArchive.isArchive(url) else {
                files.append(url)
                continue
            }
            do {
                let (folder, room) = try await ZipArchive.unpack(url)
                files.append(folder)
                rooms.append(room)
            } catch { failures.append(Failure(file: url.lastPathComponent, reason: error.localizedDescription)) }
        }
        let others = files.filter { $0.pathExtension != "tile3d" }
        var found = others.isEmpty ? [] : await find(others)
        found += await Self.objects(in: files)
        for index in found.indices { found[index].access += rooms }
        if found.isEmpty, failures.isEmpty { failures = urls.map { Failure(file: $0.lastPathComponent, reason: String(localized: "There is no 3D model in it.")) } }
        return (found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, failures)
    }

    /// Objects of this app that somebody has shared, on their own or in folders. They are ready already.
    @concurrent private nonisolated static func objects(in urls: [URL]) async -> [ModelSource] {
        urls.flatMap { url -> [ModelSource] in
            let access = ScopedAccess(url)
            guard url.pathExtension != "tile3d" else { return [ModelSource(file: url, access: [access])] }
            guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
            return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "tile3d" }.map { ModelSource(file: $0, access: [access]) }
        }
    }

    private static func model(from source: ModelSource, read: Reader) async throws -> ImportedModel {
        guard source.file.pathExtension == "tile3d" else {
            let model = try await read(source)
            // Whoever brings a map along wants to go on with it, and only Level mode can change one.
            if MapImport.isMap(source.file) { CanvasSettings.shared.showsLevels = true }
            return model
        }
        guard let project = try? await ProjectPackage.load(source.file) else { throw ImportError.unreadable }
        return ImportedModel(name: source.name, project: project)
    }

    private func deliver() {
        guard !finished.isEmpty else { return }
        do {
            let items = try library.add(finished)
            arrival = arrival ?? items.first?.id
        } catch {
            failures += finished.filter { FileManager.default.fileExists(atPath: $0.file.path(percentEncoded: false)) }.map { Failure(file: $0.name, reason: error.localizedDescription) }
        }
        finished = []
    }

    private func end() {
        deliver()
        report(failures)
        (isRunning, isSlow, access, note) = (false, false, [], firstNote)
        guard note != nil else { return }
        Task { [run] in
            try? await Task.sleep(for: .seconds(Self.noteTime))
            if run == self.run { note = nil }
        }
    }

    /// How long people need to read a note.
    static let noteTime = 7.0

    /// Saves an object in the background, and shows people where it is.
    func save(_ project: Project, name: String) async throws { arrival = try await library.save(project, name: name).id }

    /// Reads files without putting them into the library. Gives up right away when there are too many.
    func models(in files: [URL], limit: Int) async -> [ImportedModel]? {
        var models: [ImportedModel] = [], (sources, failures) = await sources(in: files)
        guard sources.count <= limit else { return nil }
        for source in sources {
            do { models.append(try await Self.model(from: source, read: read)) } catch {
                failures.append(Failure(file: source.file.lastPathComponent, reason: error.localizedDescription))
            }
        }
        report(failures)
        return models
    }

    // MARK: Reports

    func report(_ title: String, _ error: any Error) { reports.append(Report(title: title, message: error.localizedDescription)) }

    func report(_ failures: [Failure]) { if !failures.isEmpty { reports.append(Report(failures)) } }

    /// Hands the next report to whoever shows it.
    func takeReport() -> Report? { reports.isEmpty ? nil : reports.removeFirst() }
}

extension LibraryImport.Report {
    /// Names the files that have the same reason in common together, and never all of a hundred.
    init(_ failures: [LibraryImport.Failure]) {
        guard failures.count > 1 else {
            self.init(title: String(localized: "“\(failures.first?.file ?? "")” can’t be imported."), message: failures.first?.reason ?? "")
            return
        }
        var reasons: [String] = []
        for failure in failures where !reasons.contains(failure.reason) { reasons.append(failure.reason) }
        let groups = reasons.map { reason in
            var files = failures.filter { $0.reason == reason }.map(\.file)
            if files.count > 6 { files = files.prefix(5) + [String(localized: "\(files.count - 5) more")] }
            return "\(reason)\n\(files.formatted(.list(type: .and)))"
        }
        self.init(title: String(localized: "\(failures.count) files can’t be imported."), message: groups.joined(separator: "\n\n"))
    }
}
