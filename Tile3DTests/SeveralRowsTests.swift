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

    @Test func layersOfOneObjectGoTogether() {
        toggle("Apple")
        // Whoever has the object in hand goes on inside of it.
        toggle("Stem")
        #expect(chosen.isEmpty && chosenLayers == ["Stem"] && editor.activeLayer?.name == "Stem")
        toggle("Leaf")
        #expect(chosenLayers == ["Leaf", "Stem"] && editor.activeLayer?.name == "Stem" && editor.markedRow == .layer(id("Stem")))
        for (name, reason) in [("Fig Layer", "Pick layers of the same object"), ("Fig", "Pick objects or layers, not both")] {
            editor.notice = nil
            toggle(name)
            #expect(chosenLayers == ["Leaf", "Stem"] && note == reason)
        }
        toggle("Stem")
        #expect(chosenLayers == ["Leaf"] && editor.activeLayer?.name == "Leaf")
        extend(to: "Body")
        #expect(chosenLayers == ["Body", "Leaf", "Stem"])
        // Their object takes their place, and so do several objects when the range goes on beyond it.
        toggle("Apple")
        #expect(chosen == ["Apple"] && chosenLayers.isEmpty)
        modeling.select(layers: [id("Leaf")])
        extend(to: "Bowl")
        #expect(chosen == ["Apple", "Bowl"] && chosenLayers.isEmpty)
        editor.notice = nil
        toggle("Leaf")
        #expect(chosen == ["Apple", "Bowl"] && note == "Pick objects or layers, not both")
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
        #expect(modeling.tool == .select && chosen == ["Apple", "Bowl"])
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
