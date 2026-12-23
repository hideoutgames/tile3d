import Foundation
@testable import Tile3D

extension Editor {
    /// Does something as one step of the history, the way one touch does it.
    @MainActor func inOneStep(_ body: () -> Void) {
        if undoManager == nil {
            undoManager = UndoManager()
            undoManager?.groupsByEvent = false
        }
        undoManager?.beginUndoGrouping()
        body()
        undoManager?.endUndoGrouping()
    }
}
