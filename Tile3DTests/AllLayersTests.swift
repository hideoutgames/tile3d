import Foundation
import simd
import Testing
@testable import Tile3D

/// People only know layers and folders, and only they make folders.
@MainActor struct AllLayersTests {
    private static let size = CGSize(width: 1200, height: 800)
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// One box for every layer, four units apart, in the order of the names. Those of one inner list belong together.
    private func editor(_ content: [(String, [String])]) -> Editor {
        var project = Project.starter(), place: Float = 0
        let sheet = project.sheets[0].id
        project.objects = content.map { name, layers in
            // The list shows the last one first.
            let made = layers.map { name in
                var layer = ModelLayer(name: name)
                layer.mesh.addBlock(at: SIMD3(place, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
                place += 4
                return layer
            }
            var object = SceneObject(name: name, layers: Array(made.reversed()))
            object.origin = made[0].foot ?? .zero
            return object
        }
        project.activeObjectID = project.objects[0].id
        let editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(place / 2 - 1.5, 0, 0), yaw: 0.3, pitch: 0.8, distance: place * 1.6 + 8)
        editor.modeling.tool = .select
        editor.modeling.elementKind = .object
        editor.modeling.clearSelection()
        return editor
    }

    /// Every row, with a dash for each step inside.
    private func rows(_ editor: Editor) -> [String] {
        editor.project.outline(folded: []).map { row in String(repeating: "-", count: row.depth) + (row.item.id == editor.project.folder(row.item.id)?.id ? editor.project.folder(row.item.id)!.name : name(row.item.id, editor)) }
    }
    private func name(_ id: UUID, _ editor: Editor) -> String { editor.project.objects.first { $0.id == id }?.name ?? editor.project.allLayers.first { $0.id == id }?.name ?? "?" }
    private func object(_ name: String, _ editor: Editor) -> UUID { editor.project.objects.first { $0.name == name }!.id }
    private func layer(_ name: String, _ editor: Editor) -> UUID { editor.project.allLayers.first { $0.name == name }!.id }
    private func left(_ name: String, _ editor: Editor) -> Float? { editor.project.allLayers.first { $0.name == name }?.mesh.bounds?.min.x }

    // MARK: No folders by themselves

    @Test func newLayersStandAlone() {
        let editor = editor([("Tree", ["Tree"]), ("Rock", ["Rock"])])
        editor.inOneStep { editor.addLayer() }
        #expect(rows(editor) == ["Tree", "Layer 3", "Rock"] && editor.activeLayer?.name == "Layer 3" && editor.project.activeObject.name == "Layer 3")
        // Tiles that leave a layer stand right beside it.
        editor.activate(object("Tree", editor))
        editor.modeling.select(faces: [0, 1])
        editor.inOneStep { editor.modeling.moveSelectionToNewLayer() }
        #expect(rows(editor) == ["Tree", "Layer 4", "Layer 3", "Rock"] && editor.project.activeObject.layers[0].mesh.faces.count == 2)
        #expect(editor.project.objects.allSatisfy { $0.onlyLayer != nil } && editor.project.folders.isEmpty)
    }

    /// Where both have to stay together, the new layer hangs on the old one, in every linked copy.
    @Test func tilesOfLinkedCopiesStayTogether() {
        let editor = editor([("Tree", ["Tree"])]), tree = object("Tree", editor)
        editor.inOneStep { editor.duplicateObject(tree, linked: true) }
        editor.activate(tree)
        editor.modeling.select(faces: [0, 1])
        editor.inOneStep { editor.modeling.moveSelectionToNewLayer() }
        #expect(editor.project.objects.count == 2 && editor.project.objects.allSatisfy { $0.layers.count == 2 && $0.onlyLayer?.mesh.faces.count == 4 })
        #expect(rows(editor).count == 4 && editor.project.folders.isEmpty)
    }

    /// A name counts inside and outside, and so does an eye.
    @Test func oneThingHasOneNameAndOneEye() {
        let editor = editor([("Tree", ["Tree"]), ("Cart", ["Box", "Wheel"])]), tree = object("Tree", editor)
        editor.inOneStep { editor.rename(.object(tree), "Oak") }
        #expect(editor.project.objects[0].name == "Oak" && editor.project.objects[0].layers[0].name == "Oak")
        editor.inOneStep { editor.rename(.object(object("Cart", editor)), "Wagon") }
        #expect(rows(editor) == ["Oak", "Wagon", "-Box", "-Wheel"])
        editor.inOneStep { editor.toggleLayer(editor.project.objects[0].layers[0].id) }
        #expect(!editor.project.objects[0].isShown && editor.project.objects[0].isVisible)
        editor.inOneStep { editor.toggleObjects([tree]) }
        #expect(editor.project.objects[0].isShown && editor.project.objects[0].layers[0].isVisible)
    }

    /// The first floor is the level, and all others hang on it.
    @Test func floorsOfALevelStayInOneRow() {
        let editor = editor([("Rock", ["Rock"])])
        // The folder in hand is a thing that stands on the ground.
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Rock", editor)])) }
        editor.mode = .level
        editor.inOneStep { editor.levels.addLevel() }
        #expect(rows(editor) == ["Folder", "-Rock", "Level"] && editor.heldFolder == nil && editor.levels.layer?.name == "Level")
        for _ in 0..<2 { editor.inOneStep { editor.levels.addLayer() } }
        let level = editor.project.activeObject
        #expect(level.layers.count == 3 && level.onlyLayer?.id == level.layers[0].id && level.layers[1...].allSatisfy { $0.parent == level.layers[0].id })
        #expect(level.levelStacks.map(\.count) == [3] && rows(editor).filter { !$0.hasPrefix("-") } == ["Folder", "Level"])
    }

    // MARK: Files

    /// What comes out of one file stays together. A single thing needs no folder for that.
    @Test func oneFileComesInOneFolder() {
        let farm = editor([("Horse", ["Horse"]), ("Cart", ["Box", "Wheel"])]).project, tree = editor([("Object 1", ["Mesh"])]).project, editor = editor([("Rock", ["Rock"])])
        editor.inOneStep { editor.place([ImportedModel(name: "Farm", project: farm), ImportedModel(name: "Tree", project: tree)]) }
        #expect(rows(editor) == ["Rock", "Farm", "-Horse", "-Cart", "--Box", "--Wheel", "Tree"], "\(rows(editor))")
        #expect(editor.project.objects.first { $0.name == "Tree" }?.layers.map(\.name) == ["Tree"] && editor.project.folders.map(\.name) == ["Farm"])
        #expect(editor.modeling.selection.objects.count == 3)
        // Rows do not share a name, whatever they are.
        editor.inOneStep { editor.place([ImportedModel(name: "Farm", project: tree)]) }
        #expect(editor.project.objects.map(\.name).contains("Farm 2") && editor.project.freeFolderName(like: "Tree") == "Tree 2")
    }

    @Test func aFolderIsExportedAsOne() {
        let editor = editor([("Trunk", ["Trunk"]), ("Crown", ["Crown"]), ("Rock", ["Rock"])]), export = editor.export!
        var folder = UUID()
        editor.inOneStep { folder = editor.group(ModelSelection(objects: [object("Trunk", editor), object("Crown", editor)])) }
        editor.inOneStep { editor.updateFolder(folder) { $0.name = "Tree" } }
        editor.mode = .export
        #expect(export.choices.map(\.name) == ["Tree", "Trunk", "Crown", "Rock"] && export.choices.map(\.isFolder) == [true, false, false, false])
        export.subject = .object(folder)
        #expect(export.subject == .object(folder) && export.project.objects.count == 1 && export.project.activeObject.name == "Tree" && export.project.layers.map(\.name) == ["Crown", "Trunk"])
        // Or each of them goes into a file, and so does everything outside.
        export.subject = .folders
        #expect(export.subject == .folders && Set(export.exportedObjects.map(\.name)) == ["Rock", "Tree"] && export.hasFolders(export.choices))
        export.subject = .object(folder)
        // The scene itself stays the way it is.
        #expect(rows(editor) == ["Tree", "-Trunk", "-Crown", "Rock"] && editor.project.objects.count == 3)
        editor.change { $0.updateObject(object("Trunk", editor)) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        #expect(export.subject == .scene && export.choices.map(\.name) == ["Trunk", "Crown", "Rock"] && !export.hasFolders(export.choices))
        export.subject = .folders
        #expect(Set(export.exportedObjects.map(\.name)) == ["Trunk", "Crown", "Rock"])
        editor.inOneStep { editor.ungroup(.folder(folder)) }
        #expect(export.subject == .each)
    }

    // MARK: Moving in the list

    @Test func everythingGoesEverywhere() throws {
        let editor = editor([("Cart", ["Box", "Wheel"]), ("Horse", ["Horse"]), ("Dog", ["Dog"])]), cart = object("Cart", editor), horse = object("Horse", editor)
        // On a layer, it follows that one from then on, and turns where both meet.
        editor.inOneStep { editor.move([.object(object("Dog", editor))], to: .object(horse, under: layer("Horse", editor)), above: nil) }
        #expect(rows(editor) == ["Cart", "-Box", "-Wheel", "Horse", "-Dog"] && editor.project.objects.count == 2)
        #expect(editor.project.allLayers.first { $0.name == "Dog" }?.pivot != nil && editor.modeling.selection.layers == [layer("Dog", editor)])
        let way = try #require(editor.wayOut(of: .layer(layer("Dog", editor))))
        #expect(String(localized: way.title) == "Detach from Horse")
        editor.inOneStep { way.go() }
        #expect(rows(editor) == ["Cart", "-Box", "-Wheel", "Horse", "Dog"] && editor.modeling.selection.objects == [object("Dog", editor)])
        // Into a folder whose layers belong together, between two of them, and another one out of it.
        editor.inOneStep { editor.move([.object(object("Dog", editor))], to: .object(cart, under: nil), above: layer("Wheel", editor)) }
        #expect(rows(editor) == ["Cart", "-Box", "-Dog", "-Wheel", "Horse"])
        editor.inOneStep { editor.move([.layer(layer("Box", editor))], to: .scene(nil), above: horse) }
        #expect(rows(editor) == ["Cart", "-Dog", "-Wheel", "Box", "Horse"] && editor.project.objects.first { $0.name == "Box" }?.origin == SIMD3(0.5, 0, 0.5))
        #expect(editor.modeling.selection.objects == [object("Box", editor)])
        // The last one in there is what the folder was.
        let steps = editor.changeCount
        editor.inOneStep { editor.move([.layer(layer("Box", editor))], to: .scene(nil), above: horse) }
        #expect(editor.changeCount == steps)
        for _ in 0..<4 { editor.undo() }
        #expect(rows(editor) == ["Cart", "-Box", "-Wheel", "Horse", "Dog"])
    }

    /// Several go together, in the order of the list, whatever they are.
    @Test func aMixMovesInItsOrder() {
        let editor = editor([("Cart", ["Box", "Wheel"]), ("Horse", ["Horse"]), ("Dog", ["Dog"]), ("Cat", ["Cat"])])
        var folder = UUID()
        editor.inOneStep { folder = editor.group(ModelSelection(objects: [object("Cat", editor)])) }
        editor.inOneStep { editor.updateFolder(folder) { $0.name = "Pets" } }
        editor.inOneStep { editor.move([.object(object("Dog", editor)), .layer(layer("Wheel", editor))], to: .scene(folder), above: object("Cat", editor)) }
        #expect(rows(editor) == ["Cart", "-Box", "Horse", "Pets", "-Wheel", "-Dog", "-Cat"])
        editor.inOneStep { editor.move([.object(object("Cat", editor)), .object(object("Dog", editor))], to: .object(object("Horse", editor), under: layer("Horse", editor)), above: nil) }
        #expect(rows(editor) == ["Cart", "-Box", "Horse", "-Dog", "-Cat", "Pets", "-Wheel"])
        // A folder goes with everything in it.
        editor.inOneStep { editor.move([.folder(folder)], to: .object(object("Horse", editor), under: layer("Horse", editor)), above: layer("Dog", editor)) }
        #expect(rows(editor) == ["Cart", "-Box", "Horse", "-Pets", "--Wheel", "-Dog", "-Cat"] && editor.project.folders.isEmpty)
        #expect(["Box", "Wheel", "Horse", "Dog", "Cat"].map { left($0, editor) } == [0, 4, 8, 12, 16])
    }

    /// Only people take a folder apart. Until then it stays one, with whatever they leave in it.
    @Test func foldersStayWithASingleLayer() throws {
        let editor = editor([("Cart", ["Box", "Wheel"]), ("Rock", ["Rock"])]), cart = object("Cart", editor), start = ["Cart", "-Box", "-Wheel", "Rock"]
        editor.inOneStep { editor.move([.layer(layer("Wheel", editor))], to: .object(cart, under: layer("Box", editor)), above: nil) }
        #expect(rows(editor) == ["Cart", "-Box", "--Wheel", "Rock"])
        editor.undo()
        editor.inOneStep { editor.group(ModelSelection(layers: [layer("Box", editor), layer("Wheel", editor)])) }
        #expect(rows(editor) == ["Cart", "-Folder", "--Box", "--Wheel", "Rock"])
        editor.undo()
        editor.inOneStep { editor.mergeLayers([layer("Box", editor), layer("Wheel", editor)]) }
        #expect(rows(editor).count == 3 && rows(editor)[0] == "Cart" && editor.project.objects[0].layers.count == 1)
        editor.undo()
        // Meant as a whole, it becomes a layer with the same name.
        editor.inOneStep { editor.mergeLayers(editor.project.layerIDs(ofObjects: [cart]), inFolder: cart) }
        #expect(rows(editor) == ["Cart", "Rock"] && editor.project.objects[0].layers.map(\.name) == ["Cart"])
        editor.undo()
        #expect(rows(editor) == start)
        editor.inOneStep { editor.delete(ModelSelection(layers: [layer("Wheel", editor)])) }
        #expect(rows(editor) == ["Cart", "-Box", "Rock"])
        // Files keep that too.
        let stored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(editor.project))
        #expect(stored.outline(folded: []).count == 3)
        // A copy of what is inside is only that.
        editor.inOneStep { editor.copy(ModelSelection(layers: [layer("Box", editor)])) }
        editor.activate(object("Rock", editor))
        editor.inOneStep { editor.pasteWhole() }
        #expect(rows(editor) == ["Cart", "-Box", "Rock", "Box"])
        editor.undo()
        // Without the last one there is no folder.
        let way = try #require(editor.wayOut(of: .layer(layer("Box", editor))))
        editor.inOneStep { way.go() }
        #expect(rows(editor) == ["Box", "Rock"] && editor.project.objects[0].layers.map(\.name) == ["Box"])
        editor.undo()
        editor.inOneStep { editor.ungroup(.object(cart)) }
        #expect(rows(editor) == ["Box", "Rock"])
    }

    /// Whatever had bones before, a folder that is taken in hand gets the next ones.
    @Test func aFolderTakesOverInRig() {
        let editor = editor([("Hero", ["Hero"]), ("Cart", ["Cart"]), ("Horse", ["Horse"])]), hero = object("Hero", editor)
        var folder = UUID()
        editor.inOneStep { folder = editor.group(ModelSelection(objects: [object("Cart", editor), object("Horse", editor)])) }
        editor.activate(hero)
        editor.mode = .rig
        editor.inOneStep { editor.rigging.fit(.object) }
        #expect(editor.project.activeObjectID == hero && editor.project.activeObject.hasRig)
        editor.takeFolder(folder)
        #expect(editor.heldFolder == folder && editor.rigging.skeleton.isEmpty)
        editor.inOneStep { editor.rigging.fit(.object) }
        #expect(rows(editor) == ["Hero", "Folder", "-Cart", "-Horse"] && editor.project.objects.allSatisfy(\.hasRig) && editor.project.objects.map(\.skeleton.bones.count) == [1, 1])
    }

    /// On the canvas it is the same as in Model: the folder first, and whoever is inside goes on with the things in there.
    @Test func tapsInOtherModesTakeTheFolderFirst() {
        let editor = editor([("Rock", ["Rock"]), ("Cart", ["Cart"]), ("Horse", ["Horse"]), ("Dog", ["Dog"])])
        var folder = UUID(), kennel = UUID()
        editor.inOneStep { folder = editor.group(ModelSelection(objects: [object("Cart", editor), object("Horse", editor)])) }
        editor.inOneStep { kennel = editor.group(ModelSelection(objects: [object("Dog", editor)])) }
        editor.activate(object("Rock", editor))
        editor.mode = .animate
        editor.continueWith(object("Horse", editor))
        #expect(editor.heldFolder == folder && editor.project.activeObject.name == "Horse" && editor.animation.title == "Folder")
        #expect(editor.notice.map { String(localized: $0.text) } == "Folder")
        editor.continueWith(object("Cart", editor))
        #expect(editor.heldFolder == nil && editor.animation.title == "Cart")
        // A folder with a single thing in it says nothing new.
        editor.continueWith(object("Dog", editor))
        #expect(editor.heldFolder == nil && editor.animation.title == "Dog" && editor.project.folder(kennel) != nil)
        // Bones of their own cannot become a part of something.
        editor.change { $0.updateObject(object("Horse", editor)) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        editor.continueWith(object("Horse", editor))
        #expect(editor.heldFolder == nil && editor.animation.title == "Horse")
    }

    /// A folder with a single layer in it stays one with bones as well.
    @Test func bonesKeepAFolderWithOneLayer() {
        let editor = editor([("Hat", ["Hat"]), ("Rock", ["Rock"])])
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Hat", editor)])) }
        editor.mode = .rig
        editor.inOneStep { editor.rigging.fit(.object) }
        #expect(rows(editor) == ["Folder", "-Hat", "Rock"] && editor.project.activeObject.hasRig && editor.project.folders.isEmpty)
    }

    /// There is only room for one skeleton, so nothing with bones of its own goes into something else.
    @Test func bonesOfTheirOwnStayOutside() {
        let editor = editor([("Horse", ["Horse"]), ("Dog", ["Dog"])]), dog = object("Dog", editor)
        editor.change { $0.updateObject(dog) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        #expect(!editor.project.canJoin([.object(dog)]) && editor.project.canJoin([.object(object("Horse", editor))]))
    }

    // MARK: Folders

    @Test func anySelectionGoesIntoAFolder() {
        let editor = editor([("Cart", ["Box", "Wheel", "Axle"]), ("Horse", ["Horse"])])
        // Those that belong together stay together.
        editor.inOneStep { editor.group(ModelSelection(layers: [layer("Box", editor), layer("Wheel", editor)])) }
        #expect(rows(editor) == ["Cart", "-Folder", "--Box", "--Wheel", "-Axle"] + ["Horse"] && editor.project.folders.isEmpty)
        editor.undo()
        // From different places, they stand on their own.
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Horse", editor)], layers: [layer("Wheel", editor)])) }
        #expect(rows(editor) == ["Cart", "-Box", "-Axle", "Folder", "-Wheel", "-Horse"] && editor.heldFolder == editor.project.folders.first?.id)
        #expect(editor.isFolderMarked(editor.project.folders[0].id))
        editor.inOneStep { editor.ungroup(.folder(editor.project.folders[0].id)) }
        #expect(rows(editor) == ["Cart", "-Box", "-Axle", "Wheel", "Horse"])
    }

    @Test func foldersOfOldProjectsCanBeTakenApart() {
        let editor = editor([("Cart", ["Box", "Wheel", "Axle"]), ("Horse", ["Horse"])]), cart = object("Cart", editor)
        editor.change { $0.updateObject(cart) { $0.layers.append(ModelLayer(name: "Shape", collision: Collision())) } }
        #expect(editor.ungroupNeeds(.object(cart)) == nil)
        editor.inOneStep { editor.ungroup(.object(cart)) }
        #expect(rows(editor) == ["Box", "-Shape", "Wheel", "Axle", "Horse"] && editor.project.objects.map { $0.origin.x } == [0.5, 4.5, 8.5, 12.5])
        #expect(editor.modeling.selection.objects.count == 3)
        editor.undo()
        #expect(rows(editor) == ["Cart", "-Shape", "-Box", "-Wheel", "-Axle", "Horse"])
        // Bones belong to all of them.
        editor.change { $0.updateObject(cart) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        #expect(editor.ungroupNeeds(.object(cart)).map { String(localized: $0) } == "This folder has bones")
    }

    /// A folder that is in hand goes into another one as a whole. Whoever is inside of it stays in there.
    @Test func foldersGoIntoFolders() {
        let editor = editor([("Horse", ["Horse"]), ("Dog", ["Dog"]), ("Cat", ["Cat"])]), pets: Set = [object("Dog", editor), object("Cat", editor)]
        editor.inOneStep { editor.group(ModelSelection(objects: pets)) }
        editor.inOneStep { editor.group(ModelSelection(objects: pets.union([object("Horse", editor)]))) }
        #expect(rows(editor) == ["Folder 2", "-Horse", "-Folder", "--Dog", "--Cat"])
        editor.heldFolder = editor.project.folders.first { $0.name == "Folder" }?.id
        editor.inOneStep { editor.group(ModelSelection(objects: pets)) }
        #expect(rows(editor) == ["Folder 2", "-Horse", "-Folder 3", "--Folder", "---Dog", "---Cat"])
        editor.undo()
        editor.heldFolder = nil
        editor.inOneStep { editor.group(ModelSelection(objects: pets)) }
        #expect(rows(editor) == ["Folder 2", "-Horse", "-Folder", "--Folder 3", "---Dog", "---Cat"])
    }

    /// Whoever deletes a folder with everything in it does not want to keep an empty one.
    @Test func foldersGoWithTheirContents() {
        let editor = editor([("Horse", ["Horse"]), ("Dog", ["Dog"]), ("Cat", ["Cat"])])
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Dog", editor), object("Cat", editor)])) }
        editor.inOneStep { editor.modeling.deleteSelection() }
        #expect(rows(editor) == ["Horse"])
        editor.undo()
        editor.inOneStep { editor.delete(ModelSelection(objects: [object("Dog", editor)])) }
        editor.inOneStep { editor.delete(ModelSelection(objects: [object("Cat", editor)])) }
        #expect(rows(editor) == ["Horse", "Folder"])
    }

    // MARK: Tapping

    private func tap(_ name: String, _ editor: Editor) {
        let bounds = editor.project.allLayers.first { $0.name == name }!.mesh.bounds!, place = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.max.y, (bounds.min.z + bounds.max.z) / 2)
        editor.inOneStep { editor.modeling.tap(CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)) }
    }
    private func chosen(_ editor: Editor) -> [String] { (editor.modeling.selection.objects.map { name($0, editor) } + editor.modeling.selection.layers.map { name($0, editor) }).sorted() }

    /// The folder first, then what is inside. In there, a neighbor is one tap away.
    @Test func tapsGoFromTheFolderToTheInside() {
        let editor = editor([("Cart", ["Box", "Wheel"]), ("Horse", ["Horse"]), ("Dog", ["Dog"]), ("Cat", ["Cat"])])
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Dog", editor), object("Cat", editor)])) }
        editor.inOneStep { editor.group(ModelSelection(objects: Set(["Dog", "Cat", "Horse"].map { object($0, editor) }))) }
        #expect(rows(editor) == ["Cart", "-Box", "-Wheel", "Folder 2", "-Horse", "-Folder", "--Dog", "--Cat"])
        editor.modeling.clearSelection()
        // The handles are drawn over the middle, so the one at the end is the one to tap.
        tap("Cat", editor)
        #expect(chosen(editor) == ["Cat", "Dog", "Horse"] && editor.heldFolder == editor.project.folders.first { $0.name == "Folder 2" }?.id)
        tap("Cat", editor)
        #expect(chosen(editor) == ["Cat", "Dog"])
        tap("Cat", editor)
        #expect(chosen(editor) == ["Cat"] && editor.heldFolder == nil)
        tap("Dog", editor)
        #expect(chosen(editor) == ["Dog"])
        tap("Horse", editor)
        #expect(chosen(editor) == ["Horse"])
        // From there, the inner folder is a neighbor.
        tap("Cat", editor)
        #expect(chosen(editor) == ["Cat", "Dog"])
        // A folder whose layers belong together works the same way.
        tap("Wheel", editor)
        #expect(chosen(editor) == ["Cart"])
        tap("Wheel", editor)
        #expect(chosen(editor) == ["Wheel"])
        tap("Box", editor)
        #expect(chosen(editor) == ["Box"])
    }

    // MARK: Bones and keys

    @Test func aFolderTakesBonesAsOne() throws {
        let editor = editor([("Hat", ["Hat"]), ("Body", ["Body"]), ("Rock", ["Rock"])]), body = object("Body", editor)
        editor.inOneStep { editor.group(ModelSelection(objects: [object("Hat", editor), body])) }
        editor.inOneStep { editor.updateFolder(editor.project.folders[0].id) { $0.name = "Hero" } }
        let steps = editor.changeCount
        editor.mode = .rig
        #expect(editor.heldFolder != nil && editor.project.objects.count == 3)
        editor.inOneStep { editor.rigging.fit(.object) }
        // To people it is the same folder as before.
        #expect(rows(editor) == ["Hero", "-Hat", "-Body", "Rock"] && editor.project.folders.isEmpty && editor.project.activeObject.name == "Hero")
        #expect(editor.project.activeObject.hasRig && editor.project.objects.count == 2 && editor.changeCount == steps + 1)
        editor.undo()
        #expect(rows(editor) == ["Hero", "-Hat", "-Body", "Rock"] && !editor.project.objects.contains(where: \.hasRig))
        editor.undo()
        editor.undo()
        #expect(rows(editor) == ["Hat", "Body", "Rock"] && editor.project.allLayers.allSatisfy { $0.mesh.faces.count == 6 })
    }

    @Test func aFolderHasOneTimeline() {
        let editor = editor([("Door", ["Door"]), ("Window", ["Window"]), ("Rock", ["Rock"])])
        editor.inOneStep { editor.duplicateObject(object("Window", editor), linked: true) }
        editor.inOneStep { editor.group(ModelSelection(objects: Set(["Door", "Window", "Window 2"].map { object($0, editor) }))) }
        editor.mode = .animate
        // The list shows what the first key is for.
        #expect(editor.animation.title == "Folder")
        #expect(zip(rows(editor), editor.project.outline(folded: [])).filter { editor.isMarked($1) }.map(\.0) == ["Folder", "-Door", "-Window", "-Window 2"])
        editor.inOneStep { editor.animation.addClip() }
        #expect(rows(editor) == ["Folder", "-Door", "-Window", "-Window 2", "Rock"] && editor.project.activeObject.clips.count == 1 && editor.project.activeObject.link == nil)
        // Copies in there could move in different ways from now on, so somebody has to know.
        #expect(editor.notice.map { String(localized: $0.text) } == "No longer linked")
        // One step back, it is a folder again and still in hand.
        editor.undo()
        #expect(editor.heldFolder != nil && editor.heldFolder == editor.project.folders.first?.id && editor.animation.title == "Folder")
        // Something with bones of its own keeps the folder from becoming one thing.
        editor.change { $0.updateObject(object("Door", editor)) { $0.skeleton.add(parent: nil, head: .zero, tail: .up) } }
        #expect(!editor.bindHeldFolder(.animation) && editor.project.objects.count == 4)
    }

    @Test func aFolderCanBePaintedWith() {
        let editor = editor([("Trunk", ["Trunk"]), ("Crown", ["Crown"]), ("Rock", ["Rock"])])
        var folder = UUID()
        editor.inOneStep { folder = editor.group(ModelSelection(objects: [object("Trunk", editor), object("Crown", editor)])) }
        // Its picture, and what would go into the library.
        #expect(editor.project.piece(folder)?.layers.map(\.name) == ["Crown", "Trunk"] && editor.project.piece(folder)?.activeObject.origin == .zero && editor.project.objects.count == 3)
        editor.inOneStep { editor.modeling.paint(with: .object(folder)) }
        #expect(editor.modeling.tool == .stamp && editor.modeling.stampSources == [.object(folder)] && object("Folder", editor) == folder && rows(editor) == ["Folder", "-Trunk", "-Crown", "Rock"])
    }
}
