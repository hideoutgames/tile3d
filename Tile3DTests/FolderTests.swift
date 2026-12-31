import Foundation
import simd
import Testing
@testable import Tile3D

/// Folders keep things together in the list, for objects and for layers, and never change how anything looks.
@MainActor struct FolderTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Objects with one block each, side by side.
    private func scene(_ names: [String]) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.objects = names.enumerated().map { index, name in
            var object = SceneObject.empty(named: name)
            object.layers[0].mesh.addBlock(at: SIMD3(Float(index) * 2, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
            return object
        }
        project.activeObjectID = project.objects[0].id
        return project
    }

    private func id(_ name: String, _ project: Project) -> UUID {
        project.objects.first { $0.name == name }?.id ?? project.folders.first { $0.name == name }?.id ?? project.allLayers.first { $0.name == name }!.id
    }

    /// Names with a dash for every level, objects without their layers.
    private func rows(_ project: Project) -> [String] {
        project.outline(folded: Set(project.objects.map(\.id))).map { row in
            String(repeating: "-", count: row.depth) + (project.folder(row.item.id)?.name ?? project.objects.first { $0.id == row.item.id }!.name)
        }
    }

    // MARK: Objects

    @Test func objectsGoIntoFoldersAndOut() {
        var project = scene(["A", "B", "C", "D"])
        #expect(rows(project) == ["A", "B", "C", "D"])
        let folder = project.addFolder(with: [id("B", project), id("D", project)], named: "Trees")
        #expect(rows(project) == ["A", "Trees", "-B", "-D", "C"])
        project.place([id("C", project)], in: folder, above: id("D", project))
        #expect(rows(project) == ["A", "Trees", "-B", "-C", "-D"])
        project.place([id("B", project)], in: nil, above: folder)
        #expect(rows(project) == ["A", "B", "Trees", "-C", "-D"])
        #expect(project.objects(inFolder: folder) == [id("C", project), id("D", project)] && project.home(of: id("C", project)) == folder)
        // Folders go into folders, but never into themselves.
        let outer = project.addFolder(with: [folder, id("A", project)], named: "Garden")
        #expect(rows(project) == ["Garden", "-A", "-Trees", "--C", "--D", "B"])
        project.place([outer], in: folder, above: nil)
        #expect(rows(project) == ["Garden", "-A", "-Trees", "--C", "--D", "B"])
        project.place([folder], in: nil, above: nil)
        #expect(rows(project) == ["Garden", "-A", "B", "Trees", "-C", "-D"])
        project.dissolveFolder(outer)
        #expect(rows(project) == ["A", "B", "Trees", "-C", "-D"])
    }

    // MARK: Origin

    /// A folder is held at a point of its own, and the things in it keep theirs.
    @Test func aFolderHasAnOriginOfItsOwn() throws {
        var project = scene(["A", "B", "C"])
        // The second one is higher up, so nothing that is in the middle of all origins is the bottom of anything.
        project.updateObject(id("B", project)) { $0.transform(by: simd_float4x4(translation: SIMD3(0, 3, 0))) }
        for index in project.objects.indices { project.objects[index].origin = project.objects[index].foot! }
        let folder = project.addFolder(with: [id("A", project), id("B", project)], named: "Tower"), editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        let own = editor.project.objects.map(\.origin), both: Set = [id("A", project), id("B", project)]
        func origins() -> [SIMD3<Float>] { editor.project.objects.map(\.origin) }
        editor.takeFolder(folder)
        #expect(modeling.selection.objects == both && modeling.chosenFolder == folder && modeling.objectOrigin == SIMD3(1.5, 0, 0.5))
        // That is where it is already.
        editor.inOneStep { modeling.moveOriginToBottom() }
        #expect(editor.project.folder(folder)?.origin == nil && editor.document.history.isEmpty)
        editor.inOneStep { modeling.moveOriginToMiddle() }
        #expect(modeling.objectOrigin == SIMD3(1.5, 2, 0.5) && origins() == own)
        editor.inOneStep { modeling.moveOriginToBottom() }
        #expect(modeling.objectOrigin == SIMD3(1.5, 0, 0.5) && origins() == own)
        // By hand it goes anywhere.
        editor.inOneStep { modeling.setOrigin { _ in SIMD3(0, 0, 0) } }
        #expect(modeling.objectOrigin == .zero && origins() == own && modeling.numbers?.center == .zero)
        editor.undo()
        #expect(modeling.objectOrigin == SIMD3(1.5, 0, 0.5))
        editor.redo()

        // It goes wherever the folder goes, but not with a single thing out of it.
        editor.inOneStep { editor.transform(modeling.selection, by: simd_float4x4(translation: SIMD3(4, 0, 0))) }
        #expect(modeling.objectOrigin == SIMD3(4, 0, 0) && origins()[0] == own[0] + SIMD3(4, 0, 0))
        modeling.setNumber(32, SelectionNumbers.Field(row: .location, axis: 0))
        #expect(modeling.objectOrigin == SIMD3(2, 0, 0) && origins()[0] == own[0] + SIMD3(2, 0, 0))
        editor.inOneStep { modeling.select(objects: [id("A", project)]) }
        #expect(modeling.chosenFolder == nil && modeling.objectOrigin == origins()[0])
        editor.inOneStep { editor.transform(modeling.selection, by: simd_float4x4(translation: SIMD3(0, 0, 8))) }
        #expect(editor.project.folder(folder)?.origin == SIMD3(2, 0, 0))
        // Everything in it is the same as the folder, however it was selected. Something more is not.
        editor.inOneStep { modeling.select(objects: both) }
        #expect(modeling.chosenFolder == folder && modeling.objectOrigin == SIMD3(2, 0, 0))
        editor.inOneStep { modeling.select(objects: both.union([id("C", project)])) }
        #expect(modeling.chosenFolder == nil)
    }

    /// Copies, files, exports and bones all know it.
    @Test func theOriginOfAFolderStaysWithIt() throws {
        var project = scene(["A", "B"])
        let folder = project.addFolder(with: Set(project.objects.map(\.id)), named: "Pair")
        #expect(project.bound(folder: folder)?.origin == SIMD3(1.5, 0, 0.5))
        project.folders[0].origin = SIMD3(3, 1, 0)
        #expect(project.bound(folder: folder)?.origin == SIMD3(3, 1, 0))
        let made = project.duplicateFolder(folder), copy = try #require(made)
        #expect(project.folder(copy)?.origin == SIMD3(3, 1, 0))
        let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(saved.folder(folder)?.origin == SIMD3(3, 1, 0))
        // Files from before have none.
        project.folders[0].origin = nil
        #expect(try !String(decoding: JSONEncoder().encode(project.folders[0]), as: UTF8.self).contains("origin"))
        // In another project, pixels may be larger, and things from there go to another place.
        var other = Project.starter()
        other.pixelsPerUnit = project.pixelsPerUnit * 2
        let editor = Editor(document: ProjectDocument(project: other))
        var model = scene(["A", "B"])
        let home = model.addFolder(with: Set(model.objects.map(\.id)), named: "Pair")
        model.folders[0].origin = SIMD3(3, 1, 0)
        editor.place(model, name: "Pair")
        let placed = try #require(editor.project.folders.first), bounds = try #require(editor.project.bounds(ofFolder: placed.id)), old = try #require(model.bounds(ofFolder: home))
        #expect(placed.origin == bounds.min + (SIMD3(3, 1, 0) - old.min) / 2)
    }

    /// The only thing in a folder has an origin already.
    @Test func aFolderWithOneThingInItIsHeldLikeThat() {
        var project = scene(["A", "B"])
        let folder = project.addFolder(with: [id("A", project)], named: "One")
        project.objects[0].origin = SIMD3(0.25, 0.5, 0)
        #expect(project.origin(ofFolder: folder) == SIMD3(0.25, 0.5, 0) && project.bound(folder: folder)?.origin == SIMD3(0.25, 0.5, 0))
        let editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        modeling.select(objects: [project.objects[0].id])
        #expect(modeling.chosenFolder == nil)
        editor.takeFolder(folder)
        #expect(modeling.chosenFolder == folder)
        editor.inOneStep { modeling.setOrigin { _ in .zero } }
        #expect(editor.project.folder(folder)?.origin == .zero && editor.project.objects[0].origin == SIMD3(0.25, 0.5, 0))
        modeling.setNumber(16, SelectionNumbers.Field(row: .location, axis: 1))
        #expect(editor.project.folder(folder)?.origin == SIMD3(0, 1, 0) && editor.project.objects[0].origin == SIMD3(0.25, 1.5, 0))
    }

    /// The same for a folder whose layers belong together.
    @Test func foldersInsideOfAnObjectFindTheirBottom() throws {
        var project = scene(["A", "B"])
        project.joinObjects(project.objects.map(\.id))
        let folder = project.addLayerFolder(with: Set(project.layers.map(\.id))), editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        editor.inOneStep { editor.change { $0.layers.append(ModelLayer(name: "Other")) } }
        modeling.select(layers: [folder])
        editor.inOneStep { modeling.moveOriginToBottom() }
        #expect(editor.project.layers.first { $0.id == folder }?.pivot == SIMD3(1.5, 0, 0.5) && modeling.objectOrigin == SIMD3(1.5, 0, 0.5))
        editor.inOneStep { modeling.moveOriginToMiddle() }
        #expect(modeling.objectOrigin == SIMD3(1.5, 0.5, 0.5))
    }

    // MARK: Copies

    /// With a whole folder in hand, Duplicate makes another folder. Things out of it are copied right where they are.
    @Test func copiesOfAFolderAreInANewOne() throws {
        var project = scene(["A", "B", "C"])
        let folder = project.addFolder(with: [id("A", project), id("B", project)], named: "Pair")
        project.folders[0].origin = SIMD3(1, 0, 0)
        project.objects[1].sinceCopy = SceneObject.Movement(simd_float4x4(translation: SIMD3(2, 0, 0)))
        let editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        editor.takeFolder(folder)
        editor.inOneStep { modeling.duplicateSelection() }
        #expect(rows(editor.project) == ["Pair 2", "-A 2", "-B 2", "Pair", "-A", "-B", "C"])
        let copy = try #require(modeling.chosenFolder)
        #expect(editor.project.folder(copy)?.name == "Pair 2" && editor.heldFolder == copy && modeling.objectOrigin == SIMD3(1, 0, 0))
        #expect(modeling.selection.objects == editor.project.contents(ofFolder: copy) && editor.project.objects.count { $0.link != nil } == 4)
        // It is where the original is, although one of the two was moved after it had been copied from the other one.
        #expect(modeling.selectionBounds?.min == SIMD3(0, 0, 0))
        // The next copy goes on the same way, with its origin.
        editor.inOneStep { editor.transform(modeling.selection, by: simd_float4x4(translation: SIMD3(0, 0, 3))) }
        editor.inOneStep { modeling.duplicateSelection() }
        let third = try #require(modeling.chosenFolder)
        #expect(editor.project.folder(third)?.name == "Pair 3" && editor.project.folder(third)?.origin == SIMD3(1, 0, 6) && modeling.selectionBounds?.min.z == 6)
        editor.undoStep()
        editor.undoStep()
        editor.undoStep()
        #expect(rows(editor.project) == ["Pair", "-A", "-B", "C"] && modeling.chosenFolder == folder)

        // A single thing in the folder stays there, and so does its copy.
        editor.inOneStep { modeling.select(objects: [id("A", project)]) }
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["Pair", "-A", "-A 2", "-B", "C"] && modeling.chosenFolder == nil)
        editor.undoStep()
        // Together with something else, the folder is still copied as one.
        editor.inOneStep { modeling.select(objects: Set(editor.project.objects.map(\.id))) }
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["Pair 2", "-A 2", "-B 2", "Pair", "-A", "-B", "C", "C 2"] && modeling.selection.objects.count == 3)
    }

    /// One thing alone in a folder: the folder is only copied when it is in hand itself.
    @Test func theOnlyThingInAFolderDoesNotStandForIt() {
        var project = scene(["A", "B"])
        let folder = project.addFolder(with: [id("A", project)], named: "One"), editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        editor.inOneStep { modeling.select(objects: [id("A", project)]) }
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["One", "-A", "-A 2", "B"])
        editor.undoStep()
        editor.inOneStep { editor.takeFolder(folder) }
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["One 2", "-A 2", "One", "-A", "B"] && editor.heldFolder != folder && modeling.chosenFolder == editor.heldFolder)
    }

    /// Folders in folders come along with their own.
    @Test func foldersInsideOfAFolderAreCopiedToo() {
        var project = scene(["A", "B", "C"])
        let inner = project.addFolder(with: [id("A", project), id("B", project)], named: "Inner"), outer = project.addFolder(with: [inner, id("C", project)], named: "Outer")
        let editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        editor.takeFolder(outer)
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["Outer 2", "-Inner", "--A 2", "--B 2", "-C 2", "Outer", "-Inner", "--A", "--B", "-C"])
        editor.undoStep()
        editor.inOneStep { editor.takeFolder(inner) }
        editor.inOneStep { modeling.duplicateWhole() }
        #expect(rows(editor.project) == ["Outer", "-Inner 2", "--A 2", "--B 2", "-Inner", "--A", "--B", "-C"])
    }

    // MARK: Whole folders

    /// Four things in two folders inside of a third one, which is what a house with rooms looks like.
    private func house() -> (project: Project, house: UUID) {
        var project = scene(["A", "B", "C", "D", "Tree"])
        let first = project.addFolder(with: [id("A", project), id("B", project)], named: "Kitchen"), second = project.addFolder(with: [id("C", project), id("D", project)], named: "Hall")
        let house = project.addFolder(with: [first, second], named: "House")
        return (project, house)
    }

    /// The first thing in a folder can be a folder. The others are no less important.
    @Test func everyFolderInAFolderComesAlong() throws {
        var (project, house) = house()
        let piece = try #require(project.piece(house)), object = piece.objects[0]
        #expect(piece.objects.count == 1 && piece.folders.isEmpty && object.folder == nil && object.layers.count { !$0.isFolder && !$0.mesh.isEmpty } == 4)
        #expect(tree(piece) == ["Kitchen", "-A", "-B", "Hall", "-C", "-D"] && object.name == "House")
        #expect(object.bounds!.max.x - object.bounds!.min.x == 7)
        // Exports with a file for every folder, and bones and keys, take the same way.
        #expect(project.bindingFolders().objects.map(\.name) == ["House", "Tree"] && project.bindingFolders().folders.isEmpty)
        let bound = project.bindFolder(house)
        #expect(bound == house && rows(project) == ["House", "Tree"] && project.activeObject.layers.count == 6)
    }

    @Test func savedFoldersArePlacedAndDeletedAsAWhole() throws {
        let (project, house) = house(), editor = Editor(document: ProjectDocument(project: scene(["Ground"]))), modeling = editor.modeling!
        let piece = try #require(project.piece(house))
        editor.inOneStep { editor.place(piece, name: "House") }
        #expect(rows(editor.project) == ["Ground", "House"] || rows(editor.project) == ["House", "Ground"])
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["Ground"] && editor.project.folders.isEmpty)
        // A single thing out of a folder is saved without the folder. Some were saved with it before.
        var single = try #require(project.piece(id("A", project)))
        #expect(single.folders.isEmpty && single.objects[0].folder == nil)
        single.folders = [SceneFolder(name: "Kitchen")]
        single.objects[0].folder = single.folders[0].id
        editor.inOneStep { editor.place(single, name: "A") }
        #expect(editor.project.folders.isEmpty && editor.project.objects.count == 2)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["Ground"])
    }

    /// Delete takes the folder away that is in hand, with everything in it.
    @Test func aDeletedFolderIsGone() {
        let (project, house) = house(), editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!
        editor.takeFolder(id("Hall", project))
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["House", "-Kitchen", "--A", "--B", "Tree"])
        // The only thing in a folder leaves the folder behind, unless the folder was meant.
        editor.inOneStep { modeling.select(objects: [id("A", project)]) }
        editor.inOneStep { modeling.deleteSelection() }
        editor.inOneStep { modeling.select(objects: [id("B", project)]) }
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["House", "-Kitchen", "Tree"])
        editor.undoStep()
        editor.takeFolder(id("Kitchen", project))
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["House", "Tree"])
        editor.undoStep()
        editor.undoStep()
        editor.undoStep()
        editor.takeFolder(house)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(rows(editor.project) == ["Tree"] && editor.project.folders.isEmpty)
    }

    /// The first layer in a folder comes to where the folder is, wherever the one in hand may be.
    @Test func aFolderStaysWhereItIsWithItsFirstLayer() {
        var project = scene(["A", "B", "C"])
        let one = project.addFolder(named: "One")
        project.activeObjectID = id("C", project)
        let two = project.addFolder(named: "Two"), editor = Editor(document: ProjectDocument(project: project))
        #expect(rows(editor.project) == ["One", "A", "B", "Two", "C"])
        editor.takeFolder(one)
        editor.inOneStep { editor.addLayer(inFolder: editor.heldFolder, named: "D") }
        #expect(rows(editor.project) == ["One", "-D", "A", "B", "Two", "C"] && editor.project.activeObject.name == "D")
        editor.takeFolder(two)
        editor.inOneStep { editor.addLayer(inFolder: editor.heldFolder, named: "E") }
        editor.inOneStep { editor.addLayer(inFolder: editor.heldFolder, named: "F") }
        #expect(rows(editor.project) == ["One", "-D", "A", "B", "Two", "-E", "-F", "C"] && editor.project.contents(ofFolder: two).count == 2)
        for _ in 0..<3 { editor.undoStep() }
        #expect(rows(editor.project) == ["One", "A", "B", "Two", "C"])
    }

    @Test func emptyFoldersKeepTheirPlace() throws {
        var project = scene(["A", "B", "C"])
        let folder = project.addFolder(with: [id("B", project)], named: "One")
        project.place([id("B", project)], in: nil, above: nil)
        #expect(rows(project) == ["A", "One", "C", "B"])
        project.activeObjectID = id("C", project)
        _ = project.addFolder(named: "Two")
        #expect(rows(project) == ["A", "One", "Two", "C", "B"])
        let saved = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(rows(saved) == ["A", "One", "Two", "C", "B"])
        project.removeObjects([id("C", project)])
        #expect(rows(project) == ["A", "One", "Two", "B"])
        project.place([id("A", project)], in: folder, above: nil)
        #expect(rows(project) == ["One", "-A", "Two", "B"])
        // The last object of a folder leaves it empty, right where it is.
        project.removeObjects([id("A", project)])
        #expect(rows(project) == ["One", "Two", "B"])
        project.removeFolder(folder)
        #expect(rows(project) == ["Two", "B"])
    }

    @Test func foldersAreCopiedAndDeletedWithEverythingInThem() {
        let editor = Editor(document: ProjectDocument(project: scene(["A", "B", "C"])))
        var folder = UUID()
        editor.inOneStep { folder = editor.addFolder(with: [id("A", editor.project), id("B", editor.project)]) }
        editor.inOneStep { editor.updateFolder(folder) { $0.name = "Trees" } }
        editor.inOneStep { editor.duplicateFolder(folder) }
        #expect(rows(editor.project) == ["Trees 2", "-A 2", "-B 2", "Trees", "-A", "-B", "C"])
        #expect(Set(editor.project.objects.map(\.id)).count == 5)
        editor.inOneStep { editor.toggleFolder(folder) }
        #expect(editor.project.objects.filter { !$0.isVisible }.map(\.name) == ["A", "B"] && !editor.isFolderVisible(folder))
        editor.inOneStep { editor.toggleFolder(folder) }
        #expect(editor.project.objects.allSatisfy { $0.isVisible })
        editor.inOneStep { editor.deleteFolder(editor.project.folders.first { $0.name == "Trees 2" }!.id) }
        #expect(rows(editor.project) == ["Trees", "-A", "-B", "C"])
        for _ in 0..<4 { editor.undo() }
        #expect(rows(editor.project) == ["Trees", "-A", "-B", "C"])
        editor.inOneStep { editor.deleteFolder(folder) }
        editor.inOneStep { editor.addFolder(with: [id("C", editor.project)]) }
        editor.inOneStep { editor.deleteFolder(editor.project.folders[0].id) }
        // There is always something to draw on.
        #expect(editor.project.objects.count == 1 && editor.project.isSceneEmpty && editor.activeLayer?.isEditable == true)
    }

    @Test func newThingsJoinTheFolderInHand() {
        let editor = Editor(document: ProjectDocument(project: scene(["A", "B"])))
        var folder = UUID()
        editor.inOneStep { folder = editor.addFolder(with: [id("A", editor.project)]) }
        editor.inOneStep { editor.addObject() }
        #expect(editor.project.home(of: editor.project.activeObjectID) == folder)
        editor.inOneStep { editor.duplicateObject(id("A", editor.project)) }
        #expect(editor.project.objects(inFolder: folder).count == 3)
        editor.activate(id("B", editor.project))
        editor.inOneStep { editor.addObject() }
        #expect(editor.project.home(of: editor.project.activeObjectID) == nil)
        editor.inOneStep { editor.addObject(inFolder: folder) }
        #expect(editor.project.objects(inFolder: folder).count == 4)
    }

    /// Copies that look the same can share one row in every folder.
    @Test func linkedCopiesShareARowInEachFolder() {
        var project = scene(["Tree", "House"])
        let tree = id("Tree", project)
        for index in 2...5 { _ = project.addLinkedCopy(of: tree, named: "Tree \(index)") }
        _ = project.addFolder(with: [id("Tree 4", project), id("Tree 5", project)], named: "Forest")
        let folded = Set(project.objects.map(\.id)), link = project.objects.first { $0.id == tree }!.link!.group
        let list = project.outline(folded: folded, sharedLinks: [link])
        #expect(list.map(\.together.count).filter { $0 > 1 }.sorted() == [2, 3] && list.count == 4 && project.outline(folded: folded).count == 7)
    }

    @Test(arguments: [0, 1, 2]) func damagedFoldersStillShowEverything(_ kind: Int) {
        var project = scene(["A", "B", "C"])
        let one = project.addFolder(with: [id("A", project)], named: "One"), two = project.addFolder(with: [id("B", project)], named: "Two")
        switch kind {
        case 0:
            project.folders[project.folders.firstIndex { $0.id == one }!].parent = two
            project.folders[project.folders.firstIndex { $0.id == two }!].parent = one
        case 1: project.folders.removeAll { $0.id == one }
        default: project.folders[0].parent = UUID()
        }
        let names = Set(rows(project).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) })
        #expect(names.isSuperset(of: ["A", "B", "C"]) && rows(project).count == 3 + project.folders.count)
    }

    // MARK: Layers

    private func layers(_ names: [String]) -> Editor {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers = names.enumerated().map { index, name in
            var layer = ModelLayer(name: name)
            layer.mesh.addBlock(at: SIMD3(Float(index) * 2, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
            return layer
        }
        return Editor(document: ProjectDocument(project: project))
    }

    private func tree(_ project: Project) -> [String] { project.layerTree.map { String(repeating: "-", count: $0.depth) + $0.layer.name } }

    @Test func layersGoIntoFolders() throws {
        let editor = layers(["A", "B", "C", "D"])
        #expect(tree(editor.project) == ["D", "C", "B", "A"])
        editor.inOneStep { editor.addLayerFolder(with: [id("A", editor.project), id("C", editor.project)]) }
        let folder = try #require(editor.project.layers.first { $0.isFolder })
        #expect(tree(editor.project) == ["D", "Folder", "-C", "-A", "B"] && editor.modeling.selection.layers == [folder.id])
        // It turns around the middle of what is in it.
        #expect(folder.pivot == SIMD3(2.5, 0.5, 0.5))
        // As one thing it moves with everything in it, and the middle goes along.
        editor.inOneStep { editor.transformLayers([folder.id], by: simd_float4x4(translation: .up * 3)) }
        #expect(editor.project.layers.filter { $0.name == "A" || $0.name == "C" }.allSatisfy { $0.mesh.bounds?.min.y == 3 })
        #expect(editor.project.layers.first { $0.isFolder }?.pivot == SIMD3(2.5, 3.5, 0.5))
        editor.inOneStep { editor.toggleLayer(folder.id) }
        #expect(editor.project.layers.filter { !$0.isVisible }.count == 3)
        editor.undo()
        editor.inOneStep { editor.setLocked(true, ModelSelection(layers: [folder.id])) }
        #expect(editor.project.layers.filter { $0.isLocked }.count == 3)
        editor.undo()
        editor.inOneStep { editor.dissolveLayerFolder(folder.id) }
        #expect(tree(editor.project) == ["D", "C", "A", "B"])
        editor.undo()
        editor.inOneStep { editor.mergeLayers([folder.id], into: folder.id) }
        #expect(tree(editor.project) == ["D", "Folder", "B"] && editor.activeLayer?.mesh.faces.count == 12)
        editor.undo()
        editor.inOneStep { editor.delete(ModelSelection(layers: [folder.id])) }
        #expect(tree(editor.project) == ["D", "B"])
    }

    /// Nobody can draw on a folder, so a layer in it takes what is drawn.
    @Test func drawingWithAFolderInHandGoesIntoIt() throws {
        let editor = layers(["A"]), modeling = editor.modeling!, size = CGSize(width: 1000, height: 800)
        editor.camera = OrbitCamera(target: SIMD3(1, 0, 1), yaw: 0.6, pitch: 0.7, distance: 14)
        CanvasSettings.shared.snapsToTile = true
        var folder = UUID()
        editor.inOneStep { folder = editor.addLayerFolder() }
        #expect(editor.activeLayer?.id == folder && editor.activeLayer?.isEditable == false)
        modeling.tool = .solid(.box)
        editor.inOneStep { modeling.tap(CanvasTouch(location: editor.camera.project(SIMD3(4.5, 0, 0.5), in: size)!, size: size, camera: editor.camera)) }
        #expect(editor.activeLayer?.parent == folder && editor.activeLayer?.mesh.faces.count == 6)
        editor.undo()
        #expect(editor.project.layers.count == 2 && editor.project.layers.allSatisfy { $0.parent == nil })
        // Layers merge with other layers, and never with a folder.
        #expect(editor.project.mergeTarget(ofLayer: folder) == nil && editor.project.mergeTarget(ofLayer: id("A", editor.project)) == nil)
    }

    @Test func foldersOfFilesFromTomorrowStayLayers() throws {
        let editor = layers(["A", "B"])
        editor.inOneStep { editor.addLayerFolder(with: [id("A", editor.project)]) }
        let saved = try ProjectPackage.read(ProjectPackage.write(editor.project))
        #expect(tree(saved) == tree(editor.project) && saved.layers.first { $0.isFolder }?.folder == editor.project.layers.first { $0.isFolder }?.folder)
        #expect(saved.layers.first { $0.isFolder }?.pivot != nil)
    }
}
