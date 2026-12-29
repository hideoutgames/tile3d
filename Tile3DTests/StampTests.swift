import Foundation
import simd
import Testing
@testable import Tile3D

/// Drawing with whole objects.
@MainActor @Suite(.serialized) struct StampTests {
    private static let size = CGSize(width: 1200, height: 800)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private let tree: UUID
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// A tree of one block, with wide ground of its own beside it.
    init() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.objects[0].name = "Tree"
        project.objects[0].origin = SIMD3(0.5, 0, 0.5)
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in Self.uv }, sheet: sheet)
        tree = project.objects[0].id
        editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(0, 0, 0), yaw: 0.4, pitch: 0.9, distance: 30)
        CanvasSettings.shared.snapsToTile = true
        CanvasSettings.shared.snapPixels = 1
        editor.modeling.paint(with: .object(tree))
    }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>, steps: Int = 6) {
        editor.inOneStep {
            modeling.beginStroke(touch(start))
            for step in 1...steps { modeling.moveStroke(touch(simd_mix(start, end, SIMD3(repeating: Float(step) / Float(steps))))) }
            modeling.endStroke()
        }
    }

    private var copies: [SceneObject] { editor.project.objects.filter { $0.id != tree } }

    @Test func aTapPlantsALinkedCopy() {
        editor.inOneStep { modeling.tap(touch(SIMD3(4, 0, 2))) }
        #expect(copies.count == 1 && editor.project.linkedCopies(of: tree).count == 2)
        #expect(simd_distance(copies[0].origin, SIMD3(4, 0, 2)) < 0.1)
        #expect(editor.project.activeObjectID == tree && modeling.tool == .stamp)
        let scale = simd_length(copies[0].link!.placement.matrix.columns.0)
        #expect(scale > 0.82 && scale < 1.21)
        editor.undo()
        #expect(copies.isEmpty)
    }

    /// The next tap is meant for the canvas, so the choice closes by itself, unless there is more to choose.
    @Test func choosingAnObjectClosesTheChoice() {
        for mixes in [false, true] {
            (modeling.stamp.mixes, modeling.showsStampSources) = (mixes, true)
            modeling.chooseStampSource(.library("Bush"))
            #expect(modeling.showsStampSources == mixes)
        }
        modeling.showsStampSources = false
    }

    /// The button in the bar shows it.
    @Test func chanceIsOnUntilNothingIsLeftOfIt() {
        var stamp = ObjectStamp()
        #expect(stamp.varies)
        stamp.turn = .none
        #expect(stamp.varies)
        stamp.variation = 0
        #expect(!stamp.varies)
        stamp.turn = .quarters
        #expect(stamp.varies)
    }

    /// A forest takes one row in the list, until somebody wants to see every tree.
    @Test func whatIsPaintedSharesARow() throws {
        editor.inOneStep { modeling.tap(touch(SIMD3(4, 0, 2))) }
        #expect(editor.sharedLinks == [try #require(copies[0].link?.group)])
        editor.sharedLinks = []
        editor.inOneStep { modeling.tap(touch(SIMD3(-4, 0, 2))) }
        #expect(copies.count == 2 && editor.sharedLinks.isEmpty)
    }

    @Test func aDragPlantsARowWithRoomBetween() {
        modeling.stamp.variation = 0
        drag(SIMD3(-6, 0, 5), SIMD3(6, 0, 5), steps: 2)
        // Twelve of them would touch each other.
        #expect(copies.count >= 8 && copies.count <= 12, "\(copies.count)")
        for (index, a) in copies.enumerated() { for b in copies[(index + 1)...] { #expect(simd_distance(a.origin, b.origin) > 0.99) } }
        #expect(copies.allSatisfy { abs($0.origin.y) < 1e-4 && abs($0.origin.z - 5) < 0.6 })
        // Going over them again finds no room, and nothing grows on top of another one.
        let count = copies.count
        drag(SIMD3(-5.5, 0, 5), SIMD3(5.5, 0, 5))
        #expect(copies.count <= count + 2)
        #expect(copies.allSatisfy { abs($0.origin.y) < 1e-4 })
        let steps = editor.document.history.past.count
        #expect(steps == 2 || steps == 1)
    }

    @Test func thingsStandOnWhateverIsBelow() {
        editor.inOneStep {
            editor.change { project in
                var ground = SceneObject.empty(named: "Hill")
                ground.layers[0].mesh.addBlock(at: SIMD3(4, 0, 4), size: 2, uv: { _ in Self.uv }, sheet: project.sheets[0].id)
                project.add(ground)
            }
        }
        editor.inOneStep { modeling.tap(touch(SIMD3(5, 2, 5))) }
        let top = copies.first { $0.name.hasPrefix("Tree") }
        #expect(abs((top?.origin.y ?? 0) - 2) < 0.01)
        // Walls are not for standing.
        let before = editor.project.objects.count
        editor.inOneStep { modeling.tap(touch(SIMD3(5, 1, 6))) }
        #expect(editor.project.objects.count == before)
    }

    @Test func equalCopiesStayOnTheGrid() {
        (modeling.stamp.turn, modeling.stamp.variation) = (.quarters, 0)
        editor.inOneStep { modeling.tap(touch(SIMD3(4.3, 0, 2.2))) }
        #expect(simd_distance(copies[0].origin, SIMD3(4, 0, 2)) < 1e-4)
        modeling.stamp.isLinked = false
        editor.inOneStep { modeling.tap(touch(SIMD3(8.1, 0, 2.2))) }
        #expect(copies.count == 2 && copies.filter { $0.link != nil }.count == 1)
    }

    @Test func theEraserOnlyTakesWhatWasPainted() {
        modeling.stamp.variation = 0
        editor.inOneStep { modeling.tap(touch(SIMD3(4, 0, 2))) }
        editor.inOneStep { modeling.tap(touch(SIMD3(8, 0, 2))) }
        editor.change { project in
            var house = SceneObject.empty(named: "House")
            house.layers[0].mesh.addBlock(at: SIMD3(-6, 0, 2), size: 1, uv: { _ in Self.uv }, sheet: project.sheets[0].id)
            project.add(house)
        }
        modeling.isErasingStamps = true
        drag(SIMD3(-5.5, 1, 2.5), SIMD3(8, 0.6, 2.2), steps: 40)
        #expect(editor.project.objects.contains { $0.name == "House" })
        // One tree always stays to paint with, and it can be any of them.
        #expect(editor.project.objects.count { $0.name.hasPrefix("Tree") } == 1)
        #expect(modeling.stampSources.count == 1)
        modeling.isErasingStamps = false
        editor.inOneStep { modeling.tap(touch(SIMD3(0, 0, 8))) }
        #expect(editor.project.objects.count { $0.name.hasPrefix("Tree") } == 2)
    }

    @Test func filesFromTheLibraryJoinTheProjectOnce() async throws {
        let name = "Stamp \(UUID().uuidString.prefix(6))"
        var file = Project.starter()
        file.pixelsPerUnit = 32
        file.sheets[0].layers[0].image[0, 0] = .black
        file.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in Self.uv }, sheet: file.sheets[0].id)
        file.objects[0].origin = SIMD3(0.5, 0, 0.5)
        let item = try await Shelf.objects.save(file, name: name)
        defer { try? Shelf.objects.delete(item) }
        try await modeling.paint(with: item)
        #expect(modeling.tool == .stamp && modeling.stampSources == [.library(name)])
        (modeling.stamp.turn, modeling.stamp.variation) = (.quarters, 0.4)
        for x in 0..<4 { editor.inOneStep { modeling.tap(touch(SIMD3(Float(x) * 5 - 8, 0, 6))) } }
        #expect(copies.count == 4 && editor.project.sheets.count == 2)
        #expect(copies.allSatisfy { editor.project.linkedCopies(of: $0.id).count == 4 })
        // Its pixels are half as large, so it is twice as large here. No copy adds to the chance of the first one.
        for copy in copies {
            let width = copy.bounds!.max.y - copy.bounds!.min.y
            #expect(width > 2 / 1.41 && width < 2 * 1.41)
        }
        // The settings come back with the project, and with them the trees that are there.
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        #expect(memory.modeling.stamp == modeling.stamp && memory.modeling.stamp?.originals[name] != nil)
    }
}
