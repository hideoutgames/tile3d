import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Creating, opening, saving and organizing projects, with real files in a folder of their own.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct ProjectFileTests {
    private let folder: URL
    private let defaults: UserDefaults
    private let store: ProjectStore

    init() throws {
        let name = "ProjectFileTests-\(UUID().uuidString)"
        folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: name))
        store = ProjectStore(folder: folder, defaults: defaults)
    }

    private func addBlock(_ editor: Editor, at place: SIMD3<Float> = .zero) {
        let sheet = editor.project.sheets[0].id
        editor.changeMesh { $0.addBlock(at: place, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) }
    }

    @Test func newProjectsOpenRightAway() async throws {
        let item = try store.create(.tileSet(), name: "Untitled")
        #expect(store.items.first == item)
        let file = ProjectFile(item.url)
        #expect(await file.openProject())
        #expect(file.document.project.sheets.count == 1)
        #expect(file.document.project.sheets[0].composite.pixels == Sheet.tileSet.composite.pixels)
        #expect(await file.closeProject())
    }

    @Test func changesAreSavedWithAPicture() async throws {
        let item = try store.create(.tileSet(), name: "Tower")
        let session = ProjectSession(file: ProjectFile(item.url), item: item)
        #expect(await session.file.openProject())
        #expect(!session.file.hasUnsavedChanges)
        addBlock(session.editor)
        #expect(session.file.hasUnsavedChanges)
        await session.file.saveNow()
        #expect(!session.file.hasUnsavedChanges)

        addBlock(session.editor, at: SIMD3(0, 1, 0))
        #expect(await session.file.closeProject())
        let saved = try ProjectPackage.read(FileWrapper(url: item.url))
        #expect(saved.layers[0].mesh.faces.count == 10)
        #expect(FileManager.default.fileExists(atPath: item.url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)))
    }

    /// Drawing the picture would make people wait in the middle of their work.
    @Test func thePictureWaitsUntilPeopleLeave() async throws {
        let project = try #require(StarterScene.tower.open())
        let item = try store.create(project, name: "Tower", preview: Renderer.thumbnail(of: project, size: 64))
        let picture = item.url.appending(path: ProjectPackage.previewFile), first = try Data(contentsOf: picture)
        let session = ProjectSession(file: ProjectFile(item.url), item: item)
        #expect(await session.file.openProject())
        let faces = session.file.document.project.allLayers.reduce(0) { $0 + $1.mesh.faces.count }
        addBlock(session.editor, at: SIMD3(0, 9, 0))
        // This is what the system does from time to time. An old picture would be worse than none, since the main menu draws missing ones.
        #expect(await withCheckedContinuation { answer in session.file.autosave { answer.resume(returning: $0) } })
        #expect((try? Data(contentsOf: picture)) == nil)
        #expect(try ProjectPackage.read(FileWrapper(url: item.url)).allLayers.reduce(0) { $0 + $1.mesh.faces.count } == faces + 6)
        #expect(!session.file.hasUnsavedChanges)
        await store.reload()
        let stopped = try #require(store.items.first)
        while store.picture(of: stopped) == nil { try await Task.sleep(for: .milliseconds(20)) }

        await session.file.saveNow()
        let second = try Data(contentsOf: picture)
        #expect(second != first)
        #expect(!session.file.hasUnsavedChanges)
        #expect(await session.file.closeProject())
        #expect(try Data(contentsOf: picture) == second)
    }

    /// Starters bring a picture along. Nobody would see one before the first change otherwise.
    @Test func aKnownPictureIsSavedWithANewProject() throws {
        let project = try #require(StarterScene.tower.open())
        let item = try store.create(project, name: "Tower", preview: Renderer.thumbnail(of: project, size: 64))
        #expect(FileManager.default.fileExists(atPath: item.url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)))
    }

    /// The app once came with whole scenes and a sheet for them. Projects that began with one bring everything along that they need.
    @Test(arguments: StarterScene.allCases) func scenesOfOlderVersionsStillLookTheSame(_ scene: StarterScene) async throws {
        let project = try #require(scene.open()), item = try store.create(project, name: scene.rawValue)
        #expect(project.sheets.allSatisfy { !$0.composite.pixels.allSatisfy { $0.a == 0 } })
        let loaded = try await ProjectPackage.load(item.url)
        #expect(loaded.sheets.map(\.id) == project.sheets.map(\.id) && loaded.sheets.map(\.composite.pixels) == project.sheets.map(\.composite.pixels))
        #expect(loaded.palette == project.palette && loaded.allLayers.map(\.mesh.faces) == project.allLayers.map(\.mesh.faces))
        #expect(Renderer.thumbnail(of: loaded, size: 256)?.pixels == Renderer.thumbnail(of: project, size: 256)?.pixels)
    }

    @Test func projectsWithoutASavedPictureGetOne() async throws {
        let item = try store.create(#require(StarterScene.tower.open()), name: "Old Tower")
        let empty = try store.create(.tileSet(), name: "Empty")
        #expect(store.picture(of: item) == nil && store.picture(of: empty) == nil)
        while store.picture(of: item) == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.picture(of: empty) == nil)
    }

    // MARK: Tools

    private func open(_ item: ProjectItem) async -> ProjectSession {
        let file = ProjectFile(item.url)
        #expect(await file.openProject())
        return ProjectSession(file: file, item: item)
    }

    @Test func toolsStayTheWayTheyWereLeft() async throws {
        let item = try store.create(.tileSet(), name: "Tools")
        var session = await open(item)
        let first = session.editor.toolMemory
        addBlock(session.editor)
        let editor = session.editor, object = editor.project.activeObjectID
        editor.modeling.tool = .solid(.stairs)
        editor.modeling.solidOptions[.stairs] = SolidOptions(.stairs)
        editor.modeling.solidOptions[.stairs]?.detail = 4
        editor.modeling.tool = .clear(.connected)
        editor.modeling.latestTools = [.clear(.connected), .fill(.sameTile)]
        editor.modeling.brush.area = PixelRect(x: 3, y: 2, width: 2, height: 1)
        editor.modeling.brush.turn()
        editor.modeling.elementKind = .edge
        editor.modeling.choose(.front)
        editor.pixels.tool = .gradient
        editor.pixels.tool = .move
        editor.pixels.latestTools = [.gradient, .dither]
        editor.pixels.brushSize = 5
        editor.pixels.color = RGBA(r: 1, g: 2, b: 3, a: 255)
        editor.pixels.sheetMirror.isOn = true
        editor.pixels.sheetMirror.axes = [0, 1]
        editor.rigging.tool = .paint
        editor.rigging.brushStrength = 0.25
        editor.animation.tool = .move
        editor.mirror.axes = [1, 2]
        editor.mirror.isOn = true
        var left = editor.toolMemory
        #expect(left != first)
        #expect(await session.file.closeProject())

        session = await open(item)
        // Only what to select starts over: whole objects, and none of them.
        left.modeling.elementKind = .object
        #expect(session.editor.toolMemory == left && session.editor.modeling.selection.isEmpty)
        // Selecting is always in hand, and the palette still offers what was used last.
        #expect(session.editor.modeling.tool == .select && session.editor.modeling.latestTools == [.clear(.connected), .fill(.sameTile)])
        #expect(session.editor.modeling.shape == .solid(.stairs))
        #expect(session.editor.modeling.options(for: .stairs).detail == 4)
        #expect(session.editor.modeling.plane.orientation == .front)
        #expect(session.editor.pixels.tool == .move && session.editor.pixels.drawingTool == .gradient)
        #expect(session.editor.mirror.current?.axes == [1, 2])
        #expect(session.editor.project.activeObjectID == object)
        // Tools are no steps, only the block is one.
        #expect(session.file.document.history.past.count == 1)
        #expect(await session.file.closeProject())
    }

    /// Where a mirror is belongs to the model or the sheet. Older versions of the app have saved it with the tools.
    @Test func mirrorsStayWhereTheyWerePut() async throws {
        let item = try store.create(.tileSet(), name: "Mirrors")
        var session = await open(item)
        let editor = session.editor, object = editor.project.activeObjectID, sheet = try #require(editor.activeSheet)
        var old = editor.toolMemory
        old.mirror = ToolMemory.Mirror(isOn: true, axes: [0], places: [object: SIMD3(2, 1, 0)])
        old.pixels.mirror = try JSONDecoder().decode(SheetMirror.self, from: Data(#"{"isOn":true,"axes":[0,1],"places":["\#(sheet.id.uuidString)",[70,-1]]}"#.utf8))
        editor.toolMemory = old
        let origin = editor.project.activeObject.origin, middle = editor.pixels.mirrorLine(1)?.place
        #expect(editor.mirror.current?.place == origin + SIMD3(2, 1, 0) && editor.pixels.mirrorLine(0)?.place == 70)
        await session.file.saveNow()
        #expect(await session.file.closeProject())
        session = await open(item)
        #expect(session.editor.mirror.current?.place == origin + SIMD3(2, 1, 0) && session.editor.pixels.mirrorLine(0)?.place == 70)
        // From the next move on, the project knows it.
        session.editor.inOneStep { session.editor.mirror.put(at: SIMD3(3, 1, 0)) }
        session.editor.inOneStep {
            session.editor.pixels.moveMirror(0, to: 32, reach: 1)
            session.editor.pixels.settleMirror()
        }
        #expect(await session.file.closeProject())
        session = await open(item)
        #expect(session.editor.mirror.current?.place == SIMD3(3, 1, 0) && session.editor.pixels.mirrorLine(0)?.place == 64 && session.editor.pixels.mirrorLine(1)?.place == middle)
        session.editor.undo()
        session.editor.undo()
        #expect(session.editor.mirror.current?.place == origin + SIMD3(2, 1, 0) && session.editor.pixels.mirrorLine(0)?.place == 70)
        #expect(await session.file.closeProject())
    }

    /// Looking at a project does not make it a newer one, but another tool is worth saving.
    @Test func onlyNewToolsAreSaved() async throws {
        let item = try store.create(.tileSet(), name: "Looking")
        let tools = item.url.appending(path: ProjectPackage.toolsFile)
        #expect(await open(item).file.closeProject())
        #expect(!FileManager.default.fileExists(atPath: tools.path(percentEncoded: false)))
        var session = await open(item)
        session.editor.modeling.latestTools = [.fill(.area)]
        await session.file.saveNow()
        #expect(FileManager.default.fileExists(atPath: tools.path(percentEncoded: false)))
        #expect(await session.file.closeProject())
        try FileManager.default.removeItem(at: tools)
        session = await open(item)
        #expect(session.editor.modeling.latestTools.isEmpty)
        #expect(await session.file.closeProject())
    }

    @Test func aProjectOpensWhateverIsWrongWithItsTools() async throws {
        let item = try store.create(.tileSet(), name: "Newer")
        let tools = item.url.appending(path: ProjectPackage.toolsFile)
        try Data(#"{"modeling": {"tool": "something new"}}"#.utf8).write(to: tools)
        var session = await open(item)
        #expect(session.editor.modeling.tool == .select)
        // Tiles and layers may be gone when somebody else changed the project.
        var memory = session.editor.toolMemory
        memory.modeling.brush.area = PixelRect(x: 900, y: 0, width: 1, height: 1)
        memory.modeling.recentTiles = [RecentTile(sheet: UUID(), area: PixelRect(x: 0, y: 0, width: 1, height: 1))]
        (memory.sheet, memory.layer) = (UUID(), UUID())
        #expect(await session.file.closeProject())
        try JSONEncoder().encode(memory).write(to: tools)
        session = await open(item)
        #expect(session.editor.modeling.brush.area == PixelRect(x: 0, y: 0, width: 1, height: 1))
        #expect(session.editor.modeling.recentTiles.isEmpty)
        #expect(session.editor.activeSheet?.id == session.editor.project.sheets[0].id && session.editor.activeLayer != nil)
        #expect(await session.file.closeProject())
    }

    @Test func picturesToBuildFromAreSaved() async throws {
        let item = try store.create(.tileSet(), name: "Pictures")
        var session = await open(item)
        let picture = Data([1, 2, 3, 4])
        session.file.document.references = [Reference(width: 2, height: 3, picture: picture)]
        #expect(await session.file.closeProject())
        session = await open(item)
        #expect(session.file.document.references.map(\.picture) == [picture] && session.file.document.references.first?.height == 3)
        session.file.document.references = []
        #expect(await session.file.closeProject())
        session = await open(item)
        #expect(session.file.document.references.isEmpty)
        #expect(await session.file.closeProject())
    }

    @Test func undoWorksInAnOpenProject() async throws {
        let item = try store.create(.tileSet(), name: "Undo")
        let session = ProjectSession(file: ProjectFile(item.url), item: item)
        #expect(await session.file.openProject())
        addBlock(session.editor)
        #expect(session.editor.canUndo)
        session.editor.undo()
        #expect(session.editor.project.isEmpty)
        #expect(await session.file.closeProject())
    }

    @Test func brokenFilesDoNotOpen() async throws {
        let url = folder.appending(path: "Broken.tile3d", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #expect(await ProjectFile(url).openProject() == false)
    }

    @Test func namesNeverCollide() throws {
        #expect(try store.create(.tileSet(), name: "Untitled").name == "Untitled")
        #expect(try store.create(.tileSet(), name: "Untitled").name == "Untitled 2")
        #expect(try store.create(.tileSet(), name: "Untitled 2").name == "Untitled 3")
        #expect(try store.create(.tileSet(), name: "A/B: C").name == "A-B- C")
        #expect(try store.create(.tileSet(), name: "  ").name == "Untitled 4")
    }

    @Test func projectsCanBeRenamedCopiedAndDeleted() async throws {
        let first = try store.create(.tileSet(), name: "House")
        let renamed = try await store.rename(first, to: "Cottage")
        #expect(renamed.name == "Cottage")
        let copy = try store.duplicate(renamed)
        #expect(copy.name == "Cottage 2")
        try store.delete(renamed)
        #expect(store.items.map(\.name) == ["Cottage 2"])
        await store.reload()
        #expect(store.items.map(\.name) == ["Cottage 2"])
    }

    @Test func renamingWorksWhileOpen() async throws {
        let item = try store.create(.tileSet(), name: "Before")
        let session = await open(item), file = session.file, editor = session.editor
        let renamed = try await store.rename(item, to: "After")
        addBlock(editor)
        #expect(await file.closeProject())
        #expect(try ProjectPackage.read(FileWrapper(url: renamed.url)).layers[0].mesh.faces.count == 6)
        #expect(!FileManager.default.fileExists(atPath: item.url.path(percentEncoded: false)))
    }

    @Test func filesFromElsewhereStayInTheList() async throws {
        let place = URL.temporaryDirectory.appending(path: "Elsewhere-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appending(path: "Far.tile3d", directoryHint: .isDirectory)
        try ProjectPackage.write(.tileSet()).write(to: url, originalContentsURL: nil)
        let item = store.add(url)
        #expect(item.isElsewhere)
        #expect(store.add(url) == item)
        let next = ProjectStore(folder: folder, defaults: defaults)
        await next.reload()
        #expect(next.items.map(\.name) == ["Far"])
        try next.delete(try #require(next.items.first))
        #expect(next.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }
}
