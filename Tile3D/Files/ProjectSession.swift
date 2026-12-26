import Observation
import UIKit

/// One open project: its file and its editor.
@Observable
final class ProjectSession: Identifiable, Equatable {
    private(set) var file: ProjectFile
    let editor: Editor
    /// The card in the main menu that the editor grows out of.
    @ObservationIgnored let source: ProjectItem.ID
    private(set) var item: ProjectItem
    @ObservationIgnored private let store: ProjectStore

    /// What keeps the project from being saved, for as long as it does.
    private(set) var problem: SaveProblem?
    /// Somebody has to see that and decide what to do.
    var showsProblem = false
    @ObservationIgnored private var lastReminder = ContinuousClock.now
    /// People who go on without a solution hear about it again after this long.
    private static let reminderPause = Duration.seconds(180)

    /// Another device was faster, and both versions are there now.
    var conflict: SavedConflict?

    init(file: ProjectFile, item: ProjectItem, store: ProjectStore = .shared) {
        (self.file, self.item, source, self.store) = (file, item, item.id, store)
        editor = Editor(document: file.document)
        if let tools = file.document.tools { editor.toolMemory = tools }
        // From here on, only what somebody changes is worth saving.
        file.document.tools = editor.toolMemory
        connect()
    }

    /// Lets the file and the editor hear of each other.
    private func connect() {
        file.currentTools = { [weak editor] in editor?.toolMemory }
        file.currentHistory = { [weak editor, document = file.document] in editor?.currentHistory ?? document.history }
        editor.changed = { [weak self, weak file] in
            file?.updateChangeCount(.done)
            self?.saveSoon()
        }
        file.changedOutside = { [weak editor] in editor?.projectWasReplaced() }
        file.saveEnded = { [weak self] in self?.noteEndOfSaving($0) }
        file.foundConflict = { [weak self] in self?.conflict = $0 }
        // Saving takes a moment, and the card is on screen again already.
        file.drewPicture = { [weak self, store] picture in
            guard let item = self?.item else { return }
            Task {
                let image = UIImage(cgImage: picture.cgImage)
                store.pictures.show(await image.byPreparingForDisplay() ?? image, for: item)
            }
        }
        file.lookForConflicts(store)
    }

    // MARK: Name

    /// Shows a new name right away, while the file still moves.
    private var newName: String?
    @ObservationIgnored private var renaming: Task<Void, Never>?

    var name: String {
        get { newName ?? item.name }
        set {
            // The field at the title hands over every name twice.
            guard newValue != name else { return }
            newName = newValue
            // A file can only move once the last move is over, because nobody knows before where it is.
            renaming = Task { [before = renaming] in
                await before?.value
                do { item = try await file.move { try await store.rename(item, to: newValue) } } catch {
                    editor.problem = Editor.Problem(title: "The project can’t be renamed.", error)
                }
                if newName == newValue { newName = nil }
            }
        }
    }

    // MARK: Saving

    @ObservationIgnored private var saving: Task<Void, Never>?

    /// The system only saves about every ten seconds, and everything since then would be gone if the app was.
    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            while await self?.saveInPause() == true {}
            self?.saving = nil
        }
    }

    /// Returns whether more has changed in the meantime. When something went wrong, the next change tries again.
    private func saveInPause() async -> Bool {
        // A large project is written less often, at about a megabyte per second.
        try? await Task.sleep(for: max(.seconds(2), .seconds(Double(file.writtenSize) / 1_000_000)))
        while editor.isBusy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        guard !Task.isCancelled, file.hasUnsavedChanges else { return false }
        return await file.saveMeanwhile() && file.hasUnsavedChanges
    }

    private func noteEndOfSaving(_ problem: SaveProblem?) {
        let isNew = self.problem == nil
        // Most of the time there was none and is none, and then nothing has to be drawn again.
        if self.problem != problem { self.problem = problem }
        guard problem != nil, isNew || lastReminder.duration(to: .now) > Self.reminderPause else { return }
        remind()
    }

    func remind() {
        lastReminder = .now
        showsProblem = true
    }

    /// Saves even when the app is on its way to the background. Returns whether everything is safe.
    @discardableResult
    func save() async -> Bool {
        let time = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(time) }
        let isSafe = await file.saveNow()
        if !isSafe { remind() }
        return isSafe
    }

    /// Goes on with a copy in the folder of the app, for when the old place is out of reach.
    func saveCopy() async -> Bool {
        let place = store.newPlace(for: item.name), old = file
        do {
            file = try await old.copy(to: place)
        } catch {
            problem = SaveProblem(error)
            remind()
            return false
        }
        problem = nil
        connect()
        old.saveEnded = nil
        await old.closeWithoutSaving()
        item = ProjectItem(url: place, modified: .now)
        await store.reload()
        return true
    }

    /// Returns false when the project could not be saved. It is still open then.
    func close() async -> Bool {
        let time = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(time) }
        saving?.cancel()
        editor.export.leave()
        guard await file.closeProject() else { return false }
        await store.reload()
        return true
    }

    /// Closes the project the way it is on disk.
    func discard() { Task { await file.closeWithoutSaving() } }

    nonisolated static func == (a: ProjectSession, b: ProjectSession) -> Bool { a === b }
}
