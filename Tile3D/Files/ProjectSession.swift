import Observation
import UIKit

/// One open project: its file and its editor.
@Observable
final class ProjectSession: Identifiable, Equatable {
    let file: ProjectFile
    let editor: Editor
    /// The card in the main menu that the editor grows out of.
    @ObservationIgnored let source: ProjectItem.ID
    private(set) var item: ProjectItem

    init(file: ProjectFile, item: ProjectItem) {
        (self.file, self.item, source) = (file, item, item.id)
        editor = Editor(document: file.document)
        if let tools = file.document.tools { editor.toolMemory = tools }
        // From here on, only what somebody changes is worth saving.
        file.document.tools = editor.toolMemory
        file.currentTools = { [weak editor] in editor?.toolMemory }
        editor.undoManager = file.undoManager
        // Steps are small, so nothing has to be forgotten.
        file.undoManager.levelsOfUndo = 0
        file.saveFailed = { [weak editor] in editor?.notice = Editor.Notice(text: "Could Not Save", symbol: "exclamationmark.triangle") }
        file.changedOutside = { [weak editor] in editor?.validate() }
        editor.references.changed = { [weak file] in file?.updateChangeCount(.done) }
    }

    /// Shows a new name right away, while the file still moves.
    private var newName: String?

    var name: String {
        get { newName ?? item.name }
        set {
            newName = newValue
            Task {
                do { item = try await ProjectStore.shared.rename(item, to: newValue) } catch {
                    editor.notice = Editor.Notice(text: "Could Not Rename", symbol: "exclamationmark.triangle")
                }
                newName = nil
            }
        }
    }

    /// Saves even when the app is on its way to the background.
    func save() {
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await file.saveNow()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    nonisolated static func == (a: ProjectSession, b: ProjectSession) -> Bool { a === b }

    func close() {
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await file.closeProject()
            await ProjectStore.shared.reload()
            UIApplication.shared.endBackgroundTask(time)
        }
    }
}
