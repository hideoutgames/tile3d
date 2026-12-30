import Foundation
import Testing
@testable import Tile3D

/// What a window opens, and what it brings back after the app was gone.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct ProjectWindowTests {
    private let store: ProjectStore
    private let defaults: UserDefaults
    private let first: ProjectItem
    private let second: ProjectItem

    init() throws {
        let name = "ProjectWindowTests-\(UUID().uuidString)", folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: name))
        store = ProjectStore(folder: folder)
        (first, second) = (try store.create(.starter(), name: "First"), try store.create(.starter(), name: "Second"))
    }

    /// The app starts, and the system gives back a window that it knows.
    private func start(_ id: String = "A", among windows: Set<String> = ["A", "B"]) -> ProjectWindow {
        let window = ProjectWindow(defaults: defaults)
        window.connect(to: id, among: windows)
        return window
    }

    private func settle(_ window: ProjectWindow, for time: Duration = .milliseconds(1200)) async throws {
        let start = ContinuousClock.now
        while window.session == nil, start.duration(to: .now) < time { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aCrashLeadsBackToTheSameProject() async throws {
        let window = start()
        window.returnToLast(of: store.items)
        window.open(first)
        try await settle(window)
        #expect(window.session?.item == first)
        await window.follow()

        // Nothing says goodbye before a crash.
        let next = start()
        next.returnToLast(of: store.items)
        try await settle(next)
        #expect(next.session?.item == first)
        // Another window has another project.
        let other = start("B")
        other.returnToLast(of: store.items)
        try await settle(other, for: .milliseconds(300))
        #expect(other.session == nil)
        await next.follow()
        next.session = nil
        await next.follow()
        let last = start()
        last.returnToLast(of: store.items)
        try await settle(last, for: .milliseconds(300))
        #expect(last.session == nil)
    }

    /// Whoever edits something from the library comes back to the project where they were.
    @Test func editingSomethingFromTheLibraryLeadsBack() async throws {
        let window = start(), third = try store.create(.starter(), name: "Third")
        func reach(_ item: ProjectItem?) async throws -> Bool {
            let start = ContinuousClock.now
            while window.session?.item != item, start.duration(to: .now) < .milliseconds(1200) { try await Task.sleep(for: .milliseconds(20)) }
            return window.session?.item == item
        }
        // Without a project there is nothing to come back to.
        window.visit(second)
        #expect(window.session == nil)
        window.open(first)
        #expect(try await reach(first))
        window.visit(second)
        #expect(try await reach(second))
        // The library is there as well, so somebody can go on to something else.
        window.visit(second)
        window.visit(third)
        #expect(try await reach(third))
        window.close()
        #expect(try await reach(second))
        window.close()
        #expect(try await reach(first))
        window.close()
        #expect(window.session == nil)
        // Opening something from the main menu or from Files is no visit.
        window.open(first)
        #expect(try await reach(first))
        window.visit(second)
        #expect(try await reach(second))
        window.open(third)
        #expect(try await reach(third))
        window.close()
        #expect(window.session == nil)
    }

    /// Otherwise nobody could ever get out of a project that takes the app down.
    @Test func aProjectThatCrashesRightAwayStaysClosed() async throws {
        let window = start()
        window.open(first)
        try await settle(window)
        await window.follow()
        let next = start()
        next.returnToLast(of: store.items)
        try await settle(next)
        #expect(next.session?.item == first)
        let last = start()
        last.returnToLast(of: store.items)
        try await settle(last, for: .milliseconds(300))
        #expect(last.session == nil)
        // Whoever leaves the app before that comes back to it.
        next.note()
        let another = start()
        another.returnToLast(of: store.items)
        try await settle(another)
        #expect(another.session?.item == first)
    }

    @Test func aFingerInTheMenuIsFaster() async throws {
        let window = start()
        window.open(first)
        try await settle(window)
        await window.follow()
        // Somebody taps another card while the old project is on its way.
        let next = start()
        next.returnToLast(of: store.items)
        next.stayInMenu()
        next.open(second)
        try await settle(next)
        #expect(next.session?.item == second)
        try await Task.sleep(for: .milliseconds(300))
        #expect(next.session?.item == second && !next.failed)
        next.note()
        // Or only looks for something else to do.
        let last = start()
        last.returnToLast(of: store.items)
        last.stayInMenu()
        try await settle(last, for: .milliseconds(500))
        #expect(last.session == nil)
        // Of two taps the last one counts, and a finger in the menu does not stop what somebody has chosen.
        last.open(first)
        last.open(second)
        last.stayInMenu()
        try await settle(last)
        #expect(last.session?.item == second)
    }

    @Test func closedWindowsAreForgotten() async throws {
        let window = start("B")
        window.open(second)
        try await settle(window)
        await window.follow()
        _ = start("A", among: ["A"])
        let again = start("B")
        again.returnToLast(of: store.items)
        try await settle(again, for: .milliseconds(300))
        #expect(again.session == nil)
    }

    @Test func missingProjectsAreNoProblem() async throws {
        let window = start()
        window.open(first)
        try await settle(window)
        await window.follow()
        let next = start()
        next.returnToLast(of: [second])
        #expect(next.session == nil && !next.failed)
        next.open(ProjectItem(url: store.folder.appending(path: "Gone.tile3d"), modified: .now))
        let begin = ContinuousClock.now
        while !next.failed, begin.duration(to: .now) < .seconds(3) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(next.failed && next.session == nil)
    }
}
