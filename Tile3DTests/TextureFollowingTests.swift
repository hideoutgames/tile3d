import Foundation
import simd
import Testing
@testable import Tile3D

/// Whatever people do with a model, its unwrapped faces keep pixels of their own.
@MainActor struct TextureFollowingTests {
    private typealias Shapes = UnwrapTests

    init() { CanvasSettings.shared.asksToConvert = false }

    private func editor(_ mesh: Mesh, unwraps: Bool = true, detail: Int = 1, _ sheets: [Sheet] = [Shapes.sheet]) -> Editor {
        let editor = Editor(document: ProjectDocument(project: Shapes.project(mesh, sheets)))
        if unwraps { editor.inOneStep { editor.change { _ = $0.unwrap(Unwrapped.everything(in: $0), detail: detail, wholeLayers: true, named: "Thing") } } }
        editor.modeling.elementKind = .face
        return editor
    }

    private func texture(_ project: Project) throws -> Sheet { try #require(project.sheets.first { $0.isUnwrapped }) }
    private func pixels(_ project: Project) -> [RGBA] { project.sheets.first(where: \.isUnwrapped)?.composite.pixels ?? [] }

    /// What has to be true after every step.
    private func expectOrder(_ project: Project, isWhole: Bool = true, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        for sheet in project.sheets where sheet.isUnwrapped {
            #expect(Unwrapped.shared(in: project, on: sheet.id) == 0, comment, sourceLocation: sourceLocation)
            let size = SIMD2(Float(sheet.width), Float(sheet.height)), faces = project.allLayers.flatMap(\.mesh.faces).filter { $0.sheet == sheet.id }
            #expect(faces.allSatisfy { all($0.uvBounds.min .>= 0) && all($0.uvBounds.max .<= size) }, comment, sourceLocation: sourceLocation)
            // Nothing is left of what was there before.
            let isShown = project.shownPixels(of: sheet)
            for layer in sheet.bitmaps { #expect(!zip(layer.image.pixels, isShown).contains { $0.a > 0 && !$1 }, comment, sourceLocation: sourceLocation) }
        }
        if isWhole { for layer in project.allLayers where layer.texture != nil { #expect(layer.mesh.faces.allSatisfy { project.sheet($0.sheet)?.isUnwrapped == true }, comment, sourceLocation: sourceLocation) } }
    }

    private func faces(_ editor: Editor, _ way: SIMD3<Float>) -> Set<Int> {
        let mesh = editor.project.layers[0].mesh
        return Set(mesh.faces.indices.filter { dot(mesh.normal(of: $0), way) > 0.9 })
    }

    // MARK: New faces

    @Test func newTilesGetTheirOwnPixels() throws {
        let editor = editor(Shapes.blocks([.zero])), before = editor.project.layers[0].mesh.faces, old = try texture(editor.project)
        let tiles = self.editor(Shapes.blocks([.zero]), unwraps: false)
        for editor in [editor, tiles] { editor.inOneStep { editor.changeMesh { $0.append(Shapes.blocks([SIMD3(3, 0, 0), SIMD3(3, 1, 0)])) } } }
        let project = editor.project, new = try texture(project)
        #expect(Array(project.layers[0].mesh.faces.prefix(6)) == before && new.id == old.id)
        #expect(Unwrapped.difference(tiles.project, project) == 0)
        expectOrder(project)
        // There was no room for them, so the texture is larger, and everything is still where it was.
        #expect(new.width * new.height > old.width * old.height && new.composite.cropped(to: old.bounds).pixels.indices.allSatisfy { index in old.composite.pixels[index].a == 0 || new.composite.cropped(to: old.bounds).pixels[index] == old.composite.pixels[index] })
        editor.undoStep()
        #expect(pixels(editor.project) == old.composite.pixels && editor.project.layers[0].mesh.faces == before)
    }

    /// Whatever grows out of a painted face looks like it, and can be painted on its own.
    @Test func growingFacesKeepTheirPaint() throws {
        let editor = editor(Shapes.blocks([.zero])), top = faces(editor, .up), place = editor.project.layers[0].mesh.faces[top.first!].pixelArea
        editor.inOneStep { editor.change { $0.sheets[1].layers[0].image[place.x + 3, place.y + 4] = .white } }
        editor.modeling.selection = ModelSelection(faces: top)
        editor.inOneStep { editor.modeling.extrude() }
        let mesh = editor.project.layers[0].mesh
        #expect(mesh.faces.count == 10 && editor.modeling.selection.faces.count == 1)
        expectOrder(editor.project)
        let sheet = try texture(editor.project)
        #expect(sheet.composite[place.x + 3, place.y + 4] == .white)
        // Everything is still selected after going back and forth.
        let selected = editor.modeling.selection
        editor.undoStep()
        editor.redo()
        #expect(editor.modeling.selection == selected && editor.project.layers[0].mesh.faces == mesh.faces)
    }

    /// A tile on a painted face goes to where the face was, so the texture does not fall apart. What a copy still shows stays, though.
    @Test(arguments: [false, true]) func newPicturesStayInPlace(hasCopy: Bool) throws {
        let editor = editor(Shapes.blocks([.zero, SIMD3(1, 0, 0)])), first = editor.project.activeObjectID, top = try #require(faces(editor, .up).min())
        if hasCopy {
            let copies = editor.inOneStep { editor.duplicateObjects([first]) }
            editor.inOneStep { editor.unlinkObjects(Set(copies)) }
            editor.inOneStep { editor.change { $0.activeObjectID = first } }
        }
        let old = editor.project, before = old.layers[0].mesh.faces, others = old.allLayers.filter { $0.id != old.layers[0].id }.map(\.mesh.faces)
        editor.inOneStep {
            editor.changeMesh { mesh in
                mesh.updateFaces { index, face in
                    guard index == top else { return }
                    face.sheet = Shapes.sheet.id
                    for (corner, place) in Shapes.tile(6, 6).enumerated() { face.setUV(place, at: corner) }
                }
            }
        }
        let faces = editor.project.layers[0].mesh.faces, sheet = try texture(editor.project)
        #expect(faces[top].sheet == sheet.id && (faces[top].pixelArea == before[top].pixelArea) == !hasCopy)
        #expect(sheet.composite.cropped(to: faces[top].pixelArea).pixels == Shapes.sheet.composite.cropped(to: PixelRect(x: 96, y: 96, width: 16, height: 16)).pixels)
        #expect(faces.indices.allSatisfy { $0 == top || faces[$0] == before[$0] } && editor.project.allLayers.filter { $0.id != editor.project.layers[0].id }.map(\.mesh.faces) == others)
        expectOrder(editor.project)
    }

    /// Nothing happens in the middle of a drag. At its end, faces that got a lot larger have more pixels, and still look the same.
    @Test func largerFacesGetMorePixels() throws {
        let editor = editor(Shapes.blocks([.zero])), old = editor.project
        let upper = Set(old.layers[0].mesh.vertices.indices.filter { old.layers[0].mesh.position($0).y > 0.9 })
        editor.beginChange()
        for step in 1...4 {
            editor.change { $0.layers[0].mesh.updateVertices(upper) { $1.position.y = 1 + Float(step) / 4 } }
            #expect(editor.project.layers[0].mesh.faces == old.layers[0].mesh.faces)
        }
        editor.endChange()
        let mesh = editor.project.layers[0].mesh, sizes = [SIMD3<Float>.forward, .right, -.right, -.forward].map { Shapes.place(mesh, $0).size }
        #expect(sizes.allSatisfy { $0 == SIMD2(16, 32) } && Shapes.place(mesh, .up).size == SIMD2(16, 16))
        #expect(Shapes.place(mesh, .up) == Shapes.place(old.layers[0].mesh, .up) && Unwrapped.difference(old, editor.project) == 0)
        expectOrder(editor.project)
        // Going back to the old size loses nothing, because they keep these pixels.
        editor.inOneStep { editor.changeMesh { $0.updateVertices(upper) { $1.position.y = 1 } } }
        #expect(editor.project.layers[0].mesh.faces == mesh.faces && Unwrapped.difference(old, editor.project) == 0)
        // A little more or less changes nothing either.
        editor.inOneStep { editor.changeMesh { $0.updateVertices(upper) { $1.position.y = 2.3 } } }
        #expect(editor.project.layers[0].mesh.faces == mesh.faces)
    }

    /// When a whole layer gets larger, its texture begins from scratch, instead of leaving a hole where everything was.
    @Test func aLargerLayerStartsOver() throws {
        let editor = editor(Shapes.blocks([.zero])), old = editor.project
        editor.inOneStep { editor.changeMesh { mesh in mesh.updateVertices(mesh.vertices.indices) { $1.position *= 2 } } }
        let sheet = try texture(editor.project)
        #expect(sheet.width == 128 && sheet.height == 128 && Unwrapped.difference(old, editor.project) == 0)
        expectOrder(editor.project)
    }

    @Test func lostFacesLeaveNothingBehind() throws {
        let editor = editor(Shapes.blocks([.zero, SIMD3(4, 0, 0)])), old = editor.project
        editor.inOneStep { editor.changeMesh { $0.removeFaces(Set(0..<6)) } }
        #expect(pixels(editor.project).count { $0.a > 0 } == 6 * 256)
        expectOrder(editor.project)
        // The last one takes the texture along, together with its layer.
        editor.inOneStep { editor.delete(ModelSelection(objects: [editor.project.activeObjectID])) }
        #expect(editor.project.sheets.map(\.id) == [Shapes.sheet.id])
        editor.undoStep()
        editor.undoStep()
        #expect(pixels(editor.project) == pixels(old) && editor.project.layers[0].mesh.faces == old.layers[0].mesh.faces)
    }

    /// An empty layer still knows what it was, so new tiles in it are painted ones again.
    @Test func anEmptyLayerKeepsItsTexture() throws {
        let editor = editor(Shapes.blocks([.zero]))
        editor.inOneStep { editor.changeMesh { $0.removeFaces(Set(0..<6)) } }
        #expect(editor.project.sheets.count == 2)
        editor.inOneStep { editor.changeMesh { $0.append(Shapes.blocks([.zero])) } }
        expectOrder(editor.project)
        #expect(pixels(editor.project).count { $0.a > 0 } == 6 * 256)
    }

    // MARK: Single faces

    /// Only one face has a texture. New tiles stay tiles, and the face becomes one again when somebody paints it with a tile.
    @Test func singleFacesBesideTiles() throws {
        let editor = editor(Shapes.blocks([.zero]), unwraps: false), front = faces(editor, .forward), layer = editor.project.layers[0].id
        editor.inOneStep { editor.change { _ = $0.unwrap([layer: front], detail: 1, wholeLayers: false, named: "Door") } }
        let id = try texture(editor.project).id
        editor.inOneStep { editor.changeMesh { $0.append(Shapes.blocks([SIMD3(2, 0, 0)])) } }
        #expect(editor.project.layers[0].mesh.faces.count { $0.sheet == id } == 1)
        // A copy of the face is another face, with pixels of its own.
        editor.modeling.selection = ModelSelection(faces: front)
        editor.inOneStep { editor.modeling.extrude() }
        #expect(editor.project.layers[0].mesh.faces.count { $0.sheet == id } >= 1)
        expectOrder(editor.project, isWhole: false)
        editor.inOneStep {
            editor.changeMesh { mesh in
                mesh.updateFaces { _, face in
                    guard face.sheet == id else { return }
                    face.sheet = Shapes.sheet.id
                    for (corner, place) in Shapes.tile(3, 3).enumerated() where corner < face.count { face.setUV(place, at: corner) }
                }
            }
        }
        #expect(!editor.project.sheets.contains { $0.isUnwrapped })
    }

    // MARK: Several layers

    /// Linked copies share everything, so they also share their pixels.
    @Test func linkedCopiesFollow() throws {
        let editor = editor(Shapes.blocks([.zero]), unwraps: false), first = editor.project.activeObjectID
        editor.inOneStep { _ = editor.duplicateObjects([first]) }
        #expect(editor.project.objects.count == 2 && editor.project.objects[1].link != nil)
        editor.inOneStep { editor.change { _ = $0.unwrap(Unwrapped.everything(in: $0), detail: 2, wholeLayers: true, named: "Thing") } }
        func expectSame() {
            let layers = editor.project.allLayers
            #expect(layers.count == 2 && layers[0].texture != nil && layers[0].texture == layers[1].texture && layers[0].mesh.faces.map(\.uv) == layers[1].mesh.faces.map(\.uv))
            expectOrder(editor.project)
        }
        expectSame()
        let sheet = try texture(editor.project)
        #expect(sheet.width == 128)
        for object in editor.project.objects.map(\.id) {
            editor.inOneStep { editor.change { $0.activeObjectID = object } }
            editor.inOneStep { editor.changeMesh { mesh in
                var more = Shapes.blocks([SIMD3(0, 2, 0)])
                more.updateVertices(more.vertices.indices) { $1.position += mesh.bounds!.min }
                mesh.append(more)
            } }
            expectSame()
        }
    }

    /// A copy that gets larger as a whole says nothing about the others, so their pixels stay where they are. What is done to it later counts for all.
    @Test func largerCopiesLeaveTheOthersAlone() throws {
        let editor = editor(Shapes.blocks([.zero])), first = editor.project.activeObjectID, faces = editor.project.layers[0].mesh.faces, old = pixels(editor.project)
        let copy = try #require(editor.inOneStep { editor.duplicateObjects([first]) }.first)
        editor.inOneStep { editor.change { project in project.updateObject(copy) { $0.transform(by: simd_float4x4(translation: SIMD3(9, 0, 0)) * simd_float4x4(scale: SIMD3(repeating: 3))) } } }
        #expect(editor.project.allLayers.allSatisfy { $0.mesh.faces == faces } && pixels(editor.project) == old && editor.project.objects.allSatisfy { $0.link != nil })
        // The next one is already larger when it comes.
        editor.inOneStep {
            editor.change { project in
                let third = project.addLinkedCopy(of: copy, named: "Third")!
                project.updateObject(third) { $0.transform(by: simd_float4x4(scale: SIMD3(repeating: 2))) }
            }
        }
        #expect(editor.project.allLayers.count == 3 && editor.project.allLayers.allSatisfy { $0.mesh.faces.map(\.uv) == faces.map(\.uv) } && pixels(editor.project) == old)
        editor.inOneStep { editor.change { $0.activeObjectID = copy } }
        editor.inOneStep { editor.changeMesh { $0.removeFaces([0]) } }
        let layers = editor.project.allLayers
        #expect(layers.allSatisfy { $0.mesh.faces.count == 5 && $0.mesh.faces.map(\.uv) == layers[0].mesh.faces.map(\.uv) })
        expectOrder(editor.project)
    }

    /// A texture stays for as long as a single face is on it, whatever the layers before that show.
    @Test func oneFaceKeepsItsTexture() throws {
        let editor = editor(Shapes.blocks([.zero]), unwraps: false)
        var other = SceneObject.empty(named: "Other")
        other.layers[0].mesh = Shapes.blocks([SIMD3(3, 0, 0)])
        editor.inOneStep { editor.change { $0.add(other) } }
        editor.inOneStep { editor.change { _ = $0.unwrap([other.layers[0].id: [3]], detail: 1, wholeLayers: false, named: "Door") } }
        editor.inOneStep { editor.change { $0.objects[0].layers[0].mesh.removeFaces([1]) } }
        #expect(editor.project.sheets.count == 2)
        editor.inOneStep { editor.change { $0.objects[1].layers[0].mesh.removeFaces([3]) } }
        #expect(editor.project.sheets.count == 1)
    }

    /// Faces of another layer come onto the texture of the one that takes them in.
    @Test(arguments: [true, false]) func mergingLayers(isIntoTexture: Bool) throws {
        let editor = editor(Shapes.blocks([.zero])), first = editor.project.layers[0].id
        var other = SceneObject.empty(named: "Other")
        other.layers[0].mesh = Shapes.blocks([SIMD3(3, 0, 0)])
        editor.inOneStep { editor.change { $0.add(other) } }
        let looks = editor.project.allLayers.map { layer in Unwrapped.look(layer.mesh.faces[2], of: editor.project, Dictionary(uniqueKeysWithValues: editor.project.sheets.map { ($0.id, $0.composite) })) }
        editor.inOneStep { editor.mergeLayers([first, other.layers[0].id], into: isIntoTexture ? first : other.layers[0].id) }
        let layer = try #require(editor.project.allLayers.first)
        #expect(editor.project.allLayers.count == 1 && layer.mesh.faces.count == 12 && layer.mesh.faces.count { $0.sheet == Shapes.sheet.id } == (isIntoTexture ? 0 : 6))
        let pictures = Dictionary(uniqueKeysWithValues: editor.project.sheets.map { ($0.id, $0.composite) }), all = layer.mesh.faces.map { Unwrapped.look($0, of: editor.project, pictures) }
        #expect(looks.allSatisfy(all.contains))
        expectOrder(editor.project)
    }

    /// Faces that become a layer of their own stay where they are on the texture, and so does everything that comes later.
    @Test func facesInANewLayer() throws {
        let editor = editor(Shapes.blocks([.zero, SIMD3(3, 0, 0)])), old = editor.project
        editor.modeling.selection = ModelSelection(faces: Set(6..<12))
        editor.inOneStep { editor.modeling.moveSelectionToNewLayer() }
        let layers = editor.project.allLayers
        #expect(layers.count == 2 && layers.allSatisfy { $0.texture == layers[0].texture && $0.texture != nil })
        #expect(pixels(editor.project) == pixels(old))
        expectOrder(editor.project)
    }

    // MARK: Files

    @Test func savedAndOpenedAgain() throws {
        let project = editor(Shapes.blocks([.zero]), detail: 4).project, saved = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(saved.sheets[1].unwrapping == Unwrapping(detail: 4) && saved.sheets[1].tileSize == 64 && saved.layers[0].texture == saved.sheets[1].id)
        #expect(saved.sheets[1].composite.pixels == project.sheets[1].composite.pixels && saved.layers[0].mesh.faces == project.layers[0].mesh.faces)
        // Nobody writes anything about it into projects without one.
        let text = String(decoding: try JSONEncoder().encode(editor(Shapes.blocks([.zero]), unwraps: false).project), as: UTF8.self)
        #expect(!text.contains("unwrapping") && !text.contains("texture"))
    }

    /// In a project with other pixels, everything has the right size again.
    @Test func intoAnotherProject() throws {
        let project = editor(Shapes.blocks([.zero]), detail: 2).project
        var other = Shapes.project(Shapes.blocks([.zero]))
        other.pixelsPerUnit = 32
        let start = other
        let objects = other.adoptObjects(of: project)
        for object in objects { other.add(object) }
        other.followTextures(since: start)
        let layer = try #require(other.allLayers.last), sheet = try #require(layer.texture.flatMap(other.sheet))
        #expect(layer.mesh.bounds!.max == SIMD3(repeating: 0.5) && other.tileLength(of: sheet) == 0.5 && sheet.composite.pixels == project.sheets[1].composite.pixels)
        #expect(layer.mesh.faces.map(\.uv) == project.layers[0].mesh.faces.map(\.uv))
    }

    // MARK: By chance

    /// The same work on tiles and on a texture always looks the same, and every step can be taken back. When points move by chance, pictures lean and
    /// get new pixels, so then only the order counts.
    @Test(arguments: [1, 2, 3, 4], [false, true]) func anythingAtAll(seed: UInt64, movesPoints: Bool) throws {
        var random = SeededRandom(seed: seed)
        let start = Shapes.blocks([.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)]), tiles = editor(start, unwraps: false), painted = editor(start, detail: seed % 2 == 0 ? 2 : 1)
        var names: Set<String> = [], leans = false
        for round in 0..<24 {
            let mesh = tiles.project.layers[0].mesh, kind = random.next() % (movesPoints ? 9 : 8)
            // Several sides grow one after the other, in any order, and where they meet that makes a difference.
            let count = [1, 2].contains(kind) ? 1 : 1 + random.next() % 3
            let chosen = Set((0..<count).map { _ in Unwrapped.key(mesh, Int(random.next() % UInt64(mesh.faces.count))) })
            let way = SIMD3<Float>((0..<3).map { _ in Float(Int(random.next() % 9) - 4) / 4 }), place = SIMD3<Float>((0..<3).map { _ in Float(random.next() % 6) - 2 })
            func work(_ editor: Editor) {
                let modeling = editor.modeling!, mesh = editor.project.layers[0].mesh
                modeling.elementKind = .face
                modeling.selection = ModelSelection(faces: Set(mesh.faces.indices.filter { chosen.contains(Unwrapped.key(mesh, $0)) }))
                switch kind {
                case 0: editor.inOneStep { editor.changeMesh { $0.append(Shapes.blocks([place])); $0.weld() } }; names.insert("add")
                case 1, 2: editor.inOneStep { modeling.extrude() }; names.insert("extrude")
                case 3: if mesh.faces.count > 12 { editor.inOneStep { modeling.deleteSelection() }; names.insert("delete") }
                case 4: editor.inOneStep { modeling.divideSelection() }; names.insert("divide")
                case 5: editor.inOneStep { modeling.duplicateSelection() }; names.insert("duplicate")
                case 6: editor.inOneStep { modeling.turnTexture() }; names.insert("turn")
                case 7: editor.inOneStep { modeling.mirrorTexture(vertically: round % 2 == 0) }; names.insert("mirror")
                default:
                    let points = mesh.vertices(of: modeling.selection.faces)
                    editor.beginChange()
                    for _ in 1...2 { editor.change { $0.layers[0].mesh.updateVertices(points) { $1.position += way / 2 } } }
                    editor.endChange()
                    editor.endMoment()
                    names.insert("move")
                }
            }
            work(tiles)
            work(painted)
            expectOrder(painted.project, "round \(round), kind \(kind)")
            let difference = try #require(Unwrapped.difference(tiles.project.layers[0].mesh, tiles.project.sheets, painted.project.layers[0].mesh, painted.project.sheets), "round \(round), kind \(kind)")
            // On a triangle, a turned picture leans as well.
            if kind == 6 { leans = true }
            if !movesPoints { #expect(difference < (leans ? 0.06 : 0.001), "\(difference) in round \(round), kind \(kind)") }
        }
        #expect(names.count > (movesPoints ? 5 : 4), "\(names)")
        // Back to the beginning, and then to the end again.
        let end = painted.project
        while painted.canUndo { painted.undoStep() }
        let first = painted.project
        #expect(first.sheets.count == 1 && first.layers[0].texture == nil)
        while painted.canRedo { painted.redo() }
        #expect(painted.project.layers[0].mesh.faces == end.layers[0].mesh.faces && zip(painted.project.sheets, end.sheets).allSatisfy { $0.composite.pixels == $1.composite.pixels })
    }
}
