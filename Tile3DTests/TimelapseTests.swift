import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import simd
import Synchronization
import Testing
@testable import Tile3D

/// A timelapse shows every step that led to the model, and nothing else.
@MainActor @Suite(.serialized) struct TimelapseReelTests {
    private let folder: URL
    private let store: ProjectStore

    init() throws {
        let name = "TimelapseTests-\(UUID().uuidString)"
        folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: name))
    }

    private func open(_ item: ProjectItem) async -> ProjectSession {
        let file = ProjectFile(item.url)
        #expect(await file.openProject())
        return ProjectSession(file: file, item: item)
    }

    /// What a picture of a project depends on, down to the last pixel, and everything that is there.
    private struct Seen: Hashable {
        /// Only a digest of all of it, because there are hundreds of states to compare.
        struct Things: Hashable {
            private let digest: SHA256Digest

            init(_ layers: [ModelLayer], _ sheets: [[PixelLayer]]) {
                var hash = SHA256()
                // Every list comes with its length, so nothing can move from one into the next.
                func add<Value>(_ values: [Value]) {
                    withUnsafeBytes(of: values.count) { hash.update(bufferPointer: $0) }
                    values.withUnsafeBytes { hash.update(bufferPointer: $0) }
                }
                for mesh in layers.map(\.mesh) {
                    add(mesh.vertices.map { SIMD4($0.position, 0) })
                    add(mesh.faces.map(\.corners))
                    add(mesh.faces.map(\.uv))
                    add(mesh.faces.map(\.sheet))
                    add(mesh.faces.map(\.tints))
                    add(mesh.faces.map(\.isSmooth))
                }
                for images in sheets.map({ $0.map(\.image) }) {
                    add(images.map(\.width))
                    for image in images { add(image.pixels) }
                }
                digest = hash.finalize()
            }
        }

        var look: Things, content: Things

        init(_ project: Project) {
            let layers = project.objects.flatMap { object in object.layers.map { ($0, object.isVisible && $0.isVisible) } }.filter { !$0.0.mesh.isEmpty && !$0.0.isCollision }
            look = Things(layers.filter(\.1).map(\.0), project.sheets.map { $0.layers.filter(\.isVisible) })
            content = Things(layers.map(\.0), project.sheets.map(\.layers))
        }
    }

    /// A project with a layer for each of a few boxes. They all show the first tile of the sheet.
    private func editor(boxes: Int = 1) -> Editor {
        let editor = Editor(document: ProjectDocument(project: .starter()))
        for index in 0..<boxes { editor.inOneStep { addBox(editor, at: Float(index) * 2) } }
        return editor
    }

    private func addBox(_ editor: Editor, at x: Float) {
        let sheet = editor.project.sheets[0].id
        editor.changeMesh { $0.addBlock(at: SIMD3(x, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) }
    }

    private func paint(_ editor: Editor, x: Int, y: Int, _ color: UInt8) {
        editor.inOneStep { editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: x, y: y, width: 3, height: 3))) { _, _, _ in RGBA(r: color, g: 1, b: 2, a: 255) } } }
    }

    private func reel(_ editor: Editor, _ subject: TimelapseSubject = .scene, mostParts: Int = 24) async throws -> TimelapseReel {
        try await TimelapseReel.read(editor.document.history, of: editor.project, showing: subject, mostParts: mostParts)
    }

    /// One of many things that people do to a project. Some of them cannot be seen.
    private func change(_ editor: Editor, _ round: Int, with random: inout SeededRandom) {
        editor.inOneStep {
            switch random.next() % 10 {
            case 0, 1, 2: addBox(editor, at: Float(random.next() % 60))
            case 3: editor.change { $0.layers[0].mesh.updateVertices(0..<min($0.layers[0].mesh.vertices.count, 4)) { $1.position.y += 1 } }
            case 4: editor.changeMesh { if $0.faces.count > 8 { $0.removeFaces([0, $0.faces.count / 2]) } }
            case 5, 6:
                let x = Int(random.next() % 60), y = Int(random.next() % 60), color = RGBA(r: UInt8(round % 256), g: 9, b: 7, a: 255)
                editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: x, y: y, width: 9, height: 3))) { _, _, _ in color } }
            case 7: editor.change(.rename) { $0.objects[0].name = "Object \(round)" }
            case 8: editor.change(.show) { $0.objects[0].layers[0].isVisible.toggle() }
            default: editor.change { $0.objects[0].clips.append(Clip(name: "Clip \(round)")) }
            }
        }
    }

    /// Works like people do: with changes, steps back and forward, looks into the past and a break now and then. In the end, every state of the
    /// timelapse is the one that was there, and all of them look different.
    @Test(arguments: [(11, 24), (12, 2), (13, 1)] as [(UInt64, Int)]) func everyMomentIsTheRealOne(_ seed: UInt64, mostParts: Int) async throws {
        var random = SeededRandom(seed: seed), session = await open(try store.create(.starter(), name: "Film \(seed)"))
        // How everything looked after so many steps.
        var seen = [0: Seen(session.editor.project)], breaks = 0
        for round in 0..<340 {
            let editor = session.editor
            switch random.next() % 80 {
            case 0..<65: change(editor, round, with: &random)
            case 65..<71: for _ in 0...random.next() % 5 { editor.undo() }
            case 71..<77: for _ in 0...random.next() % 5 { editor.redo() }
            case 77, 78:
                let states = editor.document.history.timeline.filter { $0.place == .past || $0.place == .aside }
                if let state = states.randomElement(using: &random) { try await editor.goBack(to: state) }
            default:
                // Closing takes half a second, so there are only a few of these.
                #expect(await session.close())
                session = await open(session.item)
                breaks += 1
            }
            seen[session.editor.document.history.position] = Seen(session.editor.project)
        }
        #expect(breaks > 1)
        let editor = session.editor, last = editor.document.history.position
        let reel = try await reel(editor, mostParts: mostParts), states = TimelapseStates(reel)
        #expect(last > 90 && reel.parts.count <= mostParts && reel.parts[0].first == 0 && reel.parts.last?.last == last)
        for state in Array(0...last) + (0..<60).map({ _ in Int(random.next() % UInt64(last + 1)) }) {
            let project = try #require(await states.project(at: state), "\(state)")
            #expect(Seen(project) == seen[state], "\(state)")
        }
        let all = (0...last).map { seen[$0]! }, film = reel.moments.map { all[$0.state] }
        #expect(film.first?.look == all[0].look && film.last?.look == all[last].look && film.count < last)
        // The long way back: from every state to the one before it, at the time when there was something like it for the first time.
        var path = [last], state = last
        while state >= 0 {
            path.insert(all.firstIndex { $0.content == all[state].content }!, at: 0)
            state = path[0] - 1
        }
        #expect(film.map(\.look) == path.reduce(into: [Seen.Things]()) { if $0.last != all[$1].look { $0.append(all[$1].look) } })
        #expect(Set(film.map(\.content)).count >= film.count - 1 && film.count > 8, "\(film.count)")
        #expect(await session.close())
    }

    /// Whatever can't be seen is no part of it, and neither is what was taken back in one way or another.
    @Test func onlyWhatCanBeSeenCounts() async throws {
        let editor = editor(boxes: 3), usual = try await reel(editor).moments.map(\.state)
        #expect(usual == [0, 1, 2, 3])
        editor.inOneStep { editor.change(.rename) { $0.objects[0].name = "Tree" } }
        editor.inOneStep { editor.change(.addBone) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        for isLocked in [true, false] { editor.inOneStep { editor.change(.lock) { $0.layers[0].isLocked = isLocked } } }
        #expect(try await reel(editor).moments.map(\.state) == usual)
        // Added and deleted, hidden and shown.
        editor.inOneStep { addBox(editor, at: 40) }
        editor.inOneStep { editor.changeMesh { $0.removeFaces(Set($0.faces.indices.suffix(6))) } }
        for _ in 0..<2 { editor.inOneStep { editor.change(.show) { $0.objects[0].isVisible.toggle() } } }
        #expect(try await reel(editor).moments.map(\.state) == usual)
        // Somebody tries something for a while, and goes back in one step.
        let good = try #require(editor.document.history.timeline.last).id
        for index in 0..<5 { editor.inOneStep { addBox(editor, at: 50 + Float(index)) } }
        #expect(try await reel(editor).moments.count == usual.count + 5)
        try await editor.goBack(to: try #require(editor.document.history.timeline.first { $0.id == good }))
        #expect(try await reel(editor).moments.map(\.state) == usual)
        // They take a look at how it was in the beginning, and go on where they were.
        for id in [ProjectHistory.beginning, good] { try await editor.goBack(to: try #require(editor.document.history.timeline.first { $0.id == id })) }
        #expect(try await reel(editor).moments.map(\.state) == usual)
        editor.inOneStep { addBox(editor, at: 7) }
        let moments = try await reel(editor).moments
        #expect(moments.count == usual.count + 1 && moments.last?.state == editor.document.history.position && moments.allSatisfy { $0.sheet == nil && $0.changesModel })
    }

    /// Somebody hides a part to get at what is behind it, and shows it again later. The part stays a part of the timelapse.
    @Test func hiddenThingsAreStillThere() async throws {
        let editor = editor()
        editor.inOneStep { editor.change { $0.objects.append(SceneObject(name: "Roof", layers: [ModelLayer(name: "Roof")])) } }
        func roof(_ change: @escaping (inout SceneObject) -> Void) { editor.inOneStep { editor.change { change(&$0.objects[1]) } } }
        let sheet = editor.project.sheets[0].id
        for index in 0..<4 { roof { $0.layers[0].mesh.addBlock(at: SIMD3(Float(index), 4, 0), size: 1, uv: { _ in [.zero, .zero, .zero, .zero] }, sheet: sheet) } }
        roof { $0.isVisible = false }
        for index in 3..<6 { editor.inOneStep { addBox(editor, at: Float(index)) } }
        roof { $0.isVisible = true }
        // The empty layer cannot be seen. The roof goes away together with the first step behind it, and is back in the end.
        #expect(try await reel(editor).moments.map(\.state) == [0, 1, 3, 4, 5, 6, 8, 9, 10, 11])
        for isVisible in [false, true, false, true] { roof { $0.isVisible = isVisible } }
        #expect(try await reel(editor).moments.map(\.state) == [0, 1, 3, 4, 5, 6, 8, 9, 10, 15])
        // Without the roof, nobody sees that it was ever there.
        roof { $0.isVisible = false }
        #expect(try await reel(editor).moments.map(\.state) == [0, 1, 3, 4, 5, 6, 8, 9, 10])
    }

    /// Strokes on a tile that the model shows can be seen there. All others only count for the sheet.
    @Test func strokesKnowWhetherTheModelShowsThem() async throws {
        let editor = editor(), sheet = editor.project.sheets[0].id
        paint(editor, x: 2, y: 2, 200)
        paint(editor, x: 40, y: 40, 210)
        var hidden = PixelLayer(name: "", image: PixelImage(width: editor.project.sheets[0].width, height: editor.project.sheets[0].height))
        hidden.isVisible = false
        editor.inOneStep { editor.change { $0.sheets[0].layers.append(hidden) } }
        // On a layer that nobody sees.
        editor.inOneStep { editor.change { $0.sheets[0].layers[1].image[3, 3] = RGBA(r: 9, g: 9, b: 9, a: 255) } }
        let moments = try await reel(editor).moments
        #expect(moments.map(\.sheet) == [nil, nil, sheet, sheet] && moments.map(\.changesModel) == [true, true, true, false])
    }

    /// The timelapse of a single layer or folder has nothing else in it.
    @Test func aLayerHasATimelapseOfItsOwn() async throws {
        let editor = editor()
        var other = SceneObject(name: "Other", layers: [ModelLayer(name: "Other")])
        other.layers[0].mesh.addBlock(at: SIMD3(9, 0, 0), size: 1, uv: { _ in [.zero, .zero, .zero, .zero] }, sheet: editor.project.sheets[0].id)
        editor.inOneStep { editor.change { $0.objects.append(other) } }
        editor.inOneStep { addBox(editor, at: 3) }
        editor.inOneStep { editor.change { project in project.objects[1].layers[0].mesh.updateVertices(0..<4) { $1.position.y += 2 } } }
        let moments = try await reel(editor, .only(other.id)).moments
        #expect(moments.map(\.state) == [0, 2, 4] && moments[0].points.isEmpty && !moments[1].points.isEmpty)
        let states = TimelapseStates(try await reel(editor, .only(other.id)))
        for (state, count) in [(0, 0), (2, 6), (3, 6), (4, 6)] {
            let scene = try #require(await states.scene(at: state))
            #expect(scene.objects.count == 1 && scene.allLayers.reduce(0) { $0 + $1.mesh.faces.count } == count, "\(state)")
        }
    }

    /// Strokes on a sheet that a layer never shows are no part of its timelapse. Those on its own one are, even from before the first tile was there.
    @Test func aLayerOnlyHasItsOwnSheets() async throws {
        let editor = editor(), other = SceneObject(name: "Other", layers: [ModelLayer(name: "Other")])
        func paint(_ sheet: Int, _ color: UInt8) {
            editor.inOneStep { editor.change { $0.sheets[sheet].layers[0].image.recolor(PixelMask(PixelRect(x: 0, y: 0, width: 3, height: 3))) { _, _, _ in RGBA(r: color, g: 1, b: 2, a: 255) } } }
        }
        editor.inOneStep { editor.change { $0.sheets.append(Sheet(name: "Own", image: PixelImage(width: 32, height: 32, fill: .black), tileSize: 16)) } }
        let own = editor.project.sheets[1].id, shared = editor.project.sheets[0].id
        paint(1, 10)
        paint(0, 20)
        editor.inOneStep { editor.change { $0.objects.append(other) } }
        editor.inOneStep { editor.change { $0.objects[1].layers[0].mesh.addBlock(at: SIMD3(9, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: own) } }
        paint(0, 30)
        paint(1, 40)
        let moments = try await reel(editor, .only(other.id)).moments
        #expect(moments.map(\.state) == [0, 2, 3, 6, 8] && moments.map(\.sheet) == [nil, nil, own, nil, own] && moments.map(\.changesModel) == [true, false, false, true, true])
        // A tile that showed another sheet for a while brings that one along for as long as it did.
        editor.inOneStep { editor.change { $0.objects[1].layers[0].mesh.updateFaces { $1.sheet = shared } } }
        paint(0, 50)
        paint(1, 60)
        editor.inOneStep { editor.change { $0.objects[1].layers[0].mesh.updateFaces { $1.sheet = own } } }
        paint(0, 70)
        #expect(try await reel(editor, .only(other.id)).moments.map(\.state) == [0, 2, 3, 6, 8, 9, 10, 11, 12])
        // In the scene, all of them count.
        #expect(try await reel(editor).moments.map(\.sheet).filter { $0 == shared }.count == 4)
    }

    /// The history leaves out the tiles of levels, because they can be made again. A timelapse has all of them the way they were.
    @Test func aLevelIsPartOfIt() async throws {
        let editor = Editor(document: ProjectDocument(project: LevelPictures.village())), flower = editor.project.layers[1].level![SIMD2(4, 2)].floor
        var seen = [Seen(editor.project)]
        for index in 0..<48 {
            let place = SIMD2(index % 16, 12 + index / 16)
            editor.inOneStep {
                editor.change {
                    if index % 3 == 0 { $0.layers[1].level![place].floor = flower } else { $0.layers[0].level![place].setHeight(index % 5 + 2) }
                }
            }
            seen.append(Seen(editor.project))
        }
        #expect(Set(seen.map(\.look)).count == 49)
        let reel = try await reel(editor), states = TimelapseStates(reel)
        #expect(reel.moments.map(\.state) == Array(0...48) && reel.moments.allSatisfy(\.changesModel))
        for state in [48, 0, 1, 2, 30, 29, 28, 47, 5] + Array(0...48) {
            let project = try #require(await states.project(at: state))
            #expect(Seen(project) == seen[state], "\(state)")
        }
    }

    /// Weeks of work are read while people still look for the button, and go by without a stop.
    @Test func aLongHistoryIsQuick() async throws {
        let editor = Editor(document: ProjectDocument(project: try #require(StarterScene.island.open()))), clock = ContinuousClock(), sheet = editor.project.sheets[0].id
        for index in 0..<1500 {
            editor.inOneStep {
                if index % 3 == 0 {
                    editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: index % 90, y: index % 70, width: 12, height: 12))) { x, y, _ in RGBA(r: UInt8(x % 256), g: UInt8(y % 256), b: UInt8(index % 256), a: 255) } }
                } else {
                    editor.changeMesh { $0.setFace([.zero, .right, .right + .up, .up].map { $0 + SIMD3(Float(index), 20, 0) }, uv: [.zero, .zero, .zero, .zero], sheet: sheet) }
                }
            }
        }
        var reel: TimelapseReel?
        let reading = try await clock.measure { reel = try await self.reel(editor) }, states = TimelapseStates(try #require(reel)), moments = reel?.moments ?? []
        var found = 0
        // As many as a video of twenty seconds has images.
        let playing = await clock.measure { for index in 0..<600 where await states.scene(at: moments[index * moments.count / 600].state) != nil { found += 1 } }
        print("TIMELAPSE 1500 steps: \(reading) to read, \(playing) for 600 images, \(moments.count) moments")
        #expect(moments.count > 1400 && found == 600)
    }

    // MARK: Views

    /// Every step knows from where somebody looked, also after it was taken back, made again, saved and opened.
    @Test func stepsRememberTheView() async throws {
        var session = await open(try store.create(.starter(), name: "Views"))
        var editor = session.editor
        func views() -> [Float?] { editor.document.history.past.notes.map { $0.view.map { ($0.yaw * 100).rounded() / 100 } } }
        for index in 0..<90 {
            // Most steps are made from the same place as the one before.
            if index % 7 == 0 { (editor.camera.yaw, editor.camera.target.x) = (Float(index) / 50, Float(index)) }
            editor.inOneStep { addBox(editor, at: Float(index)) }
        }
        let expected = (0..<90).map { Float?(((Float($0 / 7 * 7) / 50) * 100).rounded() / 100) }
        #expect(views() == expected)
        for _ in 0..<40 { editor.undo() }
        for _ in 0..<40 { editor.redo() }
        #expect(views() == expected)
        // Without a view, as in Export, a step is one like those of older versions.
        editor.mode = .export
        editor.inOneStep { addBox(editor, at: 200) }
        #expect(await session.close())
        session = await open(session.item)
        editor = session.editor
        #expect(views() == expected + [nil])
        #expect(editor.document.history.past.notes[88].view?.target.x == 84 && editor.document.history.past.notes[88].view?.pitch == 0.5)
        #expect(try await reel(editor).moments.map { $0.view?.target.x }.prefix(9) == [nil, 0, 0, 0, 0, 0, 0, 0, 7])
        #expect(await session.close())
    }

    @Test func viewsAreShortAndNeverWrong() throws {
        let view = StepView(target: SIMD3(1, 2, 3), yaw: 0.5, pitch: 0.25, distance: 8), other = StepView(target: SIMD3(-1, 2, 3), yaw: 7, pitch: -0.25, distance: 80)
        let views = Array(repeating: StepView?.some(view), count: 60) + [nil, nil, other, view], stored = try #require(StoredViews(views)), file = try JSONEncoder().encode(stored)
        #expect(file.count < 200)
        let result = try #require(try JSONDecoder().decode(StoredViews.self, from: file).views(of: 64))
        #expect(result[0] == view && result[59] == view && result[60] == nil && result[61] == nil && result[63] == view)
        // One turn more makes no difference.
        #expect(abs((result[62]?.yaw ?? 0) - (7 - 2 * .pi)) < 1e-5)
        #expect(stored.views(of: 63) == nil && StoredViews([nil, nil]) == nil && StoredViews([]) == nil)
    }
}

/// Every image of a timelapse has its moment, its view and its corner.
@MainActor struct TimelapseCutTests {
    private static let sheet = UUID()

    /// A tower that grows by one block with every step.
    private func reel(_ count: Int, views: (Int) -> StepView? = { _ in nil }, strokes: Set<Int> = [], hidden: Set<Int> = []) -> TimelapseReel {
        let moments = (0..<count).map { index -> TimelapseReel.Moment in
            let height = Float(index), corners = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 1)]
            return TimelapseReel.Moment(
                state: index * 2, view: views(index), changesModel: !hidden.contains(index), sheet: strokes.contains(index) ? Self.sheet : nil,
                points: index == 0 ? [] : corners + corners.map { $0 + SIMD3(0, height, 0) })
        }
        return TimelapseReel(subject: .scene, moments: moments, parts: [])
    }

    private func frame(_ aspect: Float = 1, isFitted: Bool = true) -> TimelapseCut.Frame {
        var camera = PictureCamera.first
        (camera.target, camera.distance, camera.isFitted) = (SIMD3(0.5, 20, 0.5), 60, isFitted)
        return TimelapseCut.Frame(camera: camera, aspect: aspect)
    }

    private func settings(_ camera: TimelapseSettings.Camera, seconds: Int = 20, showsSheets: Bool = true) -> TimelapseSettings { TimelapseSettings(seconds: seconds, camera: camera, showsSheets: showsSheets) }

    /// Few steps or thousands of them: it is as long as somebody wants, goes only forward, and ends with the finished model for some seconds. It begins
    /// with the first block, because there is nothing to see before that.
    @Test(arguments: [2, 40, 600, 5000], [10, 20, 120]) func everyStepGetsTheSameTime(count: Int, seconds: Int) {
        for rate in [30, 15, 25, 100 / 7] as [Double] {
            let cut = TimelapseCut(reel(count), settings(.still, seconds: seconds), framesPerSecond: rate, frame: frame()), states = cut.images.map(\.state), last = (count - 1) * 2
            #expect(states.count == Int((Double(seconds) * rate).rounded()) && states[0] == 2 && states.last == last)
            #expect(zip(states, states.dropFirst()).allSatisfy { $0 <= $1 })
            let rest = Double(states.count { $0 == last }) / rate
            #expect(rest >= 2 && rest < (count == 2 ? Double(seconds) + 0.1 : 4.1 + Double(seconds) / Double(count) * 1.2), "\(count), \(seconds), \(rate): \(rest)")
            guard count > 2, count < 500 else { continue }
            // None of them stays longer than another, except for the first and the last one.
            let times = Dictionary(grouping: states.filter { $0 > 2 && $0 < last }) { $0 }.values.map(\.count)
            #expect(times.max()! - times.min()! <= 1 && times.count == count - 3, "\(count), \(seconds), \(rate)")
        }
    }

    /// Whatever is there at that moment is in the picture, and the last image is the one that somebody has composed.
    @Test(arguments: [(.turntable, 50), (.still, 50), (.mine, 50), (.mine, 200)] as [(TimelapseSettings.Camera, Int)], [1, 16.0 / 9, 9.0 / 16] as [Float])
    func theCameraKeepsUpWithTheModel(_ way: (camera: TimelapseSettings.Camera, firstView: Int), aspect: Float) throws {
        let (camera, firstView) = way, reel = reel(200, views: { $0 < firstView ? nil : StepView(target: SIMD3(0.5, Float($0), 0.5), yaw: Float($0) / 20, pitch: 0.4, distance: 30) })
        let size = CGSize(width: 600 * CGFloat(aspect), height: 600), area = CGRect(origin: .zero, size: size)
        // The picture of the finished tower, the way Export composes it.
        var frame = frame(aspect), points = reel.moments[199].points
        let middle = SIMD3<Float>(0.5, 99.5, 0.5)
        if camera == .turntable { points = (0..<16).flatMap { step in points.map { middle + ($0 - middle).turned(by: Float(step) / 16 * 2 * .pi) } } }
        frame.camera.fit(points, around: middle, aspect: CGFloat(aspect))
        let cut = TimelapseCut(reel, settings(camera), framesPerSecond: 30, frame: frame), base = frame.camera.view(in: area, of: size)
        var views: [OrbitCamera] = []
        for index in cut.images.indices {
            var view = base
            cut.aim(&view, at: index)
            views.append(view)
            // People may be so close that not all of it is there, and the camera is on its way to them before.
            guard camera != .mine || firstView == 200 else { continue }
            let moment = reel.moments[cut.images[index].state / 2], seen = moment.points.compactMap { view.project($0, in: size) }
            #expect(seen.count == moment.points.count && seen.allSatisfy { area.insetBy(dx: -1, dy: -1).contains($0) }, "\(index): \(moment.state)")
        }
        let end = try #require(views.last), final = frame.camera
        #expect(simd_distance(end.target, final.target) < final.distance * 0.02 && abs(end.distance / final.distance - 1) < 0.01 && abs(end.pitch - final.pitch) < 0.01)
        #expect(abs((end.yaw - final.yaw).remainder(dividingBy: 2 * .pi)) < 0.03)
        // It never jumps. One turn takes the whole time.
        for (old, new) in zip(views, views.dropFirst()) {
            #expect(abs(new.yaw - old.yaw) < 0.06 && abs(new.pitch - old.pitch) < 0.03 && abs(log(new.distance / old.distance)) < 0.06 && simd_distance(new.target, old.target) < new.distance * 0.06)
        }
        #expect(camera != .turntable || abs(views[views.count - 1].yaw - views[0].yaw - 2 * .pi) < 0.02)
        #expect(camera != .still || views.allSatisfy { $0.yaw == final.yaw && $0.pitch == final.pitch })
        // While the tower is small, the camera is close.
        #expect(views[60].distance < final.distance * 0.3)
    }

    /// As long as no step knows from where somebody looked, the camera goes around, and that far away that something long stays in the picture. In the
    /// end it still arrives where somebody looks at the narrow side.
    @Test(arguments: [1, 16.0 / 9, 9.0 / 16] as [Float]) func withoutViewsAllOfItIsThere(aspect: Float) {
        let moments = (0..<120).map { index in
            TimelapseReel.Moment(state: index, changesModel: true, points: [0, Float(index) / 10 + 1].flatMap { x in [Float(0), 3].flatMap { y in [Float(0), 4].map { SIMD3(x, y, $0) } } })
        }
        let size = CGSize(width: 600 * CGFloat(aspect), height: 600), area = CGRect(origin: .zero, size: size)
        var frame = frame(aspect)
        frame.camera.yaw = .pi / 2
        frame.camera.fit(moments[119].points, around: SIMD3(6.45, 1.5, 2), aspect: CGFloat(aspect))
        let cut = TimelapseCut(TimelapseReel(subject: .scene, moments: moments, parts: []), settings(.mine), framesPerSecond: 30, frame: frame), base = frame.camera.view(in: area, of: size)
        for index in cut.images.indices {
            var view = base
            cut.aim(&view, at: index)
            let seen = moments[cut.images[index].state].points.compactMap { view.project($0, in: size) }
            #expect(seen.count == 8 && seen.allSatisfy { area.insetBy(dx: -1, dy: -1).contains($0) }, "\(index): \(seen)")
        }
    }

    /// Somebody who has moved the picture gets exactly that one, all the time.
    @Test func aChosenViewStays() {
        let frame = frame(isFitted: false), still = TimelapseCut(reel(50), settings(.still), framesPerSecond: 30, frame: frame), turntable = TimelapseCut(reel(50), settings(.turntable), framesPerSecond: 30, frame: frame)
        let view = StepView(target: frame.camera.target, yaw: frame.camera.yaw, pitch: frame.camera.pitch, distance: frame.camera.distance)
        #expect(still.images.allSatisfy { $0.view == view })
        #expect(turntable.images.allSatisfy { $0.view.distance == view.distance && $0.view.pitch == view.pitch && abs($0.view.target.y - view.target.y) < 1e-4 } && turntable.images[0].view == view)
    }

    /// The camera is where people worked, a little later than they were there, and never too close to see what is going on.
    @Test func myViewFollowsPeople() {
        let reel = reel(300) { StepView(target: SIMD3(0.5, Float($0), 0.5), yaw: $0 < 150 ? 0 : 1.5, pitch: 0.3, distance: $0 == 100 ? 0.5 : 40) }
        let cut = TimelapseCut(reel, settings(.mine, seconds: 60), framesPerSecond: 30, frame: frame()), images = cut.images
        func image(_ moment: Int) -> TimelapseCut.Image { images.first { $0.state >= moment * 2 }! }
        #expect(abs(image(75).view.yaw) < 0.01 && abs(image(225).view.yaw - 1.5) < 0.01 && abs(image(225).view.target.y - 225) < 12)
        #expect(images.allSatisfy { $0.view.distance > 5 })
        // Without any view, it goes around the model as well, once at most, and arrives at the picture that somebody has composed.
        for seconds in [10, 20, 120] {
            let views = TimelapseCut(self.reel(300), settings(.mine, seconds: seconds), framesPerSecond: 30, frame: frame()).images.map(\.view), turn = views[views.count - 1].yaw - views[0].yaw
            #expect(turn > 2 && turn < 2 * .pi + 0.01 && abs(views[views.count - 1].yaw - frame().camera.yaw) < 0.01, "\(seconds): \(turn)")
        }
    }

    /// The sheet comes with the first stroke and goes after the last one. It does not flicker when somebody does something else in between.
    @Test func theSheetComesAndGoes() throws {
        let strokes = Set(Array(100..<120) + [130, 131, 260]), reel = reel(400, strokes: strokes, hidden: [130, 260]), rate = 30.0
        let images = TimelapseCut(reel, settings(.still), framesPerSecond: rate, frame: frame()).images, shares = images.map { $0.card?.opacity ?? 0 }
        var stretches: [(first: Int, last: Int)] = []
        for (index, share) in shares.enumerated() where share > 0 { if stretches.last?.last == index - 1 { stretches[stretches.count - 1].last = index } else { stretches.append((index, index)) } }
        #expect(stretches.count == 2 && images.allSatisfy { $0.card == nil || $0.card?.sheet == Self.sheet })
        // Long enough to see what it is, also for a single stroke.
        #expect(stretches.allSatisfy { Double($0.last - $0.first) / rate > 1 })
        #expect(zip(shares, shares.dropFirst()).allSatisfy { abs($0 - $1) < 0.2 } && shares.contains(1) && shares.last == 0)
        for index in images.indices where strokes.contains(images[index].state / 2) { #expect(shares[index] > 0.8, "\(index)") }
        // Without the sheet, strokes that the model does not show are no steps, and neither is the empty beginning.
        let without = TimelapseCut(reel, settings(.still, showsSheets: false), framesPerSecond: rate, frame: frame()).images
        #expect(without.allSatisfy { $0.card == nil && $0.state != 260 && $0.state != 520 } && Set(without.map(\.state)).count == 397)
    }

    /// A new sheet shows nowhere before somebody draws on it, so nobody waits for that either.
    @Test func whatNobodySeesTakesNoTime() {
        var moments = reel(30, strokes: [20]).moments
        for index in [10, 11, 20] { moments[index].changesModel = false }
        let reel = TimelapseReel(subject: .scene, moments: moments, parts: [])
        func states(_ showsSheets: Bool) -> Set<Int> { Set(TimelapseCut(reel, settings(.still, showsSheets: showsSheets), framesPerSecond: 30, frame: frame()).images.map(\.state)) }
        #expect(states(true) == Set((1..<30).map { $0 * 2 }).subtracting([20, 22]) && states(false) == Set((1..<30).map { $0 * 2 }).subtracting([20, 22, 40]))
    }

    /// Nobody waits in front of an empty scene, unless there is a sheet to look at.
    @Test func itBeginsWithTheFirstThingToSee() {
        var moments = reel(30).moments
        for index in 0..<10 { (moments[index].points, moments[index].sheet) = ([], index == 6 ? Self.sheet : nil) }
        let reel = TimelapseReel(subject: .scene, moments: moments, parts: [])
        #expect(TimelapseCut(reel, settings(.still), framesPerSecond: 30, frame: frame()).images[0].state == 12)
        #expect(TimelapseCut(reel, settings(.still, showsSheets: false), framesPerSecond: 30, frame: frame()).images[0].state == 20)
        // With nothing to see at all, it does not fall over.
        for index in moments.indices { moments[index].points = [] }
        #expect(TimelapseCut(TimelapseReel(subject: .scene, moments: moments, parts: []), settings(.turntable), framesPerSecond: 30, frame: frame()).images.allSatisfy { $0.view.distance.isFinite && $0.view.target.x.isFinite })
    }
}

/// From the history to a file, the way Export does it.
@MainActor @Suite(.serialized) struct TimelapseFileTests {
    private static let ground = RGBA(r: 90, g: 160, b: 220, a: 255)

    /// Three boxes, some strokes on the sheet, and a tower. Export is open and has read all of that.
    private func editor(_ settings: TimelapseSettings, format: VideoFormat = .mp4) async -> Editor {
        let editor = Editor(document: ProjectDocument(project: .starter())), export = editor.export!, sheet = editor.project.sheets[0].id
        func addBox(at place: SIMD3<Float>) {
            editor.inOneStep { editor.changeMesh { $0.addBlock(at: place, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) } }
        }
        for index in 0..<3 { addBox(at: SIMD3(Float(index) * 2, 0, 0)) }
        for index in 0..<4 {
            editor.inOneStep { editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: index * 4, y: 0, width: 4, height: 16))) { _, _, _ in RGBA(r: 250, g: UInt8(index * 60), b: 10, a: 255) } } }
        }
        for index in 1..<4 { addBox(at: SIMD3(0, Float(index), 0)) }
        editor.mode = .export
        export.render = RenderSettings()
        (export.render.videoFormat, export.render.videoSide, export.render.gifSide, export.render.pictureSide) = (format, 240, 240, 240)
        (export.render.background, export.render.plainColor, export.render.timelapse) = (.color, Self.ground, settings)
        (export.kind, export.showsTimelapse) = (.video, true)
        export.place(CGRect(x: 40, y: 90, width: 512, height: 512), in: CGSize(width: 1000, height: 700))
        try? await Task.sleep(for: .milliseconds(450))
        await export.readTimelapse()
        return editor
    }

    private func write(_ editor: Editor) async throws -> URL {
        editor.export.start(named: "Test")
        while editor.export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        return try #require(editor.export.sharedFile).url
    }

    /// How far two pictures are apart, from 0 to 255 for every color.
    private func difference(_ a: PixelImage, _ b: PixelImage) -> Double {
        let sum = zip(a.pixels, b.pixels).reduce(0) { sum, pair in
            sum + abs(Int(pair.0.r) - Int(pair.1.r)) + abs(Int(pair.0.g) - Int(pair.1.g)) + abs(Int(pair.0.b) - Int(pair.1.b))
        }
        return Double(sum) / Double(3 * max(a.pixels.count, 1))
    }

    /// Whether the card with the sheet is there. It has a white rim, and nothing else in here is white.
    private func hasCard(_ image: PixelImage) -> Bool {
        let color = image[Int(Double(image.width) * 0.81), Int(Double(image.height) * 0.67)]
        return min(color.r, color.g, color.b) > 215
    }

    /// The video has the length that somebody chose, begins with the first box, and ends with the picture that Export makes of the model.
    @Test(arguments: [VideoFormat.mp4, .gif]) func theFileShowsEveryStep(_ format: VideoFormat) async throws {
        let editor = await editor(TimelapseSettings(seconds: 6, camera: .still), format: format), export = editor.export!
        #expect(export.needs == nil && export.timelapse.reel?.moments.count == 11)
        let plan = export.plan, cut = try #require(plan.cut), url = try await write(editor)
        #expect(url.lastPathComponent == (format == .mp4 ? "Test Timelapse.mp4" : "Test Timelapse.gif"))
        var images: [Int: PixelImage] = [:]
        let stroke = try #require(cut.images.firstIndex { ($0.card?.opacity ?? 0) == 1 }), wanted = [0, stroke, cut.images.count - 1]
        if format == .mp4 {
            let asset = AVURLAsset(url: url), generator = AVAssetImageGenerator(asset: asset)
            #expect(try await asset.load(.duration).seconds == 6 && cut.images.count == 180)
            (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
            for index in wanted { images[index] = PixelImage(try await generator.image(at: CMTime(value: CMTimeValue(index), timescale: 30)).image) }
        } else {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == cut.images.count && Double(cut.images.count) == 6 * plan.framesPerSecond)
            for index in wanted { images[index] = try PixelImage(#require(CGImageSourceCreateImageAtIndex(source, index, nil))) }
        }
        let first = try #require(images[0]), last = try #require(images[wanted[2]])
        #expect(cut.images[0].state == 1 && cut.images[wanted[2]].state == editor.document.history.past.count)
        // The sheet is only there while somebody draws on it.
        #expect(try hasCard(#require(images[stroke])) && !hasCard(first) && !hasCard(last))
        export.kind = .picture
        let picture = try #require(PixelImage(data: Data(contentsOf: try await write(editor))))
        #expect(picture.width == last.width && difference(last, picture) < 4 && difference(first, picture) > 6, "\(difference(last, picture)) \(difference(first, picture))")
    }

    /// A project that has just begun has nothing to show, and says so.
    @Test func withoutStepsThereIsNoTimelapse() async {
        let editor = Editor(document: ProjectDocument(project: Look.cube())), export = editor.export!
        editor.mode = .export
        (export.kind, export.showsTimelapse) = (.video, true)
        await export.readTimelapse()
        #expect(!export.hasSteps && export.timelapse.reel?.isEmpty == true && export.plan.cut == nil && export.plan.count == 1)
        #expect(export.needs.map { String(localized: $0) } == "No steps yet")
        export.showsTimelapse = false
        #expect(export.needs == nil && !export.plan.isTimelapse)
    }

    /// Only the canvas shows the images, which depend on the camera. The panels must not be made again whenever somebody turns the picture.
    @Test func panelsDoNotHearOfTheCamera() async {
        let editor = await editor(TimelapseSettings(seconds: 4)), export = editor.export!
        func hears(of body: () -> Void) -> Bool {
            let news = Mutex(false)
            withObservationTracking(body, onChange: { news.withLock { $0 = true } })
            editor.camera.yaw += 0.1
            return news.withLock { $0 }
        }
        let panels = hears { _ = (export.plainPlan.aspect, export.needs, export.hasSteps, export.timelapse.reel?.hasViews, export.timelapseSource, editor.isNight) }, canvas = hears { _ = export.plan.cut }
        #expect(!panels && canvas)
    }

    /// Nothing is read twice, and a new step is read at once. The canvas gets every state that it asks for a moment later.
    @Test func theHistoryIsOnlyReadWhenItHasChanged() async throws {
        let editor = await editor(TimelapseSettings(seconds: 4)), export = editor.export!, timelapse = export.timelapse, first = try #require(timelapse.reel?.id)
        await export.readTimelapse()
        #expect(timelapse.reel?.id == first && timelapse.scene(at: 2) == nil)
        while timelapse.scene(at: 2) == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(timelapse.scene(at: 2)?.objects.flatMap(\.layers).reduce(0) { $0 + $1.mesh.faces.count } == 12)
        editor.inOneStep { editor.changeMesh { $0.removeFaces([0]) } }
        await export.readTimelapse()
        #expect(timelapse.reel?.id != first && timelapse.reel?.moments.count == 12)
        // Something that nobody can see is no step, and another subject is another story.
        editor.inOneStep { editor.addLayer(named: "Other") }
        await export.readTimelapse()
        #expect(timelapse.reel?.moments.count == 12 && timelapse.reel?.subject == .scene)
        editor.inOneStep { editor.changeMesh { $0.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.project.sheets[0].id) } }
        export.subject = .object(editor.project.activeObjectID)
        await export.readTimelapse()
        #expect(timelapse.reel?.subject == .only(editor.project.activeObjectID) && timelapse.reel?.moments.count { !$0.points.isEmpty } == 1)
        // It takes up memory, so nothing of it stays in the other modes. A file that is being written needs none of that.
        export.start(named: "Test")
        editor.mode = .model
        #expect(export.isWorking && timelapse.reel == nil && !timelapse.isReading && timelapse.scene(at: 2) == nil)
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        let file = try #require(export.sharedFile)
        #expect(file.url.lastPathComponent == "\(editor.project.activeObject.name) Timelapse.mp4")
        editor.mode = .export
        await export.readTimelapse()
        #expect(timelapse.reel != nil)
    }
}
