import Foundation
import simd
import Testing
@testable import Tile3D

/// Textures of unwrapped faces in files for engines, and on their way back.
@MainActor struct UnwrapFileTests {
    /// The picture in the file is the texture. Beside the pieces, colors go on, so that no engine finds anything else there.
    @Test func filesHaveTheWholeTexture() throws {
        var (project, sheet) = try UnwrapTests.unwrapped(UnwrapTests.project(UnwrapTests.solid(.cone, SIMD3(2, 2, 2))))
        let hole = PixelRect(x: Int(UnwrapTests.place(project.layers[0].mesh, -.up).center.x), y: Int(UnwrapTests.place(project.layers[0].mesh, -.up).center.y), width: 2, height: 2)
        project.sheets[1].layers[0].image.clear(hole)
        sheet = project.sheets[1]
        let scene = try ExportScene(project, options: ExportOptions(), rotation: .quaternion), picture = try #require(scene.images.first), shown = project.shownPixels(of: sheet)
        #expect(scene.images.count == 1 && picture.image.width == sheet.width && picture.image.height == sheet.height && picture.note?.detail == 1)
        for index in shown.indices {
            let x = index % sheet.width, y = index / sheet.width, color = picture.image[x, y], own = sheet.composite[x, y]
            if hole.contains(x, y) { #expect(color.a == 0) } else if shown[index] { #expect(color == own) } else { #expect(color.a == 254 || color.a == 0 && hole.expanded(by: 40).contains(x, y)) }
        }
        #expect(scene.materials.count == 1 && scene.materials[0].alpha == .mask)
        // Nothing has moved but by a tiny part of a pixel at the edges.
        let faces = try #require(scene.parts.compactMap(\.mesh).first?.faces), old = project.layers[0].mesh.faces
        #expect(faces.count == old.count && zip(faces, old).allSatisfy { a, b in (0..<a.count).allSatisfy { simd_distance(a.uv(at: $0), b.uv(at: $0)) < 0.03 } })
    }

    /// A file of this app brings back what somebody has worked on, as fine as it was.
    @Test(arguments: ImportRoundTripTests.Format.allCases, [1, 4]) func texturesComeBack(format: ImportRoundTripTests.Format, detail: Int) async throws {
        let (project, sheet) = try UnwrapTests.unwrapped(UnwrapTests.project(UnwrapTests.solid(.roof, SIMD3(3, 2, 2))), detail: detail)
        let back = try await Importing.read(format.write(project), format.fileName), texture = try #require(back.sheets.first)
        #expect(back.sheets.count == 1 && texture.unwrapping == Unwrapping(detail: detail) && texture.tileSize == sheet.tileSize && back.pixelsPerUnit == 16)
        #expect(texture.composite.pixels == sheet.composite.pixels && back.allLayers.count == 1 && back.allLayers[0].texture == texture.id)
        let size = back.allLayers[0].mesh.bounds.map { $0.max - $0.min }, old = project.layers[0].mesh.bounds.map { $0.max - $0.min }
        let (now, before) = try (#require(size), #require(old))
        #expect(simd_distance(now, before) < 1e-3)
        // A stroke there only changes one face again.
        #expect(Unwrapped.shared(in: back, on: texture.id) == 0)
    }

    /// Drawn like an engine does it, with smooth colors and from any distance, no other color ever shows at an edge.
    @Test func enginesFindNothingElse() throws {
        let plain = UnwrapTests.plain
        var (project, sheet) = try UnwrapTests.unwrapped(UnwrapTests.project(UnwrapTests.solid(.dome, SIMD3(3, 2, 3), detail: 10, plain), [plain]))
        project.sheets[1].layers[0].image.edit { out in for index in out.indices where out[index].a > 0 { out[index] = RGBA(r: 230, g: 230, b: 230, a: 255) } }
        sheet = project.sheets[1]
        #expect(sheet.composite.pixels.contains { $0.a == 0 })
        let model = try EngineModel(GLBExporter.data(for: project, name: "Dome", options: ExportOptions(isUnlit: true)))
        for closer in [1, 0.3, 0.1] as [Float] {
            for filter in EngineFilter.allCases {
                let image = model.draw(Look.camera(project, closer: closer), width: 300, height: 220, filter: filter)
                let colors = zip(image.colors, image.triangles).filter { $0.1 >= 0 }.map { $0.0.x }
                #expect(!colors.isEmpty && colors.allSatisfy { abs($0 - colors[0]) < 0.01 }, "\(filter) \(closer): \(colors.min() ?? 0) to \(colors.max() ?? 0)")
            }
        }
    }
}
