import Foundation
import simd
import Testing
@testable import Tile3D

/// Things that people build out of tiles with clear pixels.
enum LeafySample: String, CaseIterable, CustomStringConvertible {
    case tree, fence, fern

    @MainActor var project: Project {
        var project = Project.tileSet(), mesh = Mesh()
        let sheet = project.sheets[0].id
        func tile(_ tile: SpriteTile) -> [SIMD2<Float>] { Look.tile(tile.area.x, tile.area.y) }
        switch self {
        case .tree:
            mesh.addBlocks(at: SIMD3(1, 0, 1), count: SIMD3(1, 2, 1), size: 1, uv: { _, _ in Look.tile(5, 1) }, sheet: sheet)
            mesh.addBlocks(at: SIMD3(0, 2, 0), count: SIMD3(3, 2, 3), size: 1, uv: { _, _ in tile(.leaves) }, sheet: sheet)
        case .fence:
            for x in 0..<4 { mesh.setFace([SIMD3(Float(x), 0, 0), SIMD3(Float(x + 1), 0, 0), SIMD3(Float(x + 1), 1, 0), SIMD3(Float(x), 1, 0)], uv: tile(.fence), sheet: sheet) }
        case .fern:
            mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 0)], uv: tile(.fern), sheet: sheet)
            mesh.setFace([SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 0)], uv: tile(.fern), sheet: sheet)
        }
        project.layers[0].mesh = mesh
        return project
    }

    /// The same without its clear pixels.
    @MainActor var trimmed: Project {
        var project = project
        project.layers[0].mesh.trim(Set(project.layers[0].mesh.faces.indices), on: project.sheets)
        return project
    }

    var description: String { rawValue }
}

extension Mesh {
    /// How much of the surface shows clear pixels, in square units.
    func clearArea(on sheet: Sheet) -> Float {
        let image = sheet.composite
        return faces.indices.reduce(0) { sum, index in
            let shown = faces[index].pixelArea, clear = (shown.y..<shown.maxY).reduce(0) { count, y in count + (shown.x..<shown.maxX).count { image[$0, y].a == 0 } }
            let size = faces[index].triangles.reduce(Float(0)) { size, corners in
                let start = position(faces[index][corners.0])
                return size + simd_length(cross(position(faces[index][corners.1]) - start, position(faces[index][corners.2]) - start)) / 2
            }
            return sum + size * Float(clear) / Float(shown.width * shown.height)
        }
    }
}

/// Tiles without their clear pixels, in the model and in files.
@MainActor struct TrimmingTests {
    /// How many pixels of two pictures look different, as a share of all pixels that show something.
    private static func difference(_ first: PixelImage, _ second: PixelImage) -> Double {
        var different = 0, shown = 0
        for (a, b) in zip(first.pixels, second.pixels) where a.a > 0 || b.a > 0 {
            shown += 1
            let gap = simd_abs(SIMD4<Int32>(Int32(a.r), Int32(a.g), Int32(a.b), Int32(a.a)) &- SIMD4(Int32(b.r), Int32(b.g), Int32(b.b), Int32(b.a)))
            if gap.max() > 80 { different += 1 }
        }
        return Double(different) / Double(max(shown, 1))
    }

    /// From all sides, up close and from far away. Only pixels right at an edge may be a little softer or harder.
    @Test(arguments: LeafySample.allCases) func theyLookTheSame(sample: LeafySample) throws {
        let whole = sample.project, trimmed = sample.trimmed, renderer = try #require(Renderer.pictures)
        #expect(trimmed.layers[0].mesh.faces.count > whole.layers[0].mesh.faces.count)
        for (yaw, pitch) in [(Float(0), Float(0.1)), (0.7, 0.4), (2.6, 0.3)] {
            for closer in [Float(1), 0.12] {
                let camera = Look.camera(whole, yaw: yaw, pitch: pitch, closer: closer)
                func picture(_ project: Project) throws -> PixelImage { try #require(renderer.picture(of: Look.frame(project, camera), width: 400, height: 400)) }
                let difference = Self.difference(try picture(whole), try picture(trimmed))
                print("TRIM look of \(sample) at \(yaw), \(closer): \(difference)")
                #expect(difference < 0.03, "\(sample) \(yaw) \(closer)")
            }
        }
    }

    /// No clear pixel is left, and nothing that touches is torn apart.
    @Test(arguments: LeafySample.allCases) func nothingClearIsLeft(sample: LeafySample) {
        let sheet = Sheet.tileSet, whole = sample.project.layers[0].mesh, trimmed = sample.trimmed.layers[0].mesh, area = whole.clearArea(on: sheet)
        print("TRIM \(sample): \(whole.triangleCount) triangles become \(trimmed.triangleCount), \(area) square tiles of see-through surface become \(trimmed.clearArea(on: sheet))")
        #expect(area > 0.2 && trimmed.clearArea(on: sheet) == 0)
        #expect(trimmed.strayCorners == 0 && trimmed.isSound)
        #expect(trimmed.bounds!.max == whole.bounds!.max && trimmed.bounds!.min == whole.bounds!.min || sample != .tree)
    }

    /// Tiles beside a trimmed one get the same corners on the edge between them.
    @Test func neighborsStayConnected() {
        var mesh = LeafySample.tree.project.layers[0].mesh
        let some = Set(mesh.faces.indices.filter { $0 % 3 == 0 }), before = mesh.faces.count
        let made = mesh.trim(some, on: [.tileSet], following: [some.min()!])
        #expect(mesh.strayCorners == 0 && mesh.faces.count > before && !made.isEmpty)
        #expect(made.allSatisfy { mesh.normal(of: $0) == mesh.normal(of: made.min()!) })
        #expect(mesh.pieces.count <= 2 + some.count)
    }

    /// New corners get what lies between the old ones: the pull of bones, and shading.
    @Test func bonesAndShadingGoOn() {
        var mesh = Mesh()
        let area = SpriteTile.sign.area
        mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: Look.tile(area.x, area.y), sheet: Sheet.tileSet.id)
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            vertex.bones = SIMD4(3, 7, -1, -1)
            vertex.weights = SIMD4(1 - vertex.position.x, vertex.position.x, 0, 0)
        }
        mesh.updateFaces { _, face in for corner in 0..<4 { face.setTint(corner < 2 ? .black : .white, at: corner) } }
        mesh.trim([0], on: [.tileSet])
        #expect(mesh.faces.count > 10)
        for vertex in mesh.vertices {
            let share = (0..<4).reduce(Float(0)) { $0 + (vertex.bones[$1] == 7 ? vertex.weights[$1] : 0) }
            #expect(abs(share - vertex.position.x) < 0.01)
        }
        for face in mesh.faces { for corner in 0..<face.count { #expect(abs(Float(face.tint(at: corner).r) / 255 - mesh.position(face[corner]).y) < 0.02) } }
    }

    // MARK: Files

    private func file(_ project: Project, trims: Bool, isClean: Bool = true) throws -> EngineModel {
        try EngineModel(GLBExporter.data(for: project, name: "Test", options: ExportOptions(hasCleanEdges: isClean, trimsClearAreas: trims)))
    }

    /// The switch changes the file and nothing else. Engines get plain solid triangles then, which are the fastest there are.
    @Test(arguments: LeafySample.allCases) func filesCanLeaveClearAreasOut(sample: LeafySample) throws {
        let project = sample.project, camera = Look.camera(project)
        for isClean in [true, false] {
            let whole = try file(project, trims: false, isClean: isClean), trimmed = try file(project, trims: true, isClean: isClean)
            #expect(whole.triangles.count == project.layers[0].mesh.triangleCount && whole.materials.contains { $0.cutoff != nil })
            #expect(trimmed.triangles.count == sample.trimmed.layers[0].mesh.triangleCount && trimmed.materials.allSatisfy { $0.cutoff == nil })
            for filter in [EngineFilter(isSmooth: false, hasCopies: false), EngineFilter(isSmooth: true, hasCopies: true)] {
                let first = whole.draw(camera, width: 240, height: 240, filter: filter).picture, second = trimmed.draw(camera, width: 240, height: 240, filter: filter).picture
                let difference = Self.difference(first, second)
                print("TRIM file of \(sample), clean \(isClean), \(filter): \(difference)")
                #expect(difference < 0.04)
            }
        }
        #expect(ExportOptions().trimsClearAreas == false)
    }

    @Test func theSwitchIsRemembered() throws {
        let editor = Editor(document: ProjectDocument(project: LeafySample.fence.project)), export = editor.export!, kept = export.model
        defer { export.model = kept }
        export.model = export.destination.settings
        #expect(!export.trimsClearAreas && !export.model.options.trimsClearAreas)
        export.trimsClearAreas = true
        let read = try JSONDecoder().decode(ModelSettings.self, from: JSONEncoder().encode(export.model))
        #expect(read.options.trimsClearAreas && read == export.model)
        export.trimsClearAreas = false
        #expect(export.model == export.destination.settings)
    }

    /// Bones still pull at what was trimmed.
    @Test func rigsStayWhole() throws {
        var project = LeafySample.tree.project
        let bone = project.skeleton.add(parent: nil, head: SIMD3(1.5, 0, 1.5), tail: SIMD3(1.5, 4, 1.5))
        project.layers[0].mesh.updateVertices(project.layers[0].mesh.vertices.indices) { _, vertex in
            vertex.bones = SIMD4(Int32(bone), -1, -1, -1)
            vertex.weights = SIMD4(1, 0, 0, 0)
        }
        let data = try GLBExporter.data(for: project, name: "Tree", options: ExportOptions(trimsClearAreas: true)), model = try EngineModel(data)
        #expect(model.triangles.count == LeafySample.tree.trimmed.layers[0].mesh.triangleCount)
    }

    /// The menu asks for this whenever something else is selected.
    @Test func thousandsOfTilesAreNoReasonToWait() {
        var project = Project.tileSet()
        project.layers[0].mesh.addBlocks(at: .zero, count: SIMD3(58, 58, 58), size: 1, uv: { side, cell in Look.tile((cell.x + cell.y) % 8, side.axis) }, sheet: project.sheets[0].id)
        let editor = Editor(document: ProjectDocument(project: project)), modeling = editor.modeling!, clock = ContinuousClock()
        modeling.select(faces: Set(editor.activeLayer!.mesh.faces.indices))
        #expect(!modeling.canTrim)
        let asking = clock.measure { for _ in 0..<10 { _ = modeling.canTrim } } / 10, outlining = clock.measure { for _ in 0..<10 { _ = modeling.textureOutlines } } / 10
        print("TRIM asking \(modeling.selection.faces.count) tiles takes \(asking), and their outlines \(outlining)")
        #expect(asking < .milliseconds(60) && outlining < .milliseconds(60))
    }

    /// Large scenes have thousands of leaves.
    @Test func largeModelsTakeAMoment() {
        var mesh = Mesh()
        let area = SpriteTile.leaves.area
        mesh.addBlocks(at: .zero, count: SIMD3(58, 58, 58), size: 1, uv: { _, _ in Look.tile(area.x, area.y) }, sheet: Sheet.tileSet.id)
        let count = mesh.faces.count, start = ContinuousClock.now
        mesh.trim(Set(mesh.faces.indices), on: [.tileSet])
        let time = ContinuousClock.now - start
        print("TRIM \(count) tiles take \(time) and become \(mesh.triangleCount) triangles")
        #expect(count > 20_000 && time < .seconds(6))
    }
}
