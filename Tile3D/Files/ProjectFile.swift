import Synchronization
import UIKit

/// A project on disk that is open in the editor. It saves by itself.
///
/// The system reads and writes on threads of its own. Everything stored here either belongs to the main actor or is safe to share.
nonisolated final class ProjectFile: UIDocument, @unchecked Sendable {
    @MainActor let document: ProjectDocument
    /// Called when another device or app has changed the file, after the change has arrived.
    @MainActor var changedOutside: (() -> Void)?
    /// Called with what went wrong, or with nil as soon as everything is safe on disk again.
    @MainActor var saveEnded: ((SaveProblem?) -> Void)?
    /// Called with a new picture for the main menu, before the project is on disk with it.
    @MainActor var drewPicture: ((PixelImage) -> Void)?
    /// Called when another device has changed the project at the same time. Its version has become a project of its own.
    @MainActor var foundConflict: ((SavedConflict) -> Void)?

    /// How the tools are right now, and the history that belongs to the project right now. Only the editor knows both.
    @MainActor var currentTools: (() -> ToolMemory?)?
    @MainActor var currentHistory: (() -> ProjectHistory)?

    private let loaded = Mutex<SavedProject?>(nil)
    /// What is on disk, and what will be after the project has been saved.
    private let inventory = Mutex((now: ProjectPackage.Inventory(), next: ProjectPackage.Inventory()))
    /// What the file looked like from outside after this document has read or saved it.
    private let known = Mutex(FileLook())
    /// The pictures to build from as they are on disk.
    @MainActor private var savedReferences: [Reference] = []
    /// The file on disk has no picture for the main menu yet.
    @MainActor private var needsPicture = false
    @MainActor private var isLeaving = false
    /// Drawn ahead when a project closes, because the main menu comes back at the same time and must not wait for it.
    @MainActor private var picture: PixelImage?
    private let access: ScopedAccess
    private let lastError = Mutex<(any Error)?>(nil)
    /// Counts how often the system came as far as writing, whether that worked or not.
    @MainActor private var attempts = 0
    /// How many times the project is being saved right now, and what has to wait until the file is in its new place.
    @MainActor private var savesRunning = 0
    @MainActor private var waiting: [() -> Void]?

    /// Holds an empty project until it is opened, unless there is a document already.
    @MainActor init(_ url: URL, document: ProjectDocument? = nil) {
        self.document = document ?? ProjectDocument(project: Project(layers: [], sheets: [], palette: []))
        access = ScopedAccess(url)
        super.init(fileURL: url)
    }

    // MARK: Opening and closing

    /// Reads the project. Returns false when that is not possible.
    @MainActor func openProject() async -> Bool {
        guard await withCheckedContinuation({ answer in open { answer.resume(returning: $0) } }) else { return false }
        takeLoadedProject()
        return true
    }

    /// Choosing a tool or moving a picture to build from is nothing to undo, so nobody has noted yet that it has to be saved.
    @MainActor private var hasNewSurroundings: Bool {
        document.references != savedReferences || currentTools?().map { $0 != document.tools } ?? false
    }

    /// Saves what is left to save, with a new picture, and lets go of the file. When it cannot be saved, the project stays open, so
    /// that nothing is lost.
    @MainActor func closeProject() async -> Bool {
        let project = document.project
        if hasUnsavedChanges || needsPicture || hasNewSurroundings, !project.isSceneEmpty {
            picture = await Renderer.picture(of: project)
            if let picture { drewPicture?(picture) }
        }
        defer { picture = nil }
        guard await saveNow() else { return false }
        return await letGo()
    }

    @MainActor private func letGo() async -> Bool {
        if let stateObserver { NotificationCenter.default.removeObserver(stateObserver) }
        stateObserver = nil
        return await withCheckedContinuation { answer in close { answer.resume(returning: $0) } }
    }

    /// Gives up everything that could not be saved.
    @MainActor func closeWithoutSaving() async {
        // A document that has nothing to save closes without trying to.
        updateChangeCount(.cleared)
        _ = await letGo()
    }

    /// How much the last save had to write, in bytes.
    var writtenSize: Int { inventory.withLock { $0.now.written } }

    /// Saves what has changed so far, while people go on. That is less than everything, because nobody should have to wait for a new picture.
    @MainActor @discardableResult
    func saveMeanwhile() async -> Bool { await withCheckedContinuation { answer in autosave { answer.resume(returning: $0) } } }

    /// Saves everything while people leave the project or the app. Returns whether everything is safe.
    @MainActor @discardableResult
    func saveNow() async -> Bool {
        guard hasUnsavedChanges || needsPicture || hasNewSurroundings else { return true }
        isLeaving = true
        defer { isLeaving = false }
        if needsPicture || hasNewSurroundings { updateChangeCount(.done) }
        return await withCheckedContinuation { answer in autosave { answer.resume(returning: $0) } }
    }

    /// Writes everything to another place, and leaves this file the way it is on disk. The result goes on with the same document.
    ///
    /// The system would only move the file, but people asked for a copy.
    @MainActor func copy(to url: URL) async throws -> ProjectFile {
        isLeaving = true
        defer { isLeaving = false }
        guard let saved = try contents(forType: "") as? SavedProject else { throw CocoaError(.fileWriteUnknown) }
        try await Self.write(saved, to: url)
        let file = ProjectFile(url, document: document)
        guard await withCheckedContinuation({ answer in file.open { answer.resume(returning: $0) } }) else { throw CocoaError(.fileReadUnknown) }
        file.loaded.withLock { $0 = nil }
        file.savedReferences = saved.references
        return file
    }

    /// A folder that is only half there would look like a project.
    @concurrent private static func write(_ saved: SavedProject, to url: URL) async throws {
        let files = FileManager.default
        let place = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: place) }
        let draft = place.appending(path: url.lastPathComponent, directoryHint: .isDirectory)
        _ = try ProjectPackage.write(saved, to: draft)
        try files.moveItem(at: draft, to: url)
    }

    // MARK: Other devices

    @MainActor private var stateObserver: (any NSObjectProtocol)?

    /// Files in iCloud can be changed on two devices before one hears of the other. The system keeps both versions then, and leaves the
    /// rest to the app.
    @MainActor func lookForConflicts(_ store: ProjectStore) {
        stateObserver = stateObserver ?? NotificationCenter.default.addObserver(forName: UIDocument.stateChangedNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookForConflicts(store) }
        }
        guard documentState.contains(.inConflict) else { return }
        let url = fileURL
        Task {
            for conflict in await store.keepOtherVersions(of: url) { foundConflict?(conflict) }
        }
    }

    // MARK: Reading

    override func read(from url: URL) throws {
        let look = FileLook(url), (saved, inventory) = try ProjectPackage.open(url)
        loaded.withLock { $0 = saved }
        self.inventory.withLock { $0 = (inventory, inventory) }
        known.withLock { $0 = look }
    }

    @MainActor private func takeLoadedProject() {
        let found = loaded.withLock { value in
            defer { value = nil }
            return value
        }
        guard let found else { return }
        (document.project, document.history) = (found.project, found.history)
        (document.references, savedReferences) = (found.references, found.references)
        // Tools that this version does not know are no reason to refuse a project.
        document.tools = found.tools.flatMap { try? JSONDecoder().decode(ToolMemory.self, from: $0) }
    }

    override func revert(toContentsOf url: URL, completionHandler: ((Bool) -> Void)? = nil) {
        // The system also asks for this after a save or a move of this very document. Nothing is new then, and everything that people have
        // done meanwhile would be gone.
        guard FileLook(url) != known.withLock({ $0 }) else {
            completionHandler?(true)
            return
        }
        super.revert(toContentsOf: url) { worked in
            // The system answers on the main thread.
            MainActor.assumeIsolated {
                guard worked else { return }
                self.takeLoadedProject()
                self.changedOutside?()
            }
            completionHandler?(worked)
        }
    }

    // MARK: Writing

    override func contents(forType typeName: String) throws -> Any {
        // Saving starts on the main thread, where the project lives. The slow part follows in `writeContents`.
        MainActor.assumeIsolated {
            let project = document.project
            // Drawing the picture would interrupt people at work, so it waits until they leave. If that never happens, because
            // the app was stopped, the main menu finds no picture and draws one itself.
            needsPicture = !isLeaving
            if let tools = currentTools?() { document.tools = tools }
            savedReferences = document.references
            return SavedProject(
                project: project, preview: isLeaving && !project.isSceneEmpty ? picture ?? Renderer.thumbnail(of: project) : nil, tools: try? JSONEncoder().encode(document.tools),
                references: savedReferences, history: currentHistory?() ?? document.history)
        }
    }

    override func writeContents(_ contents: Any, to url: URL, for operation: UIDocument.SaveOperation, originalContentsURL: URL?) throws {
        guard let saved = contents as? SavedProject else { throw CocoaError(.fileWriteUnknown) }
        let known = inventory.withLock { $0.now }
        let next = try ProjectPackage.write(saved, to: url, reusing: known, from: originalContentsURL)
        inventory.withLock { $0.next = next }
    }

    /// Whether this is a project that can only be looked at, such as one that somebody shares.
    private var isReadOnly: Bool {
        var url = fileURL
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.isWritableKey, .ubiquitousSharedItemCurrentUserPermissionsKey])
        return values?.isWritable == false || values?.ubiquitousSharedItemCurrentUserPermissions == .readOnly
    }

    /// The system calls this from time to time.
    ///
    /// It never tells about a project that nobody may change: it goes on with a copy that nobody has asked for, or gives up. So such a
    /// project does not get that far.
    override func autosave(completionHandler: ((Bool) -> Void)? = nil) {
        if hasUnsavedChanges, isReadOnly {
            MainActor.assumeIsolated { saveEnded?(.readOnly) }
            completionHandler?(false)
            return
        }
        let before = MainActor.assumeIsolated { attempts }
        super.autosave { worked in
            MainActor.assumeIsolated {
                // It gave up before it came to writing.
                if !worked, self.attempts == before { self.saveEnded?(SaveProblem(nil)) }
            }
            completionHandler?(worked)
        }
    }

    /// Moves the file while the project is open.
    ///
    /// The system decides at the beginning of a save where that goes. When the file moves meanwhile, it is back in its old place afterward.
    /// So the move waits until everything is saved, and saving waits until the file has arrived.
    @MainActor func move(_ body: () async throws -> ProjectItem) async throws -> ProjectItem {
        while savesRunning > 0 { try await Task.sleep(for: .milliseconds(20)) }
        waiting = []
        defer {
            let saves = waiting ?? []
            waiting = nil
            saves.forEach { $0() }
        }
        let item = try await body()
        // The system tells the document about its new place in its own time.
        for _ in 0..<50 where fileURL.standardizedFileURL != item.url.standardizedFileURL { try await Task.sleep(for: .milliseconds(20)) }
        return item
    }

    override func save(to url: URL, for operation: UIDocument.SaveOperation, completionHandler: ((Bool) -> Void)? = nil) {
        // The system only calls this on the main thread, and expects the answer there.
        nonisolated(unsafe) let completionHandler = completionHandler
        let isMoving = MainActor.assumeIsolated {
            guard waiting != nil else { return false }
            waiting?.append { self.save(to: self.fileURL, for: operation, completionHandler: completionHandler) }
            return true
        }
        guard !isMoving else { return }
        MainActor.assumeIsolated { savesRunning += 1 }
        super.save(to: url, for: operation) { worked in
            MainActor.assumeIsolated {
                self.savesRunning -= 1
                self.attempts += 1
                let error = self.lastError.withLock { value in
                    defer { value = nil }
                    return value
                }
                if worked {
                    let look = FileLook(url)
                    self.known.withLock { $0 = look }
                    self.inventory.withLock { $0.now = $0.next }
                    self.document.history.rest()
                    self.saveEnded?(nil)
                } else {
                    // It is still not saved, whatever the system thinks.
                    self.updateChangeCount(.done)
                    self.saveEnded?(SaveProblem(error))
                }
            }
            completionHandler?(worked)
        }
    }

    override func handleError(_ error: any Error, userInteractionPermitted: Bool) {
        lastError.withLock { $0 = error }
        finishedHandlingError(error, recovered: false)
    }
}

/// The names, sizes and dates of everything in a package. They change with every save, no matter who saves.
nonisolated struct FileLook: Equatable, Sendable {
    private struct Entry: Hashable { var name: String, size: Int, date: Date }
    private var entries: Set<Entry> = []

    init() {}

    init(_ package: URL) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        for file in (FileManager.default.enumerator(at: package, includingPropertiesForKeys: Array(keys))?.compactMap { $0 as? URL } ?? []) {
            guard let values = try? file.resourceValues(forKeys: keys) else { continue }
            entries.insert(Entry(name: file.lastPathComponent, size: values.fileSize ?? 0, date: values.contentModificationDate ?? .distantPast))
        }
    }
}

/// Files from other places, such as iCloud Drive, can only be read while access to them is open.
nonisolated final class ScopedAccess: Sendable {
    private let url: URL
    private let isOpen: Bool

    init(_ url: URL) {
        self.url = url
        isOpen = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isOpen { url.stopAccessingSecurityScopedResource() }
    }
}
