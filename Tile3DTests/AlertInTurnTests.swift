import SwiftUI
import Testing
@testable import Tile3D

/// What comes by itself must not get lost, and it must not take anything away from somebody either.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct AlertInTurnTests {
    @Observable final class Stage {
        var showsMenu = false
        var showsSheet = false
        var problem: Editor.Problem?
    }

    private struct Screen: View {
        @Bindable var stage: Stage

        var body: some View {
            Text("Options").popover(isPresented: $stage.showsMenu) { Text("Menu").padding(60).presentationCompactAdaptation(.popover) }
                .sheet(isPresented: $stage.showsSheet) { Text("Sheet") }
                .tells($stage.problem)
        }
    }

    private let stage = Stage()
    private let window: UIWindow
    private var problem: Editor.Problem { Editor.Problem(title: "Could Not Export", CocoaError(.fileWriteOutOfSpace)) }

    init() throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    private var presented: UIViewController? { window.rootViewController?.presentedViewController }
    /// The words of the alert on screen.
    private var told: String? { (presented as? UIAlertController)?.title }

    /// Waits until something is true, but not forever.
    private func wait(until isTrue: () -> Bool) async throws -> Bool {
        for _ in 0..<60 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        return isTrue()
    }

    private func open() async throws {
        window.rootViewController = UIHostingController(rootView: Screen(stage: stage))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(300))
    }

    private func close() async throws {
        window.rootViewController?.dismiss(animated: false)
        try await Task.sleep(for: .milliseconds(100))
        window.isHidden = true
    }

    @Test func aMessageComesAtOnce() async throws {
        try await open()
        stage.problem = problem
        #expect(try await wait { told == "Could Not Export" })
        try await close()
    }

    /// The menu is still opening in one case, and has been open for a while in the other.
    @Test(arguments: [60, 900]) func aMessageWaitsForAMenu(_ age: Int) async throws {
        try await open()
        stage.showsMenu = true
        try await Task.sleep(for: .milliseconds(age))
        stage.problem = problem
        try await Task.sleep(for: .milliseconds(1200))
        #expect(stage.showsMenu && presented != nil && told == nil)
        stage.showsMenu = false
        #expect(try await wait { told != nil })
        try await close()
    }

    @Test func aMessageClosesNoSheet() async throws {
        try await open()
        stage.showsSheet = true
        try await Task.sleep(for: .milliseconds(800))
        stage.problem = problem
        try await Task.sleep(for: .milliseconds(900))
        #expect(stage.showsSheet && presented != nil && told == nil)
        stage.showsSheet = false
        #expect(try await wait { told != nil })
        try await close()
    }

    /// Somebody tries again, and it does not work either.
    @Test func theNextMessageComesAsWell() async throws {
        try await open()
        stage.problem = problem
        #expect(try await wait { told != nil })
        for title in ["Still Not", "No"] as [LocalizedStringResource] {
            stage.problem = nil
            try await Task.sleep(for: .milliseconds(20))
            stage.problem = Editor.Problem(title: title, CocoaError(.fileNoSuchFile))
            #expect(try await wait { told == String(localized: title) }, "\(told ?? "nothing")")
        }
        try await close()
    }
}
