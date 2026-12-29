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
        editor.inOneStep { editor.joinFolder(folder) }
        #expect(rows(editor.project) == ["Trees 2", "-A 2", "-B 2", "Trees", "C"] && editor.project.objects.first { $0.name == "Trees" }?.layers.count == 2)
        editor.inOneStep { editor.deleteFolder(editor.project.folders[0].id) }
        #expect(rows(editor.project) == ["Trees", "C"])
        for _ in 0..<5 { editor.undo() }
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
        editor.inOneStep { editor.toggleLock(ofLayer: folder.id) }
        #expect(editor.project.layers.filter { $0.isLocked }.count == 3)
        editor.undo()
        editor.inOneStep { editor.dissolveLayerFolder(folder.id) }
        #expect(tree(editor.project) == ["D", "C", "A", "B"])
        editor.undo()
        editor.inOneStep { editor.mergeLayers([folder.id], into: folder.id) }
        #expect(tree(editor.project) == ["D", "Folder", "B"] && editor.activeLayer?.mesh.faces.count == 12)
        editor.undo()
        editor.inOneStep { editor.deleteLayerFolder(folder.id) }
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
