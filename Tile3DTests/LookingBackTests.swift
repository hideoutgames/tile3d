import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Somebody looks at an earlier state. Nothing changes before they go back there, and nothing that came later is lost after that.
@MainActor struct LookingBackTests {
    private typealias State = ProjectHistory.State

    private let editor = Editor(document: ProjectDocument(project: .starter()))
    private var history: HistoryController { editor.history }
    private var states: [State] { editor.document.history.timeline }
    private var name: String { editor.project.objects[0].name }

    private func rename(_ names: String...) { for name in names { editor.inOneStep { editor.change(.rename) { $0.objects[0].name = name } } } }

    // MARK: Looking

    @Test func lookingChangesNothing() async throws {
        rename("A", "B", "C")
        editor.modeling.elementKind = .object
        editor.modeling.select(objects: [editor.project.activeObjectID])
        editor.endMoment()
        var changes = 0
        editor.changed = { changes += 1 }
        let selection = editor.modeling.selection, count = editor.changeCount
        try await editor.look(at: states[1])
        #expect(history.isLooking && history.shown == states[1].id && history.look?.project.objects[0].name == "A")
        #expect(name == "C" && states.count == 4 && editor.changeCount == count && editor.modeling.selection == selection)
        // Neither undo nor another tap on the canvas reach the project meanwhile.
        #expect(!editor.canUndo && !editor.canRedo)
        editor.undo()
        editor.redo()
        #expect(name == "C" && history.look?.project.objects[0].name == "A")
        try await editor.look(at: states[2])
        #expect(history.look?.project.objects[0].name == "B")
        history.stopLooking()
        #expect(!history.isLooking && history.look == nil && name == "C" && editor.canUndo && editor.modeling.selection == selection && changes == 0)
        // A tap on the present leads back as well.
        try await editor.look(at: states[0])
        history.look(at: states[3])
        #expect(!history.isLooking && changes == 0)
    }

    /// The canvas shows the earlier state, without anything that belongs to the work of right now.
    @Test func theCanvasShowsWhatItWasLike() async throws {
        let sheet = editor.project.sheets[0].id
        for x in 0..<3 {
            editor.inOneStep { editor.changeMesh { $0.addBlock(at: SIMD3(Float(x) * 2, 0, 0), size: 1, uv: { _ in [.zero, .zero, .zero, .zero] }, sheet: sheet) } }
        }
        editor.modeling.elementKind = .object
        editor.modeling.select(objects: [editor.project.activeObjectID])
        func frame() -> SceneFrame { editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: CGSize(width: 800, height: 600), isPreview: false) }
        let now = frame()
        #expect(now.project.objects[0].layers[0].mesh.faces.count == 18)
        try await editor.look(at: states[1])
        let past = frame()
        #expect(past.project.objects[0].layers[0].mesh.faces.count == 6 && past.overlay.showsGrid == now.overlay.showsGrid)
        editor.mode = .pixel
        #expect(editor.pixels.shownSheet?.id == sheet)
        history.stopLooking()
        #expect(frame().project.objects[0].layers[0].mesh.faces.count == 18)
    }

    /// Another app can save a picture of the project while somebody looks back. That belongs to the present, which is there again then.
    @Test func changesFromElsewhereEndIt() async throws {
        rename("A", "B")
        try await editor.look(at: states[1])
        rename("From elsewhere")
        #expect(!history.isLooking && name == "From elsewhere" && states.map(\.place) == [.past, .past, .past, .present])
        try await editor.look(at: states[1])
        editor.projectWasReplaced()
        #expect(!history.isLooking)
    }

    /// Whoever leaves the app or the project while they look back finds it the way it is.
    @Test func theFileKeepsThePresent() async throws {
        let folder = URL.temporaryDirectory.appending(path: "LookingBackTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: "LookingBackTests")), item = try store.create(.starter(), name: "Now")
        func open() async -> ProjectSession {
            let file = ProjectFile(item.url)
            #expect(await file.openProject())
            return ProjectSession(file: file, item: item)
        }
        var session = await open()
        for name in ["A", "B"] { session.editor.inOneStep { session.editor.change { $0.objects[0].name = name } } }
        try await session.editor.look(at: session.editor.document.history.timeline[0])
        #expect(await session.save())
        #expect(await session.close())
        session = await open()
        #expect(session.editor.project.objects[0].name == "B" && session.editor.document.history.timeline.map(\.place) == [.past, .past, .present])
        #expect(await session.close())
    }

    // MARK: Going back

    @Test func goingBackIsAStepLikeAnyOther() async throws {
        rename("A", "B", "C")
        try await editor.goBack(to: states[1])
        #expect(name == "A" && !history.isLooking && editor.lastStepName == .goBack)
        #expect(states.map(\.place) == [.past, .past, .past, .past, .present])
        // One tap takes it back, with everything that came later.
        editor.undo()
        #expect(name == "C" && editor.canRedo)
        editor.redo()
        #expect(name == "A")
        // Something else is done from there, and the later steps are still in the list.
        rename("D")
        #expect(states.count == 6)
        try await editor.goBack(to: states[3])
        #expect(name == "C")
    }

    /// Steps that were taken back a moment ago are simply made again.
    @Test func goingForwardIsTheSameAsRedo() async throws {
        rename("A", "B", "C")
        for _ in 0..<3 { editor.undo() }
        #expect(states.map(\.place) == [.present, .ahead, .ahead, .ahead])
        try await editor.goBack(to: states[2])
        #expect(name == "B" && states.map(\.place) == [.past, .past, .present, .ahead] && states.count == 4)
    }

    /// What happened to somebody who tapped far up in the list of build 459, did something else and thought that hours of work were gone.
    @Test func stepsThatWereTakenBackStayInTheList() async throws {
        rename("A", "B", "C", "D", "E", "F", "G")
        for _ in 0..<6 { editor.undo() }
        rename("Something else")
        #expect(states.map(\.place) == [.past, .past] + Array(repeating: .aside, count: 6) + [.present])
        let chapters = history.chapters
        // They have a row of their own, whose picture shows the end of them.
        #expect(chapters.map(\.stepCount) == [1, 6, 1] && chapters.map(\.isTakenBack) == [false, true, false] && chapters.map(\.isPresent) == [false, false, true])
        try await editor.goBack(to: chapters[1].last)
        #expect(name == "G")
    }

    // MARK: Rows

    @Test func fewMinutesAreARow() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func state(_ minutes: Double?, _ place: State.Place = .past, _ name: StepName = .move) -> State {
            var past = ProjectHistory()
            past.add(ProjectMemory(editor.project, comparedTo: editor.project), name, at: minutes.map { start + $0 * 60 } ?? start)
            var state = past.timeline[1]
            state.place = place
            if minutes == nil { state.time = nil }
            return state
        }
        func counts(_ states: [State]) -> [Int] { ProjectHistory.chapters(of: states).map(\.states.count) }
        // Work without a break is divided after five minutes, and a break of three minutes divides it as well.
        #expect(counts((0..<12).map { state(Double($0)) }) == [6, 6])
        #expect(counts([0, 1, 4.5, 5, 9].map { state($0) }) == [2, 2, 1])
        // Nobody knows the time of very old steps.
        #expect(counts((0..<70).map { _ in state(nil) } + [state(0), state(1)]) == [64, 6, 2])
        // A few steps that were taken back are only corrections. More of them lead somewhere.
        #expect(counts([state(0)] + (0..<4).map { _ in state(0, .aside) } + [state(0), state(0, .present)]) == [7])
        #expect(counts([state(0)] + (0..<5).map { _ in state(0, .aside) } + [state(0), state(0, .present)]) == [1, 5, 2])
        // The present ends a row, and going back begins one.
        #expect(counts([state(0), state(0, .present), state(0, .ahead), state(0, .ahead)]) == [2, 2])
        #expect(counts([state(0), state(0), state(0, .past, .goBack), state(0, .present)]) == [2, 2])
    }

    @Test func rowsKeepTheirPlaces() {
        rename("A", "B")
        let first = history.chapters.map(\.id)
        rename("C")
        #expect(history.chapters.map(\.id) == first && first.count == 1 && history.chapters[0].stepCount == 3 && history.chapters[0].isPresent)
    }

    /// Pictures come from the states themselves, whichever way leads there. In Pixel mode they show the sheet.
    @Test func rowsHavePictures() async throws {
        let sheet = editor.project.sheets[0].id
        for y in 0..<8 {
            editor.inOneStep { editor.changeMesh { $0.addBlock(at: SIMD3(0, Float(y), 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) } }
        }
        for _ in 0..<6 { editor.undo() }
        editor.inOneStep { editor.change { $0.sheets[0].layers[0].image[0, 0] = .white } }
        let rows = history.chapters.map(\.last)
        #expect(rows.count == 3)
        func pictures() async throws -> [CGImage] {
            for row in rows { history.wantPicture(of: row) }
            for _ in 0..<300 where rows.contains(where: { history.picture(of: $0) == nil }) { try await Task.sleep(for: .milliseconds(10)) }
            return try rows.map { try #require(history.picture(of: $0)) }
        }
        let models = try await pictures().map { PixelImage($0) }
        #expect(Set(models.map(\.pixels.bytes)).count == 3)
        editor.mode = .pixel
        let sheets = try await pictures()
        #expect(sheets.allSatisfy { max($0.width, $0.height) <= 168 })
        #expect(PixelImage(sheets[0]).pixels.bytes == PixelImage(sheets[1]).pixels.bytes && PixelImage(sheets[2]).pixels.bytes != PixelImage(sheets[0]).pixels.bytes)
    }
}
