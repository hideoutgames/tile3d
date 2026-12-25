import SwiftUI
import Testing
@testable import Tile3D

/// A finished file gets its share sheet, whatever else is on screen at that moment.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct ShareSheetTests {
    @Observable final class Stage {
        var file: SharedFile?
        var showsMenu = false
        var showsButton = true
    }

    /// A button that shares something, next to one with a menu.
    private struct Screen: View {
        @Bindable var stage: Stage

        var body: some View {
            VStack(spacing: 80) {
                Text("Options").popover(isPresented: $stage.showsMenu) { Text("Menu").padding(60).presentationCompactAdaptation(.popover) }
                if stage.showsButton { Color.blue.frame(width: 200, height: 50).shareSheet($stage.file) }
            }
        }
    }

    private let stage = Stage()
    private let window: UIWindow
    private let file: SharedFile

    init() throws {
        let url = URL.temporaryDirectory.appending(path: "Shared.txt")
        try Data("Shared".utf8).write(to: url)
        file = SharedFile(urls: [url], title: "Shared")
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    private func show(_ view: some View) async throws {
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(300))
    }

    private var presented: UIViewController? { window.rootViewController?.presentedViewController }
    private var isSharing: Bool { presented is UIActivityViewController }

    /// Waits until something is true, but not forever.
    private func wait(until isTrue: () -> Bool) async throws -> Bool {
        for _ in 0..<60 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        return isTrue()
    }

    private func clean() async throws {
        window.rootViewController?.dismiss(animated: false)
        try await Task.sleep(for: .milliseconds(100))
        window.isHidden = true
    }

    @Test func aFileIsSharedAtOnce() async throws {
        try await show(Screen(stage: stage))
        stage.file = file
        #expect(try await wait { isSharing })
        try await clean()
    }

    /// A video takes a while, and people look around in the menus meanwhile.
    @Test func aFileWaitsForAnOpenMenu() async throws {
        try await show(Screen(stage: stage))
        stage.showsMenu = true
        #expect(try await wait { presented != nil })
        stage.file = file
        try await Task.sleep(for: .milliseconds(900))
        #expect(presented != nil && !isSharing)
        stage.showsMenu = false
        #expect(try await wait { isSharing })
        try await clean()
    }

    /// The button can go away while its file waits. The file is shared where the button comes back, and only then.
    @Test func aFileWaitsForItsButton() async throws {
        try await show(Screen(stage: stage))
        stage.showsMenu = true
        #expect(try await wait { presented != nil })
        stage.file = file
        try await Task.sleep(for: .milliseconds(300))
        (stage.showsButton, stage.showsMenu) = (false, false)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(presented == nil)
        stage.showsButton = true
        #expect(try await wait { isSharing })
        try await clean()
    }

    /// The panel of Export may be folded when a video is ready.
    @Test func aFoldedPanelSharesAsWell() async throws {
        let settings = CanvasSettings.shared, wasFolded = settings.foldsPanels, editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        defer { settings.foldsPanels = wasFolded }
        (settings.foldsPanels, editor.mode) = (true, .export)
        try await show(ExportView(editor: editor))
        editor.export.sharedFile = file
        #expect(try await wait { isSharing })
        try await clean()
    }

    /// Whoever hides the panel while a file waits hears where it is.
    @Test func aFileThatIsLeftBehindSaysWhereItIs() async throws {
        let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        editor.mode = .export
        try await show(HidingPanel(editor: editor))
        editor.hidesTools = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.notice == nil)
        editor.hidesTools = false
        try await Task.sleep(for: .milliseconds(100))
        // Something else is open, so the sheet cannot come up.
        window.rootViewController?.present(UIViewController(), animated: false)
        editor.export.sharedFile = file
        try await Task.sleep(for: .milliseconds(700))
        #expect(!isSharing && editor.notice == nil)
        editor.hidesTools = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.notice.map { String(localized: $0.text) } == "Ready to share in Export")
        try await clean()
    }

    private struct HidingPanel: View {
        let editor: Editor
        var body: some View { if !editor.hidesTools { ExportView(editor: editor) } }
    }
}
