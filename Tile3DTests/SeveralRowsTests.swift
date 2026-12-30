import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Selecting several rows of the scene list, and moving them together.
@MainActor struct SeveralRowsTests {
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private let folder: UUID
    private static let sheet = UUID()

    /// Apple with the layers Leaf, Stem and Body, then Bowl, a folder with Cherry, Date and Elder, and Fig, whose only layer has three parts.
    init() {
        func box(at x: Float, y: Float = 0) -> Mesh {
            var mesh = Mesh()
            mesh.addBlocks(at: SIMD3(x, y, 0), count: .one, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: Self.sheet)
            return mesh
        }
        var project = Project.starter(), folder = UUID()
        project.objects = ["Apple", "Bowl", "Cherry", "Date", "Elder", "Fig"].enumerated().map { index, name in
            let x = Float(index) * 5
            // The list begins with the last layer.
            var layers = name == "Apple" ? ["Body", "Stem", "Leaf"].enumerated().map { ModelLayer(name: $1, mesh: box(at: x, y: Float($0) * 2)) } : [ModelLayer(name: name + " Layer", mesh: box(at: x))]
            if name == "Fig" { for step in 1...2 { layers[0].mesh.append(box(at: x + Float(step) * 2)) } }
            return SceneObject(name: name, origin: SIMD3(x, 0, 0), layers: layers)
        }
        project.activeObjectID = project.objects[0].id
        folder = project.addFolder(with: Set(project.objects[2...4].map(\.id)), named: "Folder")
        self.folder = folder
        editor = Editor(document: ProjectDocument(project: project))
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.clearSelection()
    }

    // MARK: Helpers

    private func id(_ name: String) -> UUID { editor.project.objects.first { $0.name == name }?.id ?? editor.project.allLayers.first { $0.name == name }!.id }
    private func rows(folded: Set<UUID> = [], showsParts: Bool = false) -> [Project.OutlineRow] {
        editor.project.outline(folded: folded, sharedLinks: editor.sharedLinks, openParts: showsParts ? [id("Fig Layer")] : []) { editor.parts(of: $0).count }
    }
    private func index(_ name: String, in rows: [Project.OutlineRow]) -> Int { rows.firstIndex { $0.item.id == (name == "Folder" ? folder : id(name)) }! }
    private func toggle(_ name: String) { let rows = rows(); editor.toggleRow(rows[index(name, in: rows)]) }
    private func extend(to name: String, folded: Set<UUID> = []) { let rows = rows(folded: folded); editor.selectRows(to: index(name, in: rows), in: rows) }
    private func names(_ ids: Set<UUID>) -> [String] { (editor.project.objects.map { ($0.id, $0.name) } + editor.project.allLayers.map { ($0.id, $0.name) }).filter { ids.contains($0.0) }.map(\.1).sorted() }
    private var chosen: [String] { names(modeling.selection.objects) }
    private var chosenLayers: [String] { names(modeling.selection.layers) }
    private var marked: [String] {
        rows().filter(editor.isMarked).map { row in row.item.id == folder ? "Folder" : names([row.item.id])[0] }
    }
    private func order(in object: String) -> [String] { editor.project.focusing(on: id(object)).layerTree.map(\.layer.name) }
    private var note: String? { editor.notice.map { String(localized: $0.text) } }

    // MARK: Points, edges and faces

    /// With faces in hand, a layer in the list stands for all of its faces, and the same goes for points and edges.
    @Test func aTapSelectsEverythingInALayer() {
        func tap(_ name: String) { let rows = rows(showsParts: true); editor.take(rows[index(name, in: rows)]) }
        for (kind, count) in [(ElementKind.face, 6), (.edge, 12), (.point, 8)] {
            modeling.elementKind = kind
            tap("Bowl")
            let chosen = modeling.selection
            #expect(chosen.faces.count + chosen.edges.count + chosen.points.count == count && editor.project.activeObjectID == id("Bowl") && modeling.elementKind == kind, "\(kind)")
            // Going on with another one leaves nothing behind.
            tap("Leaf")
            #expect(modeling.selection.faces.count + modeling.selection.edges.count + modeling.selection.points.count == count && editor.activeLayer?.name == "Leaf", "\(kind)")
        }
        // Whole layers are still whole.
        modeling.elementKind = .object
        tap("Fig")
        #expect(chosen == ["Fig"])
    }

    /// The next tap on the canvas starts with what is under the finger, instead of taking that away from everything else.
    @Test func aTapOnTheCanvasBeginsAnewAfterThat() {
        modeling.elementKind = .face
        let rows = rows()
        editor.take(rows[index("Bowl", in: rows)])
        #expect(modeling.selection.faces.count == 6)
        editor.camera = OrbitCamera(target: SIMD3(5.5, 0.5, 0.5), yaw: 0.4, pitch: 0.6, distance: 8)
        let size = CGSize(width: 1000, height: 800), spot = editor.camera.project(SIMD3(5.5, 1, 0.5), in: size)!
        modeling.tap(CanvasTouch(location: spot, size: size, camera: editor.camera))
        #expect(modeling.selection.faces.count == 1 && editor.activeLayer?.name == "Bowl Layer")
    }

    /// A part stands for its own faces, and what is locked says so.
    @Test func partsAndLockedLayersAreTakenTheSameWay() {
        modeling.elementKind = .face
        let rows = rows(showsParts: true), part = rows.first { if case .part(_, 1) = $0.item { true } else { false } }!
        editor.take(part)
        #expect(modeling.selection.faces.count == 6 && modeling.scope.heldLayer == id("Fig Layer"))
        editor.take(rows[index("Fig", in: rows)])
        #expect(modeling.selection.faces.count == 18 && modeling.scope.heldLayer == nil)
        editor.setLocked(true, ModelSelection(objects: [id("Bowl")]))
        editor.take(self.rows()[index("Bowl", in: self.rows())])
        #expect(modeling.selection.isEmpty && editor.project.activeObjectID == id("Bowl") && note?.contains("locked") == true, "\(note ?? "")")
    }

    // MARK: Objects

    @Test func aSwipeAddsAndRemoves() {
        toggle("Apple")
        #expect(chosen == ["Apple"] && editor.project.activeObjectID == id("Apple"))
        toggle("Fig")
        #expect(chosen == ["Apple", "Fig"] && marked == ["Apple", "Fig"] && editor.project.activeObjectID == id("Apple"))
        // The next one takes over when the one in hand leaves.
        toggle("Apple")
        #expect(chosen == ["Fig"] && editor.project.activeObjectID == id("Fig"))
        toggle("Fig")
        #expect(modeling.selection.isEmpty)
        // A folder stands for everything in it.
        toggle("Bowl")
        toggle("Folder")
        #expect(chosen == ["Bowl", "Cherry", "Date", "Elder"] && marked == ["Bowl", "Folder", "Cherry", "Date", "Elder"])
        toggle("Date")
        #expect(marked == ["Bowl", "Cherry", "Elder"])
        toggle("Folder")
        toggle("Folder")
        #expect(chosen == ["Bowl"])
    }

    @Test func twoFingersSelectEverythingInBetween() {
        // Without anything to begin with, it is one more way to select a row.
        extend(to: "Bowl")
        #expect(chosen == ["Bowl"])
        // The folder is open, so what comes after the row is not meant.
        extend(to: "Date")
        #expect(chosen == ["Bowl", "Cherry", "Date"])
        modeling.select(objects: [id("Apple")])
        extend(to: "Folder", folded: [folder])
        #expect(chosen == ["Apple", "Bowl", "Cherry", "Date", "Elder"])
        // Upward works the same way, from the row that is closest, and nothing leaves the selection.
        modeling.select(objects: [id("Apple"), id("Fig")])
        extend(to: "Elder")
        #expect(chosen == ["Apple", "Elder", "Fig"])
        extend(to: "Bowl")
        #expect(chosen == ["Apple", "Bowl", "Elder", "Fig"])
    }

    @Test func copiesThatShareARowAreOneThing() {
        editor.inOneStep { modeling.select(objects: [id("Bowl")]) }
        editor.inOneStep { modeling.duplicateSelection() }
        let copies = Set(editor.project.linkedCopies(of: id("Bowl"))), other = copies.subtracting([id("Bowl")]).first!
        #expect(copies.count == 2 && rows().filter { $0.copies == 2 }.count == 2)
        editor.sharedLinks = [editor.project.objects.first { $0.id == other }!.link!.group]
        editor.activate(id("Apple"))
        modeling.select(objects: [id("Apple"), other])
        // The row shows the first one, but the other one is selected.
        let row = rows().first { $0.copies == 2 }!
        #expect(row.item == .object(id("Bowl")) && editor.isMarked(row))
        editor.toggleRow(row)
        #expect(chosen == ["Apple"])
        // From then on, the row stands for both of them.
        editor.toggleRow(row)
        #expect(chosen == ["Apple", "Bowl", "Bowl 2"])
        modeling.select(objects: [id("Apple")])
        extend(to: "Bowl")
        #expect(chosen == ["Apple", "Bowl", "Bowl 2"])
        modeling.select(objects: [id("Apple")])
        extend(to: "Cherry")
        #expect(chosen == ["Apple", "Bowl", "Bowl 2", "Cherry"])
    }

    // MARK: Layers

    @Test func layersFromAnywhereGoTogether() {
        toggle("Apple")
        // Whoever has a folder in hand goes on inside of it.
        toggle("Stem")
        #expect(chosen.isEmpty && chosenLayers == ["Stem"] && editor.activeLayer?.name == "Stem")
        toggle("Leaf")
        #expect(chosenLayers == ["Leaf", "Stem"] && editor.activeLayer?.name == "Stem" && editor.markedRow == .layer(id("Stem")))
        // Others join them, wherever they are.
        toggle("Fig")
        toggle("Date")
        #expect(chosen == ["Date", "Fig"] && chosenLayers == ["Leaf", "Stem"] && marked == ["Leaf", "Stem", "Date", "Fig"] && editor.activeLayer?.name == "Stem" && note == "Stem")
        toggle("Stem")
        #expect(chosenLayers == ["Leaf"] && editor.activeLayer?.name == "Leaf")
        // The folder takes the place of what was selected in it.
        toggle("Apple")
        #expect(chosen == ["Apple", "Date", "Fig"] && chosenLayers.isEmpty)
        toggle("Body")
        #expect(chosen == ["Date", "Fig"] && chosenLayers == ["Body"])
    }

    @Test func aRangeTakesWhatIsInBetween() {
        modeling.select(layers: [id("Leaf")])
        extend(to: "Bowl")
        #expect(chosen == ["Bowl"] && chosenLayers == ["Body", "Leaf", "Stem"])
        modeling.select(objects: [id("Bowl")])
        extend(to: "Stem")
        #expect(chosen == ["Bowl"] && chosenLayers == ["Body", "Stem"])
        modeling.select(objects: [id("Bowl")])
        extend(to: "Apple")
        #expect(chosen == ["Apple", "Bowl"] && chosenLayers.isEmpty)
    }

    /// What belongs to different things moves, copies and goes away in one step.
    @Test func aMixIsOneThing() {
        func left(_ name: String) -> Float { (editor.project.allLayers.first { $0.name == name }?.mesh.bounds?.min.x)! }
        modeling.select(ModelSelection(objects: [id("Fig")], layers: [id("Leaf"), id("Stem"), id("Cherry Layer")]))
        // A layer that stands on its own is the same as its object.
        #expect(chosen == ["Cherry", "Fig"] && chosenLayers == ["Leaf", "Stem"])
        let before = ["Leaf", "Stem", "Body", "Cherry Layer", "Fig Layer"].map(left), steps = editor.changeCount
        editor.inOneStep { editor.transform(modeling.selection, by: simd_float4x4(translation: .right * 2)) }
        #expect(zip(["Leaf", "Stem", "Body", "Cherry Layer", "Fig Layer"].map(left), before).map { $0 - $1 } == [2, 2, 0, 2, 2] && editor.changeCount == steps + 1)
        #expect(editor.project.objects.first { $0.name == "Fig" }?.origin.x == 27 && editor.project.objects.first { $0.name == "Apple" }?.origin.x == 0)
        editor.inOneStep { modeling.duplicateSelection() }
        #expect(chosen == ["Cherry 2", "Fig 2"] && chosenLayers == ["Leaf 2", "Stem 2"] && editor.project.objects.count == 8)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(editor.project.objects.count == 6 && editor.project.allLayers.count == 8 && modeling.selection.isEmpty)
        editor.undo()
        editor.undo()
        #expect(editor.project.objects.count == 6 && editor.project.allLayers.count == 8)
        // Away from here, all of them stand on their own.
        modeling.select(ModelSelection(objects: [id("Fig")], layers: [id("Leaf"), id("Stem")]))
        modeling.copySelection()
        let other = Editor(document: ProjectDocument(project: .starter()))
        #expect(other.pasteObjects().count == 3 && other.project.objects.map(\.name).sorted() == ["Fig", "Layer 1", "Leaf", "Stem"])
    }

    /// With another tool, or while somebody works on points, the layer in hand is the first one.
    @Test func theLayerInHandCountsAsWell() {
        editor.activateLayer(id("Leaf"))
        modeling.elementKind = .point
        toggle("Body")
        #expect(modeling.elementKind == .object && chosenLayers == ["Body", "Leaf"])
        modeling.clearSelection()
        modeling.tool = .paint
        toggle("Bowl")
        #expect(modeling.tool == .select && chosen == ["Bowl"] && chosenLayers == ["Leaf"])
    }

    @Test func attachedLayersDoNotBringTheirNeighbors() {
        editor.inOneStep { _ = editor.addLayerFolder(with: [id("Stem"), id("Body")]) }
        let group = editor.project.focusing(on: id("Apple")).layers.first(where: \.isFolder)!.id
        modeling.select(layers: [id("Leaf")])
        // The folder of the layers is in between, but it holds more than what was meant.
        let rows = rows(), last = rows.last { $0.object == id("Apple") }!, first = rows.first { $0.item == .layer(id("Stem")) || $0.item == .layer(id("Body")) }!
        editor.selectRows(to: rows.firstIndex(of: first)!, in: rows)
        #expect(modeling.selection.layers == [id("Leaf"), first.item.id] && !modeling.selection.layers.contains(group))
        editor.selectRows(to: rows.firstIndex(of: last)!, in: rows)
        #expect(modeling.selection.layers == [id("Leaf"), id("Stem"), id("Body")])
    }

    // MARK: Parts

    @Test func partsOfOneLayerGoTogether() {
        let rows = rows(showsParts: true), parts = rows.indices.filter { if case .part = rows[$0].item { true } else { false } }
        #expect(parts.count == 3)
        func shown() -> [Bool] { parts.map { editor.isMarked(rows[$0]) } }
        editor.toggleRow(rows[parts[0]])
        editor.toggleRow(rows[parts[2]])
        #expect(shown() == [true, false, true] && modeling.takesParts && modeling.selection.faces.count == 12)
        editor.selectRows(to: parts[1], in: rows)
        #expect(shown() == [true, true, true] && modeling.selection.faces.count == 18)
        editor.toggleRow(rows[parts[0]])
        #expect(shown() == [false, true, true])
        // The same with points in hand.
        modeling.elementKind = .point
        modeling.clearSelection()
        modeling.scope.end()
        editor.toggleRow(rows[parts[0]])
        editor.toggleRow(rows[parts[1]])
        #expect(modeling.elementKind == .point && shown() == [true, true, false])
        modeling.selectAll()
        #expect(modeling.selection.points.count == 16)
        editor.toggleRow(rows[parts[0]])
        editor.toggleRow(rows[parts[1]])
        #expect(!modeling.scope.isActive)
    }

    @Test func otherModesTakeOneThing() {
        modeling.select(objects: [id("Apple")])
        editor.mode = .pixel
        let active = editor.project.activeObjectID, rows = rows()
        editor.toggleRow(rows[index("Bowl", in: rows)])
        editor.selectRows(to: index("Fig", in: rows), in: rows)
        #expect(editor.project.activeObjectID == active && !editor.selectsRows)
    }

    // MARK: Moving

    private func companions(of name: String) -> [String] {
        let rows = rows()
        return editor.companions(of: rows[index(name, in: rows)], in: rows).map { $0.id == folder ? "Folder" : names([$0.id])[0] }
    }

    @Test func whatIsSelectedMovesTogether() {
        modeling.select(objects: [id("Fig"), id("Apple")])
        #expect(companions(of: "Fig") == ["Fig", "Apple"] && companions(of: "Bowl") == ["Bowl"])
        // A folder with everything in it selected goes as a whole, but not when somebody takes hold of something in it.
        toggle("Folder")
        #expect(companions(of: "Fig") == ["Fig", "Apple", "Folder"] && companions(of: "Date") == ["Date", "Apple", "Cherry", "Elder", "Fig"])
        modeling.select(layers: [id("Body"), id("Leaf")])
        #expect(companions(of: "Body") == ["Body", "Leaf"] && companions(of: "Stem") == ["Stem"])
    }

    @Test func objectsKeepTheirOrder() {
        func order() -> [String] { editor.project.objects.map(\.name) }
        let steps = editor.changeCount
        // Whatever order they come in, the one of the list counts.
        editor.inOneStep { editor.place([id("Fig"), id("Apple")], inFolder: nil, above: id("Bowl")) }
        #expect(order() == ["Apple", "Fig", "Bowl", "Cherry", "Date", "Elder"])
        // The place that was chosen is one of those that move, so they go above the next one that stays.
        editor.inOneStep { editor.place([id("Apple"), id("Bowl")], inFolder: nil, above: id("Bowl")) }
        #expect(order() == ["Fig", "Apple", "Bowl", "Cherry", "Date", "Elder"] && editor.changeCount == steps + 2)
        // Nothing has changed then, so there is nothing to undo.
        editor.inOneStep { editor.place([id("Apple"), id("Bowl")], inFolder: nil, above: id("Apple")) }
        #expect(editor.changeCount == steps + 2)
        editor.inOneStep { editor.place([id("Fig"), id("Bowl")], inFolder: folder, above: id("Date")) }
        #expect(order() == ["Apple", "Cherry", "Fig", "Bowl", "Date", "Elder"] && editor.project.objects(inFolder: folder).count == 5)
    }

    @Test func layersKeepTheirOrder() {
        #expect(order(in: "Apple") == ["Leaf", "Stem", "Body"])
        editor.inOneStep { editor.moveLayers([id("Body"), id("Leaf")], under: nil, above: nil) }
        #expect(order(in: "Apple") == ["Stem", "Leaf", "Body"])
        editor.inOneStep { editor.moveLayers([id("Stem"), id("Body")], under: nil, above: id("Stem")) }
        #expect(order(in: "Apple") == ["Stem", "Body", "Leaf"])
        // In another object they are still selected.
        modeling.select(layers: [id("Stem"), id("Leaf")])
        editor.inOneStep { editor.moveLayers([id("Stem"), id("Leaf")], toObject: id("Bowl"), under: nil, above: id("Bowl Layer")) }
        #expect(order(in: "Bowl") == ["Stem", "Leaf", "Bowl Layer"] && order(in: "Apple") == ["Body"])
        #expect(editor.project.activeObjectID == id("Bowl") && chosenLayers == ["Leaf", "Stem"])
        editor.undo()
        #expect(order(in: "Apple") == ["Stem", "Body", "Leaf"])
    }

    @Test func partsMoveIntoOneLayer() {
        editor.inOneStep { editor.moveParts([0, 2], of: id("Fig Layer"), to: .layer(id("Bowl Layer"))) }
        let layers = editor.project.allLayers
        #expect(layers.first { $0.name == "Bowl Layer" }?.mesh.pieces.count == 3 && layers.first { $0.name == "Fig Layer" }?.mesh.pieces.count == 1)
    }

    // MARK: The list

    /// The list only waits for a finger that goes to the side as long as it takes to tell, and scrolls otherwise.
    @Test func theListTellsFingersApart() throws {
        let coordinator = OutlineList.Coordinator(editor: editor, list: OutlineState(editor.project)), view = coordinator.makeView()
        let recognizers = view.gestureRecognizers ?? [], tap = try #require(recognizers.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTouchesRequired == 2 })
        let swipe = try #require(recognizers.compactMap { $0 as? UIPanGestureRecognizer }.first { $0.delegate === coordinator })
        #expect(tap.numberOfTapsRequired == 1 && swipe.maximumNumberOfTouches == 1 && swipe !== view.panGestureRecognizer)
        // Nothing moves yet, so there is no side that it could go to.
        #expect(!coordinator.gestureRecognizerShouldBegin(swipe))
    }
}
