import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Every step can be taken back, no matter how often the project was closed in between.
@MainActor @Suite(.timeLimit(.minutes(2)))
struct HistoryTests {
    private let folder: URL
    private let store: ProjectStore

    init() throws {
        let name = "HistoryTests-\(UUID().uuidString)"
        folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: name))
    }

    private func open(_ item: ProjectItem) async -> ProjectSession {
        let file = ProjectFile(item.url)
        #expect(await file.openProject())
        return ProjectSession(file: file, item: item)
    }

    private func reopen(_ session: ProjectSession) async -> ProjectSession {
        #expect(await session.close())
        return await open(session.item)
    }

    /// Everything that people can see of a project.
    private func look(_ project: Project) throws -> [Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try [encoder.encode(project)] + project.sheets.flatMap(\.bitmaps).map { $0.image.pixels.bytes }
    }

    /// One of many things that people do to a project.
    private func change(_ editor: Editor, _ round: Int, with random: inout SeededRandom) {
        editor.inOneStep {
            let sheet = editor.project.sheets[0]
            switch random.next() % 11 {
            case 0, 1, 2:
                let place = SIMD3<Float>(Float(random.next() % 9), Float(random.next() % 4), Float(random.next() % 9))
                editor.changeMesh { $0.addBlock(at: place, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet.id) }
            case 3:
                // A drag changes the project many times, and is one step anyway.
                editor.beginChange()
                for step in 1...3 { editor.change { $0.layers[0].mesh.updateVertices(0..<4) { $1.position.y += Float(step) / 16 } } }
                editor.endChange()
            case 4: editor.changeMesh { if $0.faces.count > 3 { $0.removeFaces([0, $0.faces.count / 2]) } }
            case 5, 6:
                let x = Int(random.next() % 60), y = Int(random.next() % 60), color = RGBA(r: UInt8(round % 256), g: 9, b: 7, a: 255)
                editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: x, y: y, width: 9, height: 3))) { _, _, _ in color } }
            case 7: editor.change { $0.sheets.append(Sheet(name: "Sheet \(round)", image: PixelImage(width: 16, height: 16, fill: .black), tileSize: 16)) }
            case 8: editor.change { if $0.sheets.count > 1 { $0.sheets.removeLast() } else { $0.palette.removeLast() } }
            case 9: editor.change { $0.sheets[0].resize(width: sheet.width, height: sheet.height + 16) }
            default:
                editor.change { $0.objects[0].name = "Object \(round)" }
                // Two changes with one tap.
                editor.change { $0.objects[0].clips.append(Clip(name: "Clip \(round)")) }
            }
        }
    }

    @Test(arguments: [1, 2, 3]) func everythingComesBackAfterReopening(_ seed: UInt64) async throws {
        var random = SeededRandom(seed: seed)
        var session = await open(try store.create(.starter(), name: "Steps"))
        var states = [try look(session.editor.project)]
        for round in 0..<140 {
            change(session.editor, round, with: &random)
            states.append(try look(session.editor.project))
            if random.next() % 70 == 0 { session = await reopen(session) }
        }
        session = await reopen(session)
        #expect(session.editor.canUndo && !session.editor.canRedo)
        #expect(try look(session.editor.project) == states.last)

        // Back to the very beginning, with a break now and then, and forward again.
        for state in states.dropLast().reversed() {
            #expect(session.editor.canUndo)
            session.editor.undo()
            #expect(try look(session.editor.project) == state)
            if random.next() % 90 == 0 { session = await reopen(session) }
        }
        #expect(!session.editor.canUndo && session.editor.canRedo)
        session = await reopen(session)
        for state in states.dropFirst() {
            session.editor.redo()
            #expect(try look(session.editor.project) == state)
            if random.next() % 90 == 0 { session = await reopen(session) }
        }
        #expect(!session.editor.canRedo)

        // A new step leaves nothing to go forward to, also on disk. What was there before is still one tap away.
        session.editor.undo()
        change(session.editor, 999, with: &random)
        session = await reopen(session)
        #expect(session.editor.canUndo && !session.editor.canRedo)
        let left = try #require(session.editor.document.history.timeline.last { $0.place == .aside })
        try await session.editor.goBack(to: left)
        #expect(try look(session.editor.project) == states.last)
        #expect(await session.close())
    }

    /// Takes steps back, makes them again, goes back to anything in the list and changes something here and there. Whatever has ever been there can
    /// still be found in the end, and looks the way it did when it was made.
    @Test(arguments: [4, 5, 6]) func nothingEverGetsLost(_ seed: UInt64) async throws {
        var random = SeededRandom(seed: seed)
        var session = await open(try store.create(.starter(), name: "Branches"))
        var seen = [ProjectHistory.beginning: try look(session.editor.project)], ways = Set<String>()
        for round in 0..<180 {
            let editor = session.editor
            switch random.next() % 48 {
            case 0..<26: change(editor, round, with: &random)
            case 26..<34: for _ in 0...random.next() % 9 { editor.undo() }
            case 34..<38: for _ in 0...random.next() % 9 { editor.redo() }
            case 38..<46:
                var states = editor.document.history.timeline
                // There are only a few of these, and only right after undo.
                if random.next() % 2 == 0, states.contains(where: { $0.place == .ahead }) { states.removeAll { $0.place != .ahead } }
                let state = states[Int(random.next() % UInt64(states.count))]
                guard state.place != .present else { continue }
                ways.insert("\(state.place)")
                let before = try look(editor.project), steps = editor.document.history.position
                try await editor.goBack(to: state)
                #expect(try look(editor.project) == seen[state.id])
                // It is a single step, unless redo leads there as well.
                if state.place != .ahead {
                    #expect(editor.document.history.position == steps + 1 && editor.lastStepName == .goBack)
                    editor.undo()
                    #expect(try look(editor.project) == before)
                    editor.redo()
                }
            default:
                // Nobody knows the steps by their names again, but they are in the same order.
                let old = editor.document.history.timeline
                session = await reopen(session)
                let new = session.editor.document.history.timeline
                #expect(new.map(\.name) == old.map(\.name) && new.map(\.place) == old.map(\.place) && new.map(\.root) == old.map(\.root))
                #expect(zip(old, new).allSatisfy { abs(($0.time ?? .distantPast).timeIntervalSince($1.time ?? .distantPast)) < 1 })
                seen = Dictionary(uniqueKeysWithValues: zip(old, new).map { ($1.id, seen[$0.id]!) })
            }
            let history = session.editor.document.history, now = try look(session.editor.project)
            #expect(seen[history.present] == nil || seen[history.present] == now)
            seen[history.present] = now
            let states = history.timeline
            #expect(states.count == seen.count && Set(states.map(\.id)) == Set(seen.keys) && states.count { $0.place == .present } == 1)
            #expect(states.dropFirst().allSatisfy { $0.name != nil && $0.time != nil })
        }
        #expect(ways == ["past", "ahead", "aside"])
        // All of them in one go, and once more from the middle of the way.
        let history = session.editor.document.history, present = session.editor.project
        var found: [UUID: [Data]] = [:]
        _ = await history.find(Set(seen.keys), from: present) { id, project in found[id] = try? look(project) }
        #expect(found == seen)
        let middle = try #require(history.timeline.first { $0.place == .past && $0.root == history.position / 2 }), old = history.timeline.filter { $0.root < middle.root }
        let milestone = try #require(await history.find([middle.id], from: present) { _, _ in })
        #expect(milestone.id == middle.id && history.leads(from: milestone, to: old) && !history.leads(from: milestone, to: [middle]))
        found = [:]
        _ = await history.find(Set(old.map(\.id)), from: present, or: milestone) { id, project in found[id] = try? look(project) }
        #expect(!old.isEmpty && found == seen.filter { state in old.contains { $0.id == state.key } })
        #expect(await session.close())
    }

    /// The names are those of whatever did it, also after the project was closed, and a tap that does several things has the first of them.
    @Test func stepsKeepTheirNames() async throws {
        var session = await open(try store.create(.starter(), name: "Names"))
        func names() -> [String] { session.editor.document.history.timeline.map { $0.name.map { String(localized: $0.title) } ?? "-" } }
        session.editor.inOneStep { session.editor.change(.rename) { $0.objects[0].name = "Tree" } }
        session.editor.inOneStep {
            session.editor.change { $0.objects[0].isVisible = false }
            session.editor.change(.lock) { $0.layers[0].isLocked = true }
            session.editor.change(.rename) { $0.objects[0].name = "Bush" }
        }
        session.editor.beginChange(.move)
        for step in 1...3 { session.editor.change(.paste) { $0.layers[0].pivot = SIMD3(Float(step), 0, 0) } }
        session.editor.endChange()
        session.editor.endMoment()
        // Nobody has named these, so they tell what has changed.
        session.editor.inOneStep { session.editor.change { $0.sheets[0].layers[0].image[0, 0] = .white } }
        session.editor.inOneStep { session.editor.change { $0.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [.zero, .zero, .zero, .zero] }, sheet: $0.sheets[0].id) } }
        #expect(names() == ["-", "Rename", "Lock", "Move", "Sheet", "Model"])
        for _ in 0..<3 { session.editor.undo() }
        #expect(names() == ["-", "Rename", "Lock", "Move", "Sheet", "Model"])
        session = await reopen(session)
        #expect(names() == ["-", "Rename", "Lock", "Move", "Sheet", "Model"] && session.editor.document.history.position == 2)
        #expect(await session.close())
    }

    /// Steps from before there were names tell what they have changed as soon as somebody looks at the list, and know it from then on. When they
    /// were made is only known as far as the files tell.
    @Test func stepsOfOlderVersionsFindANameLater() async throws {
        var session = await open(try store.create(.starter(), name: "Older"))
        for index in 0..<70 { session.editor.inOneStep { session.editor.change(.rename) { $0.objects[0].name = "\(index)" } } }
        session.editor.inOneStep { session.editor.change(.rename) { $0.sheets[0].layers[0].image[0, 0] = .white } }
        session.editor.inOneStep { session.editor.change(.rename) { $0.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [.zero, .zero, .zero, .zero] }, sheet: $0.sheets[0].id) } }
        session.editor.undo()
        #expect(await session.close())
        let file = session.item.url.appending(path: "History/History.json")
        var index = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        index["names"] = nil
        for key in ["past", "future"] { index[key] = (index[key] as? [[String: Any]])?.map { page in page.filter { $0.key != "names" && $0.key != "times" } } }
        let pages = session.file.document.history.past.pages.map { session.item.url.appending(path: "History/\($0.id.uuidString)") }, hour: TimeInterval = 3600
        #expect(pages.count == 2)
        for (page, age) in zip(pages, [5 * hour, 2 * hour]) { try FileManager.default.setAttributes([.modificationDate: Date.now - age], ofItemAtPath: page.path(percentEncoded: false)) }
        try JSONSerialization.data(withJSONObject: index).write(to: file)

        session = await open(session.item)
        func names() -> [StepName?] { session.editor.document.history.timeline.dropFirst().map(\.name) }
        func ages() -> [Int] { session.editor.document.history.timeline.dropFirst().map { $0.time.map { Int((Date.now.timeIntervalSince($0) / hour).rounded()) } ?? -1 } }
        #expect(ages() == Array(repeating: 5, count: 64) + Array(repeating: 2, count: 7) + [0])
        // Every file is a row in the list, and the present is one more.
        #expect(ProjectHistory.chapters(of: session.editor.document.history.timeline).map(\.stepCount) == [64, 7, 1])
        #expect(names().count == 72 && names().allSatisfy { $0 == nil })
        var news = 0
        session.editor.document.history.findNames { news += 1 }
        let found = Array(repeating: StepName.scene, count: 70) + [.sheet, .model]
        #expect(news == 3 && names() == found)
        session.editor.redo()
        #expect(names() == found)
        session = await reopen(session)
        #expect(names() == found)
        #expect(await session.close())
    }

    /// Typing another number takes the last step back and makes it anew. Nobody has left anything there.
    @Test func correctingAStepMakesNoBranch() async throws {
        let session = await open(try store.create(.starter(), name: "Typed")), editor = session.editor
        for name in ["a", "b"] { editor.inOneStep { editor.change { $0.objects[0].name = name } } }
        editor.undo()
        editor.inOneStep { editor.change { $0.objects[0].name = "c" } }
        func places() -> [ProjectHistory.State.Place] { editor.document.history.timeline.map(\.place) }
        #expect(places() == [.past, .past, .aside, .present])
        editor.takeBackLastChange()
        editor.inOneStep { editor.change { $0.objects[0].name = "d" } }
        #expect(places() == [.past, .past, .aside, .present])
        try await editor.goBack(to: editor.document.history.timeline[2])
        #expect(editor.project.objects[0].name == "b" && places() == [.past, .past, .aside, .past, .present])
        editor.undo()
        #expect(editor.project.objects[0].name == "d")
        #expect(await session.close())
    }

    /// Whoever undoes and draws again all day leaves many branches behind. The oldest of them go, and no step of the present does.
    @Test func branchesDoNotPileUp() async throws {
        let session = await open(try store.create(.starter(), name: "Pile")), editor = session.editor
        for index in 0..<150 {
            editor.inOneStep { editor.change { $0.objects[0].name = "left \(index)" } }
            editor.undo()
            editor.inOneStep { editor.change { $0.objects[0].name = "\(index)" } }
        }
        let places = editor.document.history.timeline.map(\.place), older = Array(repeating: ProjectHistory.State.Place.past, count: 51), newer = Array(repeating: [ProjectHistory.State.Place.aside, .past], count: 100)
        #expect(places == older + newer.joined().dropLast() + [.present])
        #expect(await session.save())
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.item.url.appending(path: "History").path(percentEncoded: false)).count == 104)
        for _ in 0..<150 { editor.undo() }
        #expect(!editor.canUndo)
        for _ in 0..<150 { editor.redo() }
        #expect(editor.project.objects[0].name == "149")
        #expect(await session.close())
    }

    /// Somebody who starts to draw in the moment that the app is stopped still gets a history that fits.
    @Test func aDragInProgressIsSavedToo() async throws {
        let session = await open(try store.create(.starter(), name: "Drag")), editor = session.editor, sheet = editor.project.sheets[0].id
        let empty = try look(editor.project)
        editor.beginChange()
        for x in 0..<3 {
            editor.changeMesh { $0.setFace([.zero, .right, .right + .up, .up].map { $0 + SIMD3(Float(x), 0, 0) }, uv: [.zero, .zero, .zero, .zero], sheet: sheet) }
        }
        // The system saves whenever it wants to.
        session.file.updateChangeCount(.done)
        #expect(await session.save())
        let copy = await open(try store.duplicate(session.item))
        #expect(copy.editor.project.layers[0].mesh.faces.count == 3 && copy.editor.canUndo)
        copy.editor.undo()
        #expect(try look(copy.editor.project) == empty)
        editor.endChange()
        #expect(session.file.document.history.past.count == 1)
        #expect(await session.close())
        #expect(await copy.close())
    }

    /// Without this, saving would take longer with every step.
    @Test func savingOnlyWritesWhatIsNew() async throws {
        let session = await open(try store.create(.starter(), name: "Pages")), editor = session.editor, files = FileManager.default
        for index in 0..<200 { editor.inOneStep { editor.change { $0.objects[0].name = "\(index)" } } }
        #expect(await session.save())
        let history = session.item.url.appending(path: "History"), images = session.item.url.appending(path: "Images")
        func numbers(_ folder: URL) throws -> [String: Int] {
            Dictionary(uniqueKeysWithValues: try files.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).map { name in
                let values = try files.attributesOfItem(atPath: folder.appending(path: name).path(percentEncoded: false))
                return (name, values[.systemFileNumber] as? Int ?? 0)
            })
        }
        let (pages, pictures) = (try numbers(history), try numbers(images))
        #expect(pages.count == 5)
        editor.inOneStep { editor.change { $0.objects[0].name = "new" } }
        #expect(await session.save())
        let (later, laterPictures) = (try numbers(history), try numbers(images))
        // Three full pages are the same files as before, the last page and the list are new.
        #expect(later.count == 5 && pages.filter { later[$0.key] == $0.value }.count == 3)
        #expect(laterPictures == pictures)
        editor.inOneStep { editor.change { $0.sheets[0].layers[0].image[0, 0] = .white } }
        #expect(await session.save())
        #expect(try numbers(images) != pictures)
        #expect(await session.close())
        let reopened = await open(session.item)
        #expect(reopened.editor.project.sheets[0].layers[0].image[0, 0] == .white)
        #expect(await reopened.close())
    }

    /// An older version of the app, or another app, may change the project and leave the history alone.
    @Test func aHistoryOfAnotherStateIsIgnored() async throws {
        var session = await open(try store.create(.starter(), name: "Foreign"))
        for index in 0..<10 { session.editor.inOneStep { session.editor.change { $0.objects[0].name = "\(index)" } } }
        #expect(await session.close())
        let file = session.item.url.appending(path: ProjectPackage.projectFile)
        var project = try ProjectPackage.read(FileWrapper(url: session.item.url))
        project.objects[0].name = "Somebody else"
        try JSONEncoder().encode(project).write(to: file)
        session = await open(session.item)
        #expect(session.editor.project.objects[0].name == "Somebody else" && !session.editor.canUndo)
        #expect(await session.close())
    }

    @Test func brokenPagesEndTheHistory() async throws {
        var session = await open(try store.create(.starter(), name: "Broken"))
        for index in 0..<150 { session.editor.inOneStep { session.editor.change { $0.objects[0].name = "\(index)" } } }
        #expect(await session.close())
        let pages = session.file.document.history.past.pages
        try Data([1, 2, 3]).write(to: session.item.url.appending(path: "History/\(pages[1].id.uuidString)"))
        session = await open(session.item)
        let last = pages[2].count
        for _ in 0..<last { session.editor.undo() }
        #expect(session.editor.project.objects[0].name == "\(149 - last)" && session.editor.canUndo)
        // The page before that cannot be read. The project stays the way it is.
        session.editor.undo()
        #expect(session.editor.project.objects[0].name == "\(149 - last)" && !session.editor.canUndo && session.editor.canRedo)
        session.editor.redo()
        #expect(session.editor.project.objects[0].name == "\(150 - last)")
        #expect(await session.close())
    }

    @Test func templatesAndLibraryObjectsHaveNoHistory() async throws {
        let session = await open(try store.create(.starter(), name: "Plain"))
        session.editor.inOneStep { session.editor.change { $0.objects[0].name = "Changed" } }
        #expect(await session.close())
        let wrapper = try ProjectPackage.write(try await ProjectPackage.load(session.item.url))
        #expect(wrapper.fileWrappers?["History"] == nil)
        #expect(FileManager.default.fileExists(atPath: session.item.url.appending(path: "History").path(percentEncoded: false)))
    }

    /// Months of work must neither fill the iPad nor make anybody wait.
    @Test func aLongHistoryStaysSmallAndFast() async throws {
        let project = try #require(StarterScene.island.open()), clock = ContinuousClock()
        var session = await open(try store.create(project, name: "Long"))
        let editor = session.editor, sheet = editor.project.sheets[0].id
        let work = clock.measure {
            for index in 0..<1500 {
                editor.inOneStep {
                    if index % 3 == 0 {
                        editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: index % 90, y: index % 70, width: 12, height: 12))) { x, y, _ in RGBA(r: UInt8(x % 256), g: UInt8(y), b: UInt8(index % 256), a: 255) } }
                    } else {
                        editor.changeMesh { $0.setFace([.zero, .right, .right + .up, .up].map { $0 + SIMD3(Float(index), 20, 0) }, uv: [.zero, .zero, .zero, .zero], sheet: sheet) }
                    }
                }
            }
        }
        var saved = false
        let first = await clock.measure { saved = await session.save() }
        editor.inOneStep { editor.change { $0.objects[0].name = "One more" } }
        let second = await clock.measure { saved = await session.save() && saved }
        #expect(saved)
        let size = session.file.document.history.pages.reduce(0) { $0 + $1.size }
        #expect(await session.close())
        let file = ProjectFile(session.item.url)
        let opening = await clock.measure { _ = await file.openProject() }
        session = ProjectSession(file: file, item: session.item)
        let undo = clock.measure { for _ in 0..<200 { session.editor.undo() } }
        // The list is made anew with every step while it is on screen, and people may want to look at the very first one.
        var rows = 0, found: Project?
        let listing = clock.measure { rows = ProjectHistory.chapters(of: session.editor.document.history.timeline).count }
        let finding = await clock.measure { _ = await session.editor.document.history.find([ProjectHistory.beginning], from: session.editor.project) { found = $1 } }
        print("HISTORY 1500 steps: \(work) to make, \(first) to save, \(second) to save one more, \(size / 1024) KB, \(opening) to open, \(undo) to take back 200, \(listing) for \(rows) rows, \(finding) to the beginning")
        #expect(try look(#require(found)) == look(project) && listing < .milliseconds(20))
        #expect(size < 4 << 20)
        #expect(await session.close())
    }
}

/// The same numbers every time.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
