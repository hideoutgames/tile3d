import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// What the app says before an export, and above all when it says nothing.
@MainActor struct ExportCheckTests {
    private static let sheet = Sheet(name: "Tiles", image: PixelImage(width: 32, height: 16, pixels: (0..<512).map { (index: Int) -> RGBA in
        // The second tile has a hole in its middle.
        let x = index % 32, y = index / 32, isClear = (20..<28).contains(x) && (4..<12).contains(y)
        return isClear ? .clear : RGBA(r: UInt8(x * 7), g: UInt8(y * 15), b: 90, a: 255)
    }), tileSize: 16)

    /// Blocks of one unit, and only their outer sides.
    private static func blocks(_ size: SIMD3<Int>, at place: SIMD3<Float> = .zero) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet.id)
        return mesh
    }

    /// A flat piece of ground.
    private static func floor(_ width: Int, _ depth: Int, y: Float = 0) -> Mesh {
        var builder = MeshBuilder()
        for x in 0..<width { for z in 0..<depth {
            let corners = [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)].map { $0 + SIMD3(Float(x), y, Float(z)) }
            _ = builder.add(corners, uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero], sheet: sheet.id)
        } }
        return builder.mesh
    }

    private static func face(_ mesh: Mesh, _ way: SIMD3<Float>, near place: SIMD3<Float>) -> Int {
        mesh.faces.indices.filter { dot(mesh.normal(of: $0), way) > 0.9 }.min { simd_distance(mesh.center(of: $0), place) < simd_distance(mesh.center(of: $1), place) }!
    }

    private static func without(_ mesh: Mesh, _ faces: Set<Int>) -> Mesh {
        var mesh = mesh
        mesh.removeFaces(faces)
        return mesh
    }

    private static func project(_ meshes: Mesh...) -> Project {
        var project = Project(layers: meshes.enumerated().map { index, mesh in
            var layer = ModelLayer(name: "Layer \(index)")
            layer.mesh = mesh
            return layer
        }, sheets: [sheet], palette: [])
        project.pixelsPerUnit = 16
        return project
    }

    private func found(_ project: Project, beside ignored: Set<String> = []) -> [Finding.Kind: Int] {
        Dictionary(uniqueKeysWithValues: project.findings(in: project.objects, beside: ignored).map { ($0.kind, $0.spots.count) })
    }
    private func found(_ mesh: Mesh) -> [Finding.Kind: Int] { found(Self.project(mesh)) }

    // MARK: Silence

    @Test func nothingIsWrongWithWhatPeopleBuild() {
        let box = Self.blocks(SIMD3(2, 2, 2)), tall = Self.blocks(SIMD3(1, 3, 1))
        #expect(found(box) == [:] && found(Self.floor(5, 4)) == [:] && found(Self.floor(1, 1)) == [:] && found(Self.floor(2, 1)) == [:])
        // Things on the ground are open below.
        #expect(found(Self.without(tall, [Self.face(tall, -.up, near: .zero)])) == [:])
        #expect(found(Self.without(box, Set(box.faces.indices.filter { box.normal(of: $0).y < -0.9 }))) == [:])
        // A room without a ceiling, and a door that is two tiles high.
        let house = Self.blocks(SIMD3(4, 3, 4)), roof = Set(house.faces.indices.filter { house.normal(of: $0).y > 0.9 })
        #expect(found(Self.without(house, roof)) == [:])
        #expect(found(Self.without(house, [Self.face(house, SIMD3(0, 0, 1), near: SIMD3(1.5, 0.5, 4)), Self.face(house, SIMD3(0, 0, 1), near: SIMD3(1.5, 1.5, 4))])) == [:])
    }

    /// Every shape of the app is fine the way it comes.
    @Test(arguments: SolidKind.allCases) func shapesAreFine(kind: SolidKind) {
        for size in [SIMD3<Float>(2, 2, 2), SIMD3(1, 1, 1), SIMD3(3, 1, 2)] {
            let detail = kind.detail.map { min(max(8, $0.lowerBound), $0.upperBound) } ?? 1
            let mesh = Solid(kind: kind, origin: .zero, size: size, detail: detail).mesh(brush: TileBrush(), sheet: Self.sheet, tileLength: 1)
            #expect(found(mesh) == [:], "\(kind) \(size)")
        }
    }

    /// Whole scenes that somebody has built, with more than a hundred openings that nobody can see. Three beams of the cottage are really hollow at
    /// an end that is in plain sight, which only came out here.
    @Test func realModelsAreFine() throws {
        var projects = [("Test Models", Project.testModels()), ("Humanoid", Humanoid.project()), ("Castle", Castle.project()), ("Waterside", Waterside.project())]
        for scene in StarterScene.allCases { projects.append((scene.rawValue, try #require(scene.open()))) }
        for (name, project) in projects { #expect(found(project) == (name == "cottage" ? [.missing: 3] : [:]), "\(name)") }
    }

    /// Where a part touches another one, it is often open on purpose.
    @Test func hiddenOpeningsAreFine() {
        let post = Self.blocks(SIMD3(1, 1, 1), at: SIMD3(2, 1, 1)), open = Self.without(post, [Self.face(post, SIMD3(-1, 0, 0), near: SIMD3(2, 1.5, 1.5))])
        #expect(found(open) == [.missing: 1])
        // Right against a wall, a little inside of it, and against a thin one that has only one side.
        for width in [2, 3] { #expect(found(Self.project(open, Self.blocks(SIMD3(width, 3, 3)))) == [:], "\(width)") }
        var sheet = Self.floor(3, 3)
        sheet.updateVertices(sheet.vertices.indices) { $1.position = SIMD3(2, $1.position.x, $1.position.z) }
        #expect(found(Self.project(open, sheet)) == [:])
        // Somewhere in a hollow body, however large that is.
        #expect(found(Self.project(open, Self.blocks(SIMD3(30, 30, 30), at: SIMD3(-15, -15, -15)))) == [:])
        // A wall farther away hides nothing.
        #expect(found(Self.project(open, Self.blocks(SIMD3(1, 3, 3), at: SIMD3(-8, 0, 0)))) == [.missing: 1])
    }

    @Test func levelsAndHiddenLayersAreLeftAlone() {
        let floor = Self.floor(3, 3), broken = Self.without(floor, [Self.face(floor, .up, near: SIMD3(1.5, 0, 1.5))])
        var project = Self.project(broken)
        #expect(found(project) == [.missing: 1])
        project.layers[0].isVisible = false
        #expect(found(project) == [:])
        project.layers[0].isVisible = true
        project.layers[0].collision = Collision()
        #expect(found(project)[.missing] == nil)
        project.layers[0].collision = nil
        project.layers[0].level = LevelMap()
        #expect(found(project)[.missing] == nil)
    }

    // MARK: Doubled

    @Test func coveredTilesAreFound() {
        let floor = Self.floor(3, 1)
        var mesh = floor
        // Pasted ones have points of their own.
        mesh.append(mesh.extracting([1]))
        #expect(mesh.vertices.count == 12 && found(mesh) == [.doubled: 1])
        var project = Self.project(mesh)
        project.fix(project.findings(in: project.objects)[0])
        #expect(project.layers[0].mesh.faces.count == 3 && found(project) == [:])

        // One that looks the other way is the back of a leaf.
        var leaf = floor
        var back = floor.extracting([1])
        back.flip([0])
        leaf.append(back)
        #expect(found(leaf) == [:])
        // Something shines through a window, so both of them are of use.
        var window = floor, glass = floor.extracting([1])
        glass.updateFaces { for corner in 0..<4 { $1.setUV($1.uv(at: corner) + SIMD2(16, 0), at: corner) } }
        window.append(glass)
        #expect(found(window) == [:])
        // The same window twice is one too many.
        window.append(glass)
        #expect(found(window) == [.doubled: 1])
        // Nothing can be seen below a tile without any hole.
        window.append(floor.extracting([1]))
        #expect(found(window) == [.doubled: 3])
    }

    // MARK: Missing

    @Test func missingTilesAreFoundAndFilled() throws {
        let floor = Self.floor(4, 4), box = Self.blocks(SIMD3(2, 2, 2)), cube = Self.blocks(SIMD3(1, 1, 1))
        let cases = [
            Self.without(floor, [Self.face(floor, .up, near: SIMD3(1.5, 0, 1.5))]),
            // At a corner of a box, two of the neighbors look elsewhere.
            Self.without(box, [Self.face(box, SIMD3(1, 0, 0), near: SIMD3(2, 1.5, 0.5))]),
            Self.without(box, [Self.face(box, SIMD3(1, 0, 0), near: SIMD3(2, 1.5, 0.5)), Self.face(box, SIMD3(-1, 0, 0), near: SIMD3(0, 0.5, 0.5))]),
            Self.without(cube, [Self.face(cube, .up, near: SIMD3(0.5, 1, 0.5))])
        ]
        for (mesh, (count, inside)) in zip(cases, [(1, SIMD3<Float>(2, -1, 2)), (1, SIMD3(1, 1, 1)), (2, SIMD3(1, 1, 1)), (1, SIMD3(0.5, 0.5, 0.5))]) {
            #expect(found(mesh) == [.missing: count])
            var project = Self.project(mesh)
            let findings = project.findings(in: project.objects)
            // The tiles beside a gap know its edges.
            for spot in findings[0].spots { #expect(spot.edges.count == 4 && spot.edges.allSatisfy { EdgeTable(mesh).uses(of: $0).count == 1 }) }
            // A doubled tile right beside it hides nothing.
            for face in mesh.faces.indices {
                var crowded = mesh
                crowded.append(mesh.extracting([face]))
                #expect(found(crowded) == [.missing: count, .doubled: 1])
            }
            project.fix(findings[0])
            let fixed = project.layers[0].mesh
            #expect(found(project) == [:] && fixed.faces.count == mesh.faces.count + count)
            // The new ones look outward and show a whole tile, like those beside them.
            for face in mesh.faces.count..<fixed.faces.count {
                #expect(fixed.faces[face].shownArea == 256 && dot(fixed.normal(of: face), fixed.center(of: face) - inside) > 0)
            }
        }
    }

    /// Parts that only touch each other are one surface for whoever looks at them.
    @Test func seamsAreNoGaps() {
        let left = Self.floor(3, 3), right = Self.blocks(SIMD3(2, 1, 1), at: SIMD3(0, 1, 0))
        var mesh = left
        for place in [SIMD3<Float>(3, 0, 0), SIMD3(0, 0, 3), SIMD3(3, 0, 3)] {
            var part = left
            part.updateVertices(part.vertices.indices) { $1.position += place }
            mesh.append(part)
        }
        mesh.append(right)
        #expect(found(mesh) == [:])
        #expect(found(Self.without(mesh, [Self.face(mesh, .up, near: SIMD3(2.5, 0, 2.5))])) == [.missing: 1])
    }

    @Test func largeModelsAreCheckedQuickly() {
        var mesh = Mesh()
        for z in 0..<20 { mesh.append(Self.blocks(SIMD3(40, 8, 1), at: SIMD3(0, 0, Float(z) * 2))) }
        mesh = Self.without(mesh, [Self.face(mesh, SIMD3(0, 0, 1), near: SIMD3(20.5, 4.5, 39))])
        let project = Self.project(mesh)
        var result: [Finding.Kind: Int] = [:]
        let time = ContinuousClock().measure { result = found(project) }
        #expect(result == [.missing: 1] && mesh.faces.count > 14_000 && time < .seconds(1), "\(time) for \(mesh.faces.count)")
    }

    // MARK: Panel

    @Test func thePanelShowsFixesAndForgets() async throws {
        var project = Self.project(Self.floor(4, 4))
        let gap = Self.face(project.layers[0].mesh, .up, near: SIMD3(1.5, 0, 1.5))
        project.layers[0].mesh.removeFaces([gap])
        project.layers[0].mesh.append(project.layers[0].mesh.extracting([0]))
        project.add(SceneObject(name: "Nothing", layers: [ModelLayer(name: "Layer")]))
        project.activeObjectID = project.objects[0].id
        let editor = Editor(document: ProjectDocument(project: project)), export = editor.export!
        editor.mode = .export
        await export.check()
        #expect(export.findings.list.map(\.kind) == [.doubled, .missing, .empty])
        #expect(export.findings.list.map { String(localized: $0.title) } == ["1 overlapping tile", "1 missing tile", "1 empty object"])

        // Each of them is one step.
        export.fix(export.findings.list[0])
        editor.endMoment()
        #expect(editor.project.objects[0].layers[0].mesh.faces.count == 15 && export.findings.list.map(\.kind) == [.missing, .empty])
        // The model is another one by now, so nothing happens before somebody has looked at it again.
        export.fix(export.findings.list[0])
        #expect(editor.project.objects[0].layers[0].mesh.faces.count == 15)
        await export.check()
        export.fix(try #require(export.findings.list.first { $0.kind == .empty }))
        editor.endMoment()
        #expect(editor.project.objects.map(\.name) != ["Nothing"] && editor.project.objects.count == 1)
        editor.undo()
        #expect(editor.project.objects.count == 2)

        // Whoever wants to see a gap gets its edges in hand.
        await export.check()
        export.show(try #require(export.findings.list.first { $0.kind == .missing }))
        #expect(editor.mode == .model && editor.modeling.elementKind == .edge && editor.modeling.selection.edges.count == 4 && editor.modeling.canFill)

        // What was ignored stays out of sight, also after the project was closed. Another gap is news.
        editor.mode = .export
        await export.check()
        export.ignore(try #require(export.findings.list.first { $0.kind == .missing }))
        await export.check()
        #expect(export.findings.list.map(\.kind) == [.empty])
        let tools = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), again = Editor(document: ProjectDocument(project: editor.project))
        again.toolMemory = tools
        again.mode = .export
        await again.export.check()
        #expect(again.export.findings.list.map(\.kind) == [.empty])
        again.change { $0.objects[0].layers[0].mesh.removeFaces([Self.face($0.objects[0].layers[0].mesh, .up, near: SIMD3(2.5, 0, 2.5))]) }
        again.endMoment()
        await again.export.check()
        #expect(again.export.findings.list.map(\.kind) == [.missing, .empty])
        // Pictures have nothing to do with it.
        again.export.kind = .picture
        await again.export.check()
        #expect(again.export.findings.list.isEmpty)
    }

    @Test func symbolsExist() {
        #expect(["exclamationmark.triangle.fill", "scope", "eye.slash", "square.on.square.dashed", "square.fill"].allSatisfy { UIImage(systemName: $0) != nil })
    }
}
