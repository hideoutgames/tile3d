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
}
