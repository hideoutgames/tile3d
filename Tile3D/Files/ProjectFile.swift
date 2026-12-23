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

    /// How the tools are right now, which only the editor knows.
    @MainActor var currentTools: (() -> ToolMemory?)?

    private let loaded = Mutex<(project: Project, tools: Data?, references: [Reference])?>(nil)
    /// The pictures to build from as they are on disk.
    @MainActor private var savedReferences: [Reference] = []
    /// The file on disk has no picture for the main menu yet.
    @MainActor private var needsPicture = false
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

    /// Choosing a tool or moving a picture to build from is nothing to undo, so nobody has noted yet that it has to be saved.
    @MainActor private var hasNewSurroundings: Bool {
        document.references != savedReferences || currentTools?().map { $0 != document.tools } ?? false
    }

    /// Saves what is left to save, with a new picture.
    @MainActor func closeProject() async {
        isLeaving = true
        if needsPicture || hasNewSurroundings { updateChangeCount(.done) }
        _ = await withCheckedContinuation { answer in close { answer.resume(returning: $0) } }
    }

    /// Saves everything while the app is on its way to the background. During work the system saves by itself.
    @MainActor func saveNow() async {
        guard hasUnsavedChanges || needsPicture || hasNewSurroundings else { return }
        isLeaving = true
        if needsPicture || hasNewSurroundings { updateChangeCount(.done) }
        _ = await withCheckedContinuation { answer in autosave { answer.resume(returning: $0) } }
        isLeaving = false
    }

    // MARK: Reading

    override func read(from url: URL) throws {
        let wrapper = try FileWrapper(url: url), project = try ProjectPackage.read(wrapper)
        loaded.withLock { $0 = (project, ProjectPackage.tools(in: wrapper), ProjectPackage.references(in: wrapper)) }
    }

    @MainActor private func takeLoadedProject() {
        let found = loaded.withLock { value in
            defer { value = nil }
            return value
        }
        guard let found else { return }
        document.project = found.project
        (document.references, savedReferences) = (found.references, found.references)
        // Tools that this version does not know are no reason to refuse a project.
        document.tools = found.tools.flatMap { try? JSONDecoder().decode(ToolMemory.self, from: $0) }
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
            // Drawing the picture would interrupt people at work, so it waits until they leave. If that never happens, because
            // the app was stopped, the main menu finds no picture and draws one itself.
            needsPicture = !isLeaving
            if let tools = currentTools?() { document.tools = tools }
            savedReferences = document.references
            return SavedProject(
                project: project, preview: isLeaving && !project.isSceneEmpty ? Renderer.thumbnail(of: project) : nil, tools: try? JSONEncoder().encode(document.tools),
                references: savedReferences)
        }
    }

    override func writeContents(_ contents: Any, to url: URL, for operation: UIDocument.SaveOperation, originalContentsURL: URL?) throws {
        guard let saved = contents as? SavedProject else { throw CocoaError(.fileWriteUnknown) }
        try ProjectPackage.write(saved.project, preview: saved.preview, tools: saved.tools, references: saved.references)
            .write(to: url, options: [], originalContentsURL: nil)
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
