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

    // MARK: Folders

    private func tap(_ item: UUID) { editor.inOneStep { editor.take(rows().first { $0.item.id == item }!) } }
    /// Every row that the list draws as one in hand.
    private var inHand: Set<UUID> { Set(rows().filter { editor.isMarked($0) || editor.heldFolder == $0.item.id }.map(\.item.id)) }

    /// A tap on a folder is about that folder, whatever was selected before and however much is in it.
    @Test(arguments: [ElementKind.object, .face, .edge, .point]) func aFolderTakesThePlaceOfTheSelection(_ kind: ElementKind) {
        let empty = editor.inOneStep { editor.addFolder() }, inside = ["Cherry", "Date", "Elder"].map(id)
        modeling.elementKind = kind
        tap(id("Bowl"))
        let before = modeling.selection
        #expect(!before.isEmpty && inHand == [id("Bowl")])
        tap(empty)
        #expect(modeling.selection.isEmpty && inHand == [empty] && modeling.elementKind == kind)
        // Undo selects the layer again, and redo goes back to the folder.
        editor.undo()
        #expect(modeling.selection == before && inHand == [id("Bowl")])
        editor.redo()
        #expect(modeling.selection.isEmpty && inHand == [empty])
        // Whole layers are selected with everything in the folder. Points, edges and faces only come from one layer, so there are none yet.
        tap(id("Fig"))
        tap(folder)
        #expect(kind == .object ? modeling.selection.objects == Set(inside) : modeling.selection.isEmpty && editor.project.activeObjectID == inside[0])
        #expect(inHand == Set([folder] + (kind == .object ? inside : [inside[0]])))
        tap(empty)
        #expect(modeling.selection.isEmpty && inHand == [empty])
        tap(id("Fig"))
        #expect(!modeling.selection.isEmpty && inHand == [id("Fig")])
    }

    /// The same with a tool in hand that selects nothing, and for a folder that was just made.
    @Test func onlyTheFolderIsInHand() {
        let empty = editor.inOneStep { editor.addFolder() }
        modeling.tool = .tile
        tap(id("Bowl"))
        #expect(inHand == [id("Bowl")])
        tap(empty)
        #expect(inHand == [empty])
        tap(folder)
        #expect(inHand == [folder, id("Cherry")])
        modeling.tool = .select
        tap(id("Bowl"))
        let new = editor.inOneStep { editor.addEmptyFolder() }
        #expect(modeling.selection.isEmpty && inHand == [new])
        editor.undoStep()
        #expect(chosen == ["Bowl"] && inHand == [id("Bowl")])
    }

    /// Whatever is selected on the canvas takes the place of a folder, and a tap beside everything lets go of it.
    @Test func theCanvasTakesTheFolderOutOfHand() {
        let empty = editor.inOneStep { editor.addFolder() }, size = CGSize(width: 1000, height: 800)
        editor.camera = OrbitCamera(target: SIMD3(5.5, 0.5, 0.5), yaw: 0.4, pitch: 0.6, distance: 8)
        func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: size)!, size: size, camera: editor.camera) }
        func box(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
            editor.inOneStep {
                modeling.beginStroke(touch(start))
                modeling.moveStroke(touch(end))
                modeling.endStroke()
            }
        }
        for kind in [ElementKind.object, .face] {
            modeling.elementKind = kind
            editor.activate(id("Bowl"))
            tap(empty)
            editor.inOneStep { modeling.tap(touch(SIMD3(5.5, 1, 0.5))) }
            #expect(!modeling.selection.isEmpty && inHand == [id("Bowl")], "\(kind)")
            tap(empty)
            box(SIMD3(4, 0, 3), SIMD3(7, 1.5, -1))
            #expect(!modeling.selection.isEmpty && inHand == [id("Bowl")], "\(kind)")
        }
        modeling.elementKind = .object
        for folder in [empty, folder] {
            tap(folder)
            #expect(inHand.contains(folder))
            editor.inOneStep { modeling.tap(touch(SIMD3(5.5, 0, 3))) }
            #expect(modeling.selection.isEmpty && inHand.isEmpty)
        }
    }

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
        let recognizers = view.gestureRecognizers ?? [], tap = try #require(recognizers.compactMap { $0 as? TwoFingerTap }.first)
        let swipe = try #require(recognizers.compactMap { $0 as? UIPanGestureRecognizer }.first { $0.delegate === coordinator })
        #expect(swipe.maximumNumberOfTouches == 1 && swipe !== view.panGestureRecognizer)
        // Whatever the system makes of the first finger that leaves, the second one still counts.
        #expect(!tap.canBePrevented(by: UITapGestureRecognizer()) && !tap.canPrevent(swipe) && !tap.cancelsTouchesInView)
        // Nothing moves yet, so there is no side that it could go to.
        #expect(!coordinator.gestureRecognizerShouldBegin(swipe))
    }

    private final class Finger: UITouch {
        private let place: CGPoint, kind: UITouch.TouchType
        init(_ x: CGFloat, _ kind: UITouch.TouchType = .direct) { (place, self.kind) = (CGPoint(x: x, y: 20), kind) }
        override var type: UITouch.TouchType { kind }
        override func location(in view: UIView?) -> CGPoint { place }
    }

    private final class Moment: UIEvent {
        private let time: TimeInterval
        init(after time: TimeInterval) { self.time = ProcessInfo.processInfo.systemUptime + time }
        override var timestamp: TimeInterval { time }
    }

    /// A panel that opens above the list leaves less room for it. The row in hand is still there.
    @Test func theRowInHandStaysInSight() async throws {
        let coordinator = OutlineList.Coordinator(editor: editor, list: OutlineState(editor.project)), view = coordinator.makeView(), rows = rows(), last = rows.count - 1
        func resize(_ height: CGFloat) {
            view.frame = CGRect(x: 0, y: 0, width: 280, height: height)
            view.layoutIfNeeded()
        }
        func isSeen(_ index: Int) -> Bool {
            let top = CGFloat(index) * OutlineCell.height - view.contentOffset.y
            return top >= -1 && top + OutlineCell.height <= view.bounds.height + 1
        }
        resize(600)
        coordinator.show(rows, active: rows[last].item, in: view)
        view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(isSeen(0) && isSeen(last))
        resize(130)
        #expect(isSeen(last) && !isSeen(0))
        // Somebody who looks at other rows goes on with them.
        resize(200)
        view.contentOffset.y = 0
        resize(130)
        #expect(isSeen(0) && !isSeen(last))
    }

    /// Everything that touches a row asks whether it is one of several fingers.
    @Test func severalFingersAreKnownForAMoment() throws {
        let list = OutlineState(editor.project), coordinator = OutlineList.Coordinator(editor: editor, list: list), view = coordinator.makeView()
        let tap = try #require(list.fingers), left = Finger(60), right = Finger(130), hand = Finger(200), pencil = Finger(80, .pencil)
        #expect(view.gestureRecognizers?.contains(tap) == true && !list.hasSeveralFingers)
        tap.touchesBegan([left], with: Moment(after: 0))
        #expect(!list.hasSeveralFingers)
        tap.touchesBegan([right], with: Moment(after: 0.05))
        #expect(list.hasSeveralFingers && tap.middle == CGPoint(x: 95, y: 20) && tap.lastPlace.x == 130)
        // The first one that leaves does not end it, and right after both have left it still holds.
        tap.touchesEnded([left], with: Moment(after: 0.1))
        #expect(list.hasSeveralFingers && tap.state == .possible)
        tap.touchesEnded([right], with: Moment(after: 0.15))
        #expect(list.hasSeveralFingers)
        tap.reset()
        #expect(list.hasSeveralFingers)
        // A hand that rests beside the pencil does not count, whichever comes first.
        tap.touchesBegan([hand], with: Moment(after: 1))
        tap.touchesBegan([pencil], with: Moment(after: 1.1))
        #expect(!list.hasSeveralFingers && tap.lastPlace.x == 80)
        tap.touchesBegan([right], with: Moment(after: 1.2))
        #expect(!list.hasSeveralFingers)
        tap.touchesEnded([pencil], with: Moment(after: 1.3))
        tap.reset()
        // Long after that, somebody may choose a row without any finger.
        tap.touchesBegan([left, right], with: Moment(after: -9))
        tap.touchesEnded([left, right], with: Moment(after: -8.9))
        #expect(!list.hasSeveralFingers)
    }

    /// On a real screen, two fingers neither come nor leave at the same time.
    @Test func twoFingersAreOneTap() {
        func fingers(_ events: (inout FingerCount) -> Bool?) -> (isTap: Bool?, most: Int) {
            var count = FingerCount()
            return (events(&count), count.most)
        }
        let left = CGPoint(x: 60, y: 20), right = CGPoint(x: 130, y: 30)
        for (second, up) in [(0.0, 0.1), (0.06, 0.12), (0.12, 0.3)] {
            let result = fingers { count in
                count.down(1, at: left, time: 5)
                count.down(2, at: right, time: 5 + second)
                #expect(count.up(1, time: 5 + up) == nil && count.most == 2)
                return count.up(2, time: 5 + up + 0.05)
            }
            #expect(result.isTap == true && result.most == 2)
        }
        // One finger, three fingers, fingers that move and fingers that rest are something else.
        #expect(fingers { count in count.down(1, at: left, time: 0); return count.up(1, time: 0.1) }.isTap == false)
        let three = fingers { count in for finger in 1...3 { count.down(finger, at: left, time: 0) }; for finger in 1...2 { _ = count.up(finger, time: 0.1) }; return count.up(3, time: 0.1) }
        #expect(three.isTap == false && three.most == 3)
        #expect(fingers { count in count.down(1, at: left, time: 0); count.down(2, at: right, time: 0); count.move(2, to: CGPoint(x: 130, y: 70)); _ = count.up(1, time: 0.1); return count.up(2, time: 0.2) }.isTap == false)
        #expect(fingers { count in count.down(1, at: left, time: 0); count.down(2, at: right, time: 0); _ = count.up(1, time: 1); return count.up(2, time: 1.5) }.isTap == false)
        // The next finger begins anew.
        #expect(fingers { count in count.down(1, at: left, time: 0); count.down(2, at: right, time: 0); _ = count.up(1, time: 0.1); _ = count.up(2, time: 0.1); count.down(3, at: left, time: 1); return count.up(3, time: 1.1) } == (false, 1))
    }
}
