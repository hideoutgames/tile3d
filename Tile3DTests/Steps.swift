import Foundation
import Testing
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

extension Editor {
    var lastStepName: StepName? { document.history.past.notes.last?.name }

    /// Shows a state from the list of steps, like a tap there.
    func look(at state: ProjectHistory.State) async throws {
        history.look(at: state)
        for _ in 0..<500 where history.look?.state != state { try await Task.sleep(for: .milliseconds(10)) }
        try #require(history.look?.state == state)
    }

    /// The same, and then a tap on the button that goes back there.
    func goBack(to state: ProjectHistory.State) async throws {
        try await look(at: state)
        history.goBack()
        endMoment()
    }
}
