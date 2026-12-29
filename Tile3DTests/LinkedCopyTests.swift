import Foundation
import simd
import Testing
@testable import Tile3D

/// Linked copies always look the same, wherever they are.
@MainActor struct LinkedCopyTests {
    private let editor: Editor
    private let first: UUID
    private let second: UUID
    private let third: UUID
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Three links of one object: where it is, moved and turned, and mirrored and larger.
    init() throws {
        var project = Project.starter()
        project.objects[0].name = "Tree"
        let sheet = project.sheets[0].id
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in Self.uv }, sheet: sheet)
        editor = Editor(document: ProjectDocument(project: project))
        first = project.objects[0].id
        var ids: [UUID] = []
        for matrix in [
            simd_float4x4(translation: SIMD3(5, 0, 2), rotation: simd_quatf(angle: 0.7, axis: .up), scale: .one),
            simd_float4x4(translation: SIMD3(-4, 1, 0), rotation: simd_quatf(angle: -1.2, axis: simd_normalize(SIMD3(1, 2, 3))), scale: SIMD3(-1.5, 1.5, 1.5))
        ] {
            let editor = editor, first = first
            editor.inOneStep {
                editor.change { project in
                    let copy = project.addLinkedCopy(of: first, named: project.freeObjectName(like: "Tree"))!
                    project.updateObject(copy) { $0.transform(by: matrix) }
                    ids.append(copy)
                }
            }
        }
        (second, third) = (ids[0], ids[1])
    }

    private func object(_ id: UUID) -> SceneObject { editor.project.objects.first { $0.id == id }! }

    /// Every copy has to be the first one, moved by its own placement.
    private func expectSame(_ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        let source = object(first)
        for id in [second, third] {
            let copy = object(id), way = copy.link!.placement.matrix * source.link!.placement.matrix.inverse
            // A copy that is a single layer has the only name of that.
            let names = [copy, source].map { object in object.layers.map { $0.id == object.onlyLayer?.id ? "" : $0.name } }
            #expect(names[0] == names[1] && copy.layers.map(\.isVisible) == source.layers.map(\.isVisible), comment, sourceLocation: sourceLocation)
            #expect(simd_distance(copy.origin, way.transform(point: source.origin)) < 1e-3, comment, sourceLocation: sourceLocation)
            #expect(Set(copy.layers.map(\.id)).isDisjoint(with: source.layers.map(\.id)), comment, sourceLocation: sourceLocation)
            for (a, b) in zip(source.layers, copy.layers) {
                #expect(a.mesh.faces.count == b.mesh.faces.count && a.mesh.vertices.count == b.mesh.vertices.count, comment, sourceLocation: sourceLocation)
                #expect(zip(a.mesh.vertices, b.mesh.vertices).allSatisfy { simd_distance(way.transform(point: $0.position), $1.position) < 1e-3 }, comment, sourceLocation: sourceLocation)
                #expect(zip(a.mesh.faces, b.mesh.faces).allSatisfy { Set($0.indices) == Set($1.indices) && $0.sheet == $1.sheet }, comment, sourceLocation: sourceLocation)
            }
            #expect(copy.clips.map(\.name) == source.clips.map(\.name) && copy.skeleton.bones.map(\.name) == source.skeleton.bones.map(\.name), comment, sourceLocation: sourceLocation)
        }
    }

    private func edit(_ id: UUID, _ body: (inout Project) -> Void) {
        editor.inOneStep {
            editor.change { project in project.within(id, body) }
        }
    }

    @Test func whateverChangesInOneChangesInAll() {
        #expect(editor.project.objects.count == 3 && Set(editor.project.linkedCopies(of: second)) == [first, second, third])
        expectSame("copied")
        let sheet = editor.project.sheets[0].id
        edit(first) { $0.layers[0].mesh.addBlock(at: SIMD3(0, 1, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet) }
        expectSame("a block in the first")
        edit(third) { $0.layers[0].mesh.updateVertices([0, 1, 2]) { $1.position.y += 0.25 } }
        expectSame("points in a mirrored copy")
        edit(second) { $0.layers[0].mesh.removeFaces([0, 3]) }
        expectSame("tiles gone")
        edit(second) { $0.layers[0].isVisible = false }
        expectSame("a hidden layer")
        editor.updateObject(third) { $0.origin += SIMD3(0.5, 0, 0) }
        expectSame("another origin")
    }

    @Test func layersComeAndGoEverywhere() throws {
        let known = object(second).layers[0].id
        edit(first) { $0.layers.insert(ModelLayer(name: "Leaves", mesh: Mesh()), at: 0) }
        edit(second) { project in
            let sheet = project.sheets[0].id
            project.layers[0].mesh.addBlock(at: SIMD3(9, 3, 9), size: 1, uv: { _ in Self.uv }, sheet: sheet)
            project.layers[1].parent = project.layers[0].id
        }
        expectSame("a new layer")
        // Everybody can go on with the layer that they had in hand.
        #expect(object(second).layers.map(\.id).contains(known))
        for id in [first, second, third] { #expect(object(id).layers[1].parent == object(id).layers[0].id) }
        edit(third) { project in _ = project.duplicateLayer(project.layers[1].id) { "\($0) copy" } }
        expectSame("a copied layer")
        for id in [first, second, third] { #expect(Set(object(id).layers.compactMap(\.twin)).count == 3) }
        edit(third) { project in project.removeLayer(project.layers[0].id) }
        expectSame("a layer gone")
        #expect(object(first).layers.count == 2 && object(first).layers.allSatisfy { $0.parent == nil })
    }

    @Test func placesAndNamesAreTheirOwn() {
        let before = object(first), other = object(third)
        editor.transformObjects([second], by: simd_float4x4(translation: SIMD3(0, 3, 0)))
        editor.updateObject(second) { ($0.name, $0.isVisible) = ("Oak", false) }
        #expect(object(first).layers[0].mesh.revision == before.layers[0].mesh.revision && object(first).name == "Tree" && object(first).isVisible)
        #expect(object(third).layers[0].mesh.revision == other.layers[0].mesh.revision)
        edit(second) { $0.layers[0].mesh.updateVertices([4]) { $1.position.x -= 0.5 } }
        expectSame("after moving one")
        #expect(object(second).name == "Oak")
    }

    @Test func bonesAndMotionFollow() throws {
        edit(second) { project in
            let hip = project.skeleton.add(name: "Hip", parent: nil, head: project.activeObject.origin, tail: project.activeObject.origin + .up)
            var clip = Clip(name: "Sway")
            clip.updateTrack(.bone(hip)) { $0.setKey(Keyframe(frame: 0, pose: Pose(translation: SIMD3(1, 0, 0)))) }
            clip.updateTrack(.layer(project.layers[0].id)) { $0.setKey(Keyframe(frame: 3, pose: Pose(translation: SIMD3(0, 1, 0)))) }
            project.clips = [clip]
        }
        expectSame("a rig")
        let source = object(second), way = object(third).link!.placement.matrix * source.link!.placement.matrix.inverse
        for id in [first, third] {
            let copy = object(id)
            #expect(copy.clips[0].tracks.contains { $0.target == .layer(copy.layers[0].id) })
        }
        #expect(simd_distance(object(third).skeleton.bones[0].tail, way.transform(point: source.skeleton.bones[0].tail)) < 1e-3)
        // A pose moves along the axes of the scene, so it turns with the copy.
        let moved = object(third).clips[0].tracks[0].keys[0].pose.translation, wanted = way.transform(point: SIMD3(1, 0, 0)) - way.transform(point: .zero)
        #expect(simd_distance(moved, wanted) < 1e-3)
    }

    @Test func oneStepTakesEverythingBack() throws {
        let before = editor.project.objects.map { $0.layers[0].mesh.vertices }
        editor.beginChange()
        for _ in 0..<5 { editor.change { project in project.within(first) { $0.layers[0].mesh.updateVertices(0..<4) { $1.position.y += 0.1 } } } }
        editor.endChange()
        expectSame("dragged")
        editor.undo()
        #expect(editor.project.objects.map { $0.layers[0].mesh.vertices } == before)
        editor.redo()
        expectSame("made again")
        let saved = try ProjectPackage.read(ProjectPackage.write(editor.project))
        #expect(Set(saved.linkedCopies(of: first)) == [first, second, third])
        #expect(saved.objects.map { $0.layers[0].twin } == editor.project.objects.map { $0.layers[0].twin })
    }

    @Test func someGoTheirOwnWay() throws {
        editor.updateObject(second) { $0.unlink() }
        #expect(editor.project.linkedCopies(of: second) == [second] && editor.project.linkedCopies(of: first).count == 2)
        let before = object(second).layers[0].mesh.revision
        edit(first) { $0.layers[0].mesh.removeFaces([0]) }
        #expect(object(second).layers[0].mesh.revision == before && object(third).layers[0].mesh.faces.count == 5)
        // Two of them become one object, and the last one stays as it was.
        let faces = object(third).layers[0].mesh.faces.count
        editor.change { $0.joinObjects([first, second]) }
        #expect(object(third).layers.count == 1 && object(third).layers[0].mesh.faces.count == faces && object(first).link == nil)
        #expect(editor.project.piece(third)?.objects[0].link == nil)
    }

    /// Projects that were copied as files have the same links, but not always the same trees.
    @Test func pastedObjectsOnlyLinkToEqualOnes() {
        var other = editor.project
        other.objects.removeAll { $0.id != second }
        other.activeObjectID = second
        var project = editor.project
        for object in project.adoptObjects(of: other) { project.add(object) }
        #expect(project.linkedCopies(of: first).count == 4)
        other.layers[0].mesh.removeFaces([0])
        for object in project.adoptObjects(of: other) { project.add(object) }
        #expect(project.objects.count == 5 && project.linkedCopies(of: first).count == 4)
    }

    private var folded: Set<UUID> { Set(editor.project.objects.map(\.id)) }
    private var group: UUID { object(first).link!.group }

    /// Everybody can see every copy, and that it is linked. Three trees can also take one row, which stands for the one in hand.
    @Test func copiesCanShareARow() throws {
        func rows() -> [Project.OutlineRow] { editor.project.outline(folded: folded, sharedLinks: editor.sharedLinks) }
        #expect(editor.sharedLinks.isEmpty && rows().count == 3 && rows().allSatisfy { $0.copies == 3 && $0.members == [$0.item.id] })
        editor.sharedLinks = [group]
        editor.activate(third)
        #expect(rows().map(\.item.id) == [third] && rows()[0].copies == 3 && rows()[0].together.count == 3)
        editor.activate(first)
        #expect(rows().map(\.item.id) == [first])
        editor.addObject()
        #expect(rows().count == 2 && rows().contains { $0.copies == 3 } && rows().contains { $0.copies == 1 && $0.together.isEmpty })
        editor.unlinkObjects([second])
        #expect(rows().count == 3)
        editor.unlinkObjects([third])
        // Nothing is left to be linked with.
        #expect(rows().allSatisfy { $0.copies == 1 && $0.together.isEmpty } && editor.project.linkedCopies(of: [first, second, third]).isEmpty)
    }

    /// The number tells about all of them, also when some are in a folder.
    @Test func copiesInFoldersHaveRowsThere() throws {
        editor.sharedLinks = [group]
        editor.inOneStep { editor.addFolder(with: [second]) }
        let rows = editor.project.outline(folded: folded, sharedLinks: editor.sharedLinks), inside = try #require(rows.first { $0.depth == 1 })
        #expect(rows.count == 3 && inside.item == .object(second) && inside.together.isEmpty && inside.copies == 3)
        #expect(rows.contains { $0.together.count == 2 && $0.copies == 3 })
    }

    @Test func allOfThemGoTheirOwnWayInOneStep() throws {
        func ways(_ ids: Set<UUID>) -> [String] { editor.waysToUnlink(ids).map { String(localized: $0.title) } }
        #expect(ways([second]) == ["Unlink", "Unlink All 3 Copies"] && ways([first, second]) == ["Unlink 2 Copies", "Unlink All 3 Copies"])
        #expect(ways([first, second, third]) == ["Unlink All 3 Copies"])
        editor.inOneStep { editor.unlinkObjects([third]) }
        // The last two only have each other.
        #expect(ways([first]) == ["Unlink"] && editor.waysToUnlink([first])[0].objects == [first, second] && ways([third]).isEmpty)
        editor.undo()
        let everything = try #require(editor.waysToUnlink([second]).last).objects
        editor.inOneStep { editor.unlinkObjects(everything) }
        #expect(editor.project.objects.allSatisfy { $0.link == nil && $0.layers.allSatisfy { $0.twin == nil } })
        let revisions = [first, third].map { object($0).layers[0].mesh.revision }
        edit(second) { $0.layers[0].mesh.removeFaces([0]) }
        #expect([first, third].map { object($0).layers[0].mesh.revision } == revisions && object(second).layers[0].mesh.faces.count == 5)
        editor.undo()
        editor.undo()
        #expect(Set(editor.project.linkedCopies(of: first)) == [first, second, third])
        expectSame("linked again")
    }

    /// A house with windows that are linked: a linked copy changes with it, and an unlinked one only within itself.
    @Test func foldersBringTheirLinksAlong() throws {
        editor.addObject()
        let wall = editor.project.activeObjectID, sheet = editor.project.sheets[0].id
        edit(wall) { $0.layers[0].mesh.addBlock(at: SIMD3(0, 9, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet) }
        let house = editor.inOneStep { editor.addFolder(with: [first, second, wall]) }

        let linked = try #require(editor.inOneStep { editor.duplicateFolder(house, linked: true) }), inside = editor.project.objects(inFolder: linked)
        #expect(inside.count == 3 && editor.project.linkedCopies(of: first).count == 5 && editor.project.linkedCopies(of: wall).count == 2)
        edit(wall) { $0.layers[0].mesh.removeFaces([0]) }
        #expect(editor.project.linkedCopies(of: wall).allSatisfy { object($0).layers[0].mesh.faces.count == 5 })

        let alone = try #require(editor.inOneStep { editor.duplicateFolder(house) }), own = editor.project.objects(inFolder: alone)
        #expect(own.count == 3 && editor.project.linkedCopies(of: first).count == 5 && editor.project.linkedCopies(of: wall).count == 2)
        let windows = own.filter { editor.project.linkedCopies(of: $0).count > 1 }
        #expect(windows.count == 2 && Set(editor.project.linkedCopies(of: windows[0])) == Set(windows) && own.contains { object($0).link == nil })
        let before = object(first).layers[0].mesh.revision
        edit(windows[0]) { $0.layers[0].mesh.removeFaces([0, 1]) }
        #expect(windows.allSatisfy { object($0).layers[0].mesh.faces.count == 4 } && object(first).layers[0].mesh.revision == before)
        #expect(simd_distance(object(windows[1]).origin, object(second).origin) < 1e-4)
    }

    /// The same goes for several objects without a folder.
    @Test func unlinkedCopiesStayTogether() {
        let pair = editor.inOneStep { editor.duplicateObjects([first, second]) }, before = object(third).layers[0].mesh.revision
        #expect(pair.count == 2 && Set(editor.project.linkedCopies(of: pair.first!)) == pair && editor.project.linkedCopies(of: first).count == 3)
        edit(pair.first!) { $0.layers[0].mesh.removeFaces([0]) }
        #expect(pair.allSatisfy { object($0).layers[0].mesh.faces.count == 5 } && object(third).layers[0].mesh.revision == before)
    }

    /// What happens to a row that they share happens to all of them.
    @Test func aSharedRowMovesAndHidesAllOfThem() throws {
        editor.addObject()
        editor.sharedLinks = [group]
        let other = editor.project.activeObjectID
        // The row stands for one of the others, but it is where the first one is. New copies come right below the one they are made from.
        editor.activate(second)
        let all: [UUID] = [first, third, second]
        var rows = editor.project.outline(folded: folded, sharedLinks: editor.sharedLinks), row = try #require(rows.first { $0.copies == 3 })
        #expect(row.item == .object(second) && row.members == all && row.anchor == first)
        #expect(rows.first { $0.item == .object(other) }?.members == [other])
        for (sibling, order) in [(UUID?.none, [other] + all), (other, all + [other])] {
            editor.inOneStep { editor.place(row.members, inFolder: nil, above: sibling) }
            #expect(editor.project.objects.map(\.id) == order)
        }
        // Above one of themselves is where they are already.
        editor.inOneStep { editor.place(row.members, inFolder: nil, above: second) }
        #expect(editor.project.objects.map(\.id) == all + [other])

        func visible() -> [Bool] { [first, second, third, other].map { object($0).isVisible } }
        editor.inOneStep { editor.toggleObjects([second]) }
        // One of them can still be seen, so the next tap hides the rest.
        #expect(editor.isAnyVisible(Set(row.members)))
        editor.inOneStep { editor.toggleObjects(Set(row.members)) }
        #expect(visible() == [false, false, false, true] && !editor.isAnyVisible(Set(row.members)))
        editor.inOneStep { editor.toggleObjects(Set(row.members)) }
        #expect(visible() == [true, true, true, true])
        // It joins a selection with all of them, and leaves it the same way.
        editor.modeling.select(objects: [other])
        editor.toggleRow(row)
        #expect(editor.modeling.selection.objects == Set(all + [other]))
        editor.toggleRow(row)
        #expect(editor.modeling.selection.objects == [other])

        // With a row for each of them, every row stands for itself again.
        editor.sharedLinks = []
        rows = editor.project.outline(folded: folded, sharedLinks: editor.sharedLinks)
        #expect(rows.count == 4 && rows.allSatisfy { $0.members == [$0.item.id] })
    }

    /// Only a forest that somebody opens again is too much for a list.
    @Test func manyCopiesShareARowFromTheStart() {
        var project = editor.project
        func add(until count: Int) { while project.objects.count < count { _ = project.addLinkedCopy(of: first, named: "Tree") } }
        add(until: 12)
        #expect(Editor(document: ProjectDocument(project: project)).sharedLinks.isEmpty)
        add(until: 13)
        #expect(Editor(document: ProjectDocument(project: project)).sharedLinks == [group])
        // While somebody makes one after the other, nothing folds up by itself.
        for _ in 0..<12 { editor.duplicateObjects([first], linked: true) }
        #expect(editor.sharedLinks.isEmpty)
    }

    /// Painted copies share a row, and a project opens the way it was left.
    @Test func sharedRowsComeBack() throws {
        var saves = 0
        editor.changed = { saves += 1 }
        #expect(editor.toolMemory.sharedLinks == nil)
        editor.sharedLinks = [group, UUID()]
        #expect(saves == 1)
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), again = Editor(document: ProjectDocument(project: editor.project))
        #expect(again.sharedLinks.isEmpty)
        again.toolMemory = memory
        // Links that are gone by now are left out.
        #expect(again.sharedLinks == [group])
        // Very many copies share one in any case, also when the file says nothing about them.
        var project = editor.project
        while project.objects.count < 13 { _ = project.addLinkedCopy(of: first, named: "Tree") }
        let crowded = Editor(document: ProjectDocument(project: project))
        editor.sharedLinks = []
        crowded.toolMemory = editor.toolMemory
        #expect(crowded.sharedLinks == [group])
    }

    @Test func duplicatesGoOnTheSameWay() {
        CanvasSettings.shared.repeatsMovement = true
        let fourth = editor.duplicateObjects([second], linked: true).first!
        editor.transformObjects([fourth], by: simd_float4x4(translation: SIMD3(2, 0, 0)))
        let fifth = editor.duplicateObjects([fourth], linked: true).first!
        #expect(editor.project.linkedCopies(of: first).count == 5)
        #expect(simd_distance(object(fifth).origin, object(second).origin + SIMD3(4, 0, 0)) < 1e-4)
        edit(fifth) { $0.layers[0].mesh.updateVertices([1]) { $1.position.y += 0.5 } }
        expectSame("a change in a copy of a copy")
        // Somebody may want one that does not follow the others, and it goes on the same way.
        let alone = editor.duplicateObjects([fifth]).first!, old = object(alone).layers[0].mesh.revision
        #expect(object(alone).link == nil && object(alone).layers.allSatisfy { $0.twin == nil } && editor.project.linkedCopies(of: first).count == 5)
        #expect(simd_distance(object(alone).origin, object(fifth).origin + SIMD3(2, 0, 0)) < 1e-4)
        edit(first) { $0.layers[0].mesh.updateVertices([1]) { $1.position.y += 0.5 } }
        #expect(object(alone).layers[0].mesh.revision == old)
    }

    /// A forest has to follow a finger.
    @Test func manyCopiesFollowQuickly() {
        var project = Project.starter()
        let sheet = project.sheets[0].id, tree = project.objects[0].id
        for x in 0..<50 { project.layers[0].mesh.addBlock(at: SIMD3(Float(x) * 2, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet) }
        for index in 0..<100 {
            let copy = project.addLinkedCopy(of: tree, named: "Tree \(index + 2)")!
            project.updateObject(copy) { $0.transform(by: simd_float4x4(translation: SIMD3(0, 0, Float(index) * 3 + 3))) }
        }
        let editor = Editor(document: ProjectDocument(project: project)), clock = ContinuousClock()
        editor.beginChange()
        let time = clock.measure {
            for _ in 0..<10 { editor.change { $0.within(tree) { $0.layers[0].mesh.updateVertices([0]) { $1.position.y += 0.1 } } } }
        }
        editor.endChange()
        print("LINKS 100 copies of 300 tiles: \(time / 10) for every move")
        #expect(time / 10 < .milliseconds(12))
    }
}
