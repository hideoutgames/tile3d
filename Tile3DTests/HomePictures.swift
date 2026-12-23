import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// Pictures of the main menu with little and much in it, in windows of all shapes. They only exist when TILE3D_PICTURES names a folder.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct HomePictures {
    private static let windows = [
        "wide": CGSize(width: 1210, height: 834), "tall": CGSize(width: 834, height: 1210), "mini": CGSize(width: 744, height: 1133),
        "narrow": CGSize(width: 375, height: 800), "large": CGSize(width: 1376, height: 1032), "short": CGSize(width: 900, height: 520)
    ]

    private struct Menu: View {
        let store: ProjectStore
        let library: ProjectStore
        var importer: LibraryImport?
        @Namespace private var namespace

        var body: some View {
            HomeView(namespace: namespace, open: { _ in }, openFile: { _ in }, store: store, library: library, importer: importer ?? LibraryImport(into: library))
        }
    }

    private func store(_ projects: [(String, Project)]) async throws -> ProjectStore {
        let store = ProjectStore(folder: URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
        for (name, project) in projects.reversed() { try await store.save(project, name: name) }
        return store
    }

    private func save(_ name: String, _ tab: HomeTab, _ store: ProjectStore, _ library: ProjectStore, windows names: [String] = ["wide", "tall", "narrow"], style: UIUserInterfaceStyle = .light) async throws {
        let last = UserDefaults.standard.string(forKey: "home.tab")
        UserDefaults.standard.set(tab.rawValue, forKey: "home.tab")
        defer { UserDefaults.standard.set(last, forKey: "home.tab") }
        for window in names {
            try await ViewPicture.save("home-\(name)-\(window)", size: Self.windows[window]!, style: style, wait: .seconds(2), Menu(store: store, library: library))
        }
    }

    private var scenes: [(String, Project)] { StarterScene.allCases.map { (String(localized: $0.title), $0.open()!) } }
    private var pieces: [(String, Project)] { SamplePiece.allCases.map { ($0.rawValue.capitalized, $0.project) } }

    @Test func empty() async throws {
        let nothing = try await store([])
        try await save("empty", .projects, nothing, nothing)
        try await save("library-empty", .library, nothing, nothing, windows: ["wide", "tall", "mini", "narrow", "large", "short"])
        try await save("library-empty-dark", .library, nothing, nothing, windows: ["wide"], style: .dark)
    }

    @Test func projects() async throws {
        let nothing = try await store([])
        try await save("one", .projects, store([scenes[0]]), nothing)
        let many = try await store(scenes + scenes.map { ($0.0 + " 2", $0.1) } + [("Empty", .starter())])
        try await save("many", .projects, many, nothing, windows: ["wide", "tall", "mini", "narrow"])
        try await save("many-dark", .projects, many, nothing, windows: ["wide"], style: .dark)
    }

    @Test func library() async throws {
        let nothing = try await store([])
        try await save("library-few", .library, nothing, store(Array(pieces.prefix(4))))
        let many = try await store((0..<3).flatMap { round in pieces.map { (round == 1 ? $0.0 + " with a long name" : $0.0, $0.1) } })
        try await save("library-many", .library, nothing, many, windows: ["wide", "tall", "mini", "narrow", "large", "short"])
        try await save("library-many-dark", .library, nothing, many, windows: ["wide", "tall"], style: .dark)
    }

    /// The ways to begin a project, in the small sheet that they get as long as there are no templates.
    @Test func chooser() async throws {
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            try await ViewPicture.save("chooser-\(name)", size: CGSize(width: 660, height: 340), style: style, wait: .seconds(1), TemplatePicker { _ in })
        }
        try await ViewPicture.save("chooser-narrow", size: CGSize(width: 375, height: 300), wait: .seconds(1), TemplatePicker { _ in })
    }

    /// What people read over the canvas when something came in: a word, or two lines about a texture that is missing.
    @Test func notes() async throws {
        let showsLibrary = CanvasSettings.shared.showsLibrary
        defer { CanvasSettings.shared.showsLibrary = showsLibrary }
        CanvasSettings.shared.showsLibrary = true
        for window in ["wide", "tall", "narrow"] {
            for isLong in [false, true] {
                let editor = Editor(document: ProjectDocument(project: .starter()))
                if isLong { editor.tellAbout(ImportedModel(name: "", project: .starter(), missing: ["colormap.png"]).note) } else { editor.notice = Editor.Notice(text: "Saved", symbol: "checkmark", seconds: 7) }
                try await ViewPicture.save("note-\(isLong ? "long" : "short")-\(window)", size: Self.windows[window]!, wait: .seconds(1), NavigationStack { EditorView(editor: editor, share: URL.temporaryDirectory) {} })
            }
        }
    }

    /// The panel in the editor, with and without anything in it, and while something comes in.
    @Test func panel() async throws {
        func save(_ name: String, _ library: ProjectStore, _ project: Project, height: CGFloat = 330, importing: Bool = false, style: UIUserInterfaceStyle = .light) async throws {
            let editor = Editor(document: ProjectDocument(project: project)), crate = SamplePiece.crate.project
            let importer = LibraryImport(into: library, find: { $0.map { ModelSource(file: $0) } }, read: { source in
                try await Task.sleep(for: .milliseconds(400))
                return ImportedModel(name: source.name, project: crate)
            })
            if importing { importer.add((0..<20).map { URL(filePath: "/kit/\($0).glb") }) }
            try await ViewPicture.save("panel-\(name)", size: CGSize(width: Metrics.panelWidth, height: height), style: style, wait: .milliseconds(1600), LibraryView(editor: editor, shelf: library, importer: importer))
            importer.stop()
            withExtendedLifetime(editor) {}
        }
        let library = try await store(pieces)
        try await save("few", library, pieces[1].1)
        try await save("importing", library, pieces[1].1, importing: true)
        try await save("dark", library, pieces[1].1, style: .dark)
        try await save("empty", store([]), .starter(), height: 230)
        try await save("empty-house", store([]), pieces[1].1, height: 230)
    }

    /// The library while files come in.
    @Test func importing() async throws {
        let crate = SamplePiece.crate.project
        for (name, things) in [("empty", []), ("many", pieces)] {
            let library = try await store(things)
            let importer = LibraryImport(into: library, find: { $0.map { ModelSource(file: $0) } }, read: { source in
                try await Task.sleep(for: .seconds(things.isEmpty ? 30 : 0.3))
                return ImportedModel(name: source.name, project: crate)
            })
            importer.add((0..<40).map { URL(filePath: "/kit/Crate \($0).glb") })
            let last = UserDefaults.standard.string(forKey: "home.tab")
            UserDefaults.standard.set("library", forKey: "home.tab")
            defer { UserDefaults.standard.set(last, forKey: "home.tab") }
            for window in ["wide", "narrow"] {
                try await ViewPicture.save("importing-\(name)-\(window)", size: Self.windows[window]!, wait: .seconds(1.5), Menu(store: library, library: library, importer: importer))
            }
            importer.stop()
        }
    }
}
