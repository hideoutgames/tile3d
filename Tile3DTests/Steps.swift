import Foundation
@testable import Tile3D

extension Editor {
    /// Does something as one step of the history, the way one touch does it.
    @discardableResult
    @MainActor func inOneStep<Result>(_ body: () -> Result) -> Result {
        endMoment()
        defer { endMoment() }
        return body()
    }

    /// Goes back to the state of the project before this one. What was selected in between is taken back on the way.
    @MainActor func undoStep() {
        let start = document.history.position
        while canUndo, document.history.position == start { undo() }
    }
}
