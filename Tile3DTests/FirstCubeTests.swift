import Foundation
import Testing
import simd
@testable import Tile3D

/// The cube that every new project begins with.
@MainActor struct FirstCubeTests {
    private static let photo = SheetPicture(name: "Grass", image: ImageSample.checks(64), grid: TileGrid(tileSize: 16))

    private enum ImageSample {
        /// Two colors, painted from edge to edge.
        static func checks(_ size: Int) -> PixelImage {
            var image = PixelImage(width: size, height: size, fill: RGBA(r: 90, g: 170, b: 80, a: 255))
            image.edit { pixels in for index in pixels.indices where (index / 5 + index / size / 5) % 2 == 0 { pixels[index] = RGBA(r: 120, g: 200, b: 90, a: 255) } }
            return image
        }
    }

    @Test(arguments: [0, 1, 2]) func itStandsInTheMiddle(kind: Int) throws {
        let project = try #require(kind == 2 ? Self.photo.start().project : [Starter.empty, .stone][kind].project), mesh = project.layers[0].mesh
        #expect(project.objects.count == 1 && project.layers.count == 1 && project.sheets.count == 1)
        #expect(project.objects[0].name == "Object 1" && project.layers[0].name == "Layer 1" && project.objects[0].origin == .zero)
        #expect(mesh.bounds?.min == SIMD3(-1, 0, -1) && mesh.bounds?.max == SIMD3(1, 2, 1))
        // Four tiles on each of its sides, and nothing is open.
        #expect(mesh.faces.count == 24 && mesh.vertices.count == 26 && mesh.pieces.count == 1)
        var edges: [Edge: Int] = [:]
        for face in mesh.faces { for index in 0..<4 { edges[Edge(face[index], face[(index + 1) % 4]), default: 0] += 1 } }
        #expect(edges.count == 48 && edges.values.allSatisfy { $0 == 2 })
        for index in mesh.faces.indices { #expect(dot(mesh.normal(of: index), mesh.center(of: index) - SIMD3(0, 1, 0)) > 0) }
        // All of them show the same whole tile.
        let tile = project.sheets[0].tileSize
        #expect(Set(mesh.faces.map(\.uvBounds.min)).count == 1 && mesh.faces.allSatisfy { $0.uvBounds.max - $0.uvBounds.min == SIMD2(repeating: Float(tile)) })
        #expect(project.firstCubeTile == (kind == 1 ? PixelPoint(x: 0, y: 2) : PixelPoint(x: 0, y: 0)))
        // It is what the project begins with, and no step that could be taken back.
        let editor = Editor(document: ProjectDocument(project: project))
        #expect(!editor.canUndo && editor.camera.target == SIMD3(0, 1, 0))
        // It takes up less than half of the view, and there is floor on all sides.
        #expect((4...6).contains(editor.camera.visibleLength / 2 * 1.3))
    }

    @Test func aPictureOrNothingHasNoCube() {
        #expect(Starter.image.project == nil)
        #expect(Project.starter().firstCubeTile == nil && Project.starter().isSceneEmpty)
    }

    @Test func itTakesATileThatShowsSomething() {
        func sheet(_ tiles: [RGBA], hole: Int = 0) -> Sheet {
            var image = PixelImage(width: tiles.count * 8, height: 8)
            for (index, color) in tiles.enumerated() { image.recolor(PixelMask(PixelRect(x: index * 8, y: hole, width: 8, height: 8 - hole))) { _, _, _ in color } }
            return Sheet(name: "", image: image, tileSize: 8)
        }
        let red = RGBA(r: 200, g: 60, b: 50, a: 255), black = RGBA(r: 0, g: 0, b: 0, a: 255), night = RGBA(r: 20, g: 24, b: 50, a: 255), glass = RGBA(r: 200, g: 220, b: 255, a: 90)
        #expect(sheet([.clear, glass, black, night, red, .white]).tileForCube.x == 4)
        // Without a good one, it takes the best that there is.
        #expect(sheet([.clear, black, night]).tileForCube.x == 2 && sheet([glass, .clear]).tileForCube.x == 0)
        #expect(sheet([.clear, .clear]).tileForCube == PixelPoint(x: 0, y: 0))
        #expect(sheet([.clear, black, red], hole: 4).tileForCube.x == 2)
    }

    /// A palette for a new project takes the place of the plain colors, and the cube shows it at once.
    @Test func newColorsReachTheCube() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), next = BuiltInPalette.all.filter { $0.id != BuiltInPalette.standard.id }
        for palette in next.prefix(3) {
            editor.use(palette)
            #expect(editor.project.sheets.count == 1 && editor.project.palette == palette.colors)
            #expect(editor.project.usedSheets == [editor.project.sheets[0].id] && editor.project.firstCubeTile == editor.project.sheets[0].tileForCube)
        }
        // From the first change on, the cube is somebody's work and keeps its colors.
        let sheet = editor.project.sheets[0]
        editor.change { $0.layers[0].mesh.updateVertices(0..<1) { $1.position.y -= 1 } }
        #expect(editor.project.firstCubeTile == nil)
        editor.use(next[4])
        #expect(editor.project.sheets.count == 2 && editor.project.usedSheets == [sheet.id])
    }

    /// Painting the whole cube is a change as well.
    @Test func aPaintedCubeKeepsItsColor() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), sheet = editor.project.sheets[0]
        editor.change { project in project.layers[0].mesh.edit { _, faces in for index in faces.indices { faces[index].uv += SIMD8(repeating: 0).replacing(with: 16, where: SIMD8<Int32>(1, 0, 1, 0, 1, 0, 1, 0) .== 1) } } }
        #expect(editor.project.firstCubeTile == PixelPoint(x: 1, y: 0))
        editor.use(BuiltInPalette.all.first { $0.id != BuiltInPalette.standard.id }!)
        #expect(editor.project.sheets.count == 2 && editor.project.usedSheets == [sheet.id])
    }

    /// Nothing that people can see goes away by itself, so what they place stands beside the cube.
    @Test(.timeLimit(.minutes(1))) func modelsStandBesideIt() async throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), steps = editor.changeCount
        let (file, folder) = try ZipMaker.write([.init(name: "Crate.glb", data: ImportSample.glbCrate().glb)])
        editor.place([file], in: folder)
        while editor.changeCount == steps { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(editor.project.objects.map(\.name) == ["Object 1", "Crate"] && editor.modeling.selection.objects == [editor.project.objects[1].id])
        let bounds = try editor.project.objects.map { try #require($0.bounds) }
        #expect((simd_min(bounds[0].max, bounds[1].max) - simd_max(bounds[0].min, bounds[1].min)).min() < 0.01)
        // The first model from elsewhere is what people want to work on.
        #expect(editor.project.sheets(ofLayers: editor.project.layerIDs(ofObjects: [editor.project.objects[1].id])) == [try #require(editor.activeSheet).id])
    }
}
