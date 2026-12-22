import Synchronization
import UIKit

/// A project on disk that is open in the editor. It saves by itself.
///
/// The system reads and writes on threads of its own. Everything stored here either belongs to the main actor or is safe to share.
nonisolated final class ProjectFile: UIDocument, @unchecked Sendable {
    @MainActor let document: ProjectDocument
    /// Called when another device or app has changed the file, after the change has arrived.
    @MainActor var changedOutside: (() -> Void)?
    @MainActor var saveFailed: (() -> Void)?

    private let loaded = Mutex<Project?>(nil)
    /// The picture for the main menu, the way it is on disk. Drawing a new one would interrupt people at work, so it waits until they leave.
    private let picture = Mutex<Data?>(nil)
    @MainActor private var pictureIsOld = false
    @MainActor private var isLeaving = false
    private let access: ScopedAccess

    @MainActor init(_ url: URL) {
        document = ProjectDocument(project: Project(layers: [], sheets: [], palette: []))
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

    /// Saves what is left to save, with a new picture.
    @MainActor func closeProject() async {
        isLeaving = true
        if pictureIsOld { updateChangeCount(.done) }
        _ = await withCheckedContinuation { answer in close { answer.resume(returning: $0) } }
    }

    /// Saves everything while the app is on its way to the background. During work the system saves by itself.
    @MainActor func saveNow() async {
        guard hasUnsavedChanges || pictureIsOld else { return }
        isLeaving = true
        if pictureIsOld { updateChangeCount(.done) }
        _ = await withCheckedContinuation { answer in autosave { answer.resume(returning: $0) } }
        isLeaving = false
    }

    // MARK: Reading

    override func read(from url: URL) throws {
        let project = try ProjectPackage.read(FileWrapper(url: url))
        loaded.withLock { $0 = project }
        let data = try? Data(contentsOf: url.appending(path: ProjectPackage.previewFile))
        picture.withLock { $0 = data }
    }

    @MainActor private func takeLoadedProject() {
        let project = loaded.withLock { value -> Project? in
            defer { value = nil }
            return value
        }
        if let project { document.project = project }
    }

    override func revert(toContentsOf url: URL, completionHandler: ((Bool) -> Void)? = nil) {
        super.revert(toContentsOf: url) { worked in
            // The system answers on the main thread.
            MainActor.assumeIsolated {
                guard worked else { return }
                self.takeLoadedProject()
                self.undoManager.removeAllActions()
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
            pictureIsOld = !isLeaving
            guard isLeaving else { return SavedProject(project: project, preview: .same) }
            return SavedProject(project: project, preview: .new(project.isSceneEmpty ? nil : Renderer.thumbnail(of: project)))
        }
    }

    override func writeContents(_ contents: Any, to url: URL, for operation: UIDocument.SaveOperation, originalContentsURL: URL?) throws {
        guard let saved = contents as? SavedProject else { throw CocoaError(.fileWriteUnknown) }
        if case .new(let image) = saved.preview {
            let data = image?.pngData
            picture.withLock { $0 = data }
        }
        try ProjectPackage.write(saved.project, picture: picture.withLock { $0 }).write(to: url, options: [], originalContentsURL: nil)
    }

    override func handleError(_ error: any Error, userInteractionPermitted: Bool) {
        Task { @MainActor in saveFailed?() }
        finishedHandlingError(error, recovered: false)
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
