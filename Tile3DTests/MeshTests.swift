import Foundation
import ImageIO
import simd
import Testing
import UIKit
@testable import Tile3D

struct MeshTests {
    private let sheet = UUID()
    private let unit: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)]

    private func block(at cell: SIMD3<Float>, in mesh: inout Mesh) {
        mesh.addBlock(at: cell, size: 1, uv: { _ in unit }, sheet: sheet)
    }

    @Test func blockIsClosedAndFacesOutward() {
        var mesh = Mesh()
        block(at: .zero, in: &mesh)
        #expect(mesh.faces.count == 6)
        #expect(mesh.vertices.count == 8)
        for face in mesh.faces.indices {
            #expect(dot(mesh.normal(of: face), mesh.center(of: face) - SIMD3(repeating: 0.5)) > 0)
        }
    }

    @Test func neighborsHideTheirSharedSide() {
        var mesh = Mesh()
        block(at: .zero, in: &mesh)
        block(at: SIMD3(1, 0, 0), in: &mesh)
        #expect(mesh.faces.count == 10)
        #expect(mesh.vertices.count == 12)
        #expect(mesh.uniqueEdges.count == 20)
        #expect(Set(mesh.uniqueEdges) == Set(mesh.faces.flatMap(\.edges)))
    }

    @Test func cornerColorsFollowTheirCorners() throws {
        var mesh = Mesh()
        let corners = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        mesh.setFace(corners, uv: unit, sheet: sheet)
        let red = RGBA(r: 200, g: 10, b: 20, a: 255)
        mesh.update(face: 0) { $0.setTint(red, at: 1) }
        mesh.flip([0])
        let flipped = mesh.faces[0]
        #expect((0..<4).filter { flipped.tint(at: $0) == red }.map { mesh.position(flipped[$0]) } == [corners[1]])

        let saved = try JSONDecoder().decode(Mesh.self, from: JSONEncoder().encode(mesh))
        #expect(saved.faces == mesh.faces)
        mesh.updateVertices([mesh.vertex(at: corners[0])!]) { $1.position = corners[3] }
        mesh.weld()
        #expect(mesh.faces[0].count == 3)
        #expect((0..<3).filter { mesh.faces[0].tint(at: $0) == red }.map { mesh.position(mesh.faces[0][$0]) } == [corners[1]])
    }

    @Test func placingATileTwiceReplacesIt() {
        var mesh = Mesh()
        let corners = [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)]
        mesh.setFace(corners, uv: unit, sheet: sheet)
        mesh.setFace(corners.reversed(), uv: unit, sheet: sheet)
        #expect(mesh.faces.count == 1)
        #expect(mesh.normal(of: 0).y < 0)
    }

    @Test func extrudingAFaceBuildsOutwardSides() {
        var mesh = Mesh()
        block(at: .zero, in: &mesh)
        let top = mesh.faces.indices.first { mesh.normal(of: $0).y > 0.9 }!
        mesh.extrude([top], by: .up)
        #expect(mesh.faces.count == 10)
        #expect(mesh.bounds?.max.y == 2)
        for face in mesh.faces.indices {
            #expect(dot(mesh.normal(of: face), mesh.center(of: face) - SIMD3(0.5, 1, 0.5)) > 0)
        }
    }

    @Test func extrudingAnEdgeContinuesTheSurface() {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)], uv: unit, sheet: sheet)
        let right = Edge(mesh.vertex(at: SIMD3(1, 0, 1))!, mesh.vertex(at: SIMD3(1, 0, 0))!)
        let result = mesh.extrude([right], by: nil)
        #expect(mesh.faces.count == 2)
        #expect(result.count == 1)
        #expect(mesh.bounds?.max.x == 2)
        #expect(mesh.normal(of: 1).y > 0.99)
    }

    @Test func weldingTurnsACollapsedQuadIntoATriangle() {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: unit, sheet: sheet)
        let corner = mesh.vertex(at: SIMD3(0, 1, 0))!
        mesh.setPosition(SIMD3(1, 1, 0), of: corner)
        mesh.weld()
        #expect(mesh.faces.count == 1)
        #expect(mesh.faces[0].count == 3)
        #expect(mesh.vertices.count == 3)
    }

    @Test func textureReadsUprightOnEverySide() {
        var mesh = Mesh()
        block(at: .zero, in: &mesh)
        for face in mesh.faces.indices {
            mesh.setTexture(of: face, sheet: sheet) { SIMD2($0.x * 16, 16 - $0.y * 16) }
            guard abs(mesh.normal(of: face).y) < 0.5 else { continue }
            for corner in 0..<4 {
                let height = mesh.position(mesh.faces[face][corner]).y
                #expect(abs(mesh.faces[face].uv(at: corner).y - (1 - height) * 16) < 0.01)
            }
        }
    }

    @Test func brushTurnsClockwise() {
        var brush = TileBrush()
        brush.turn()
        // The top left of the tile now shows at the top right.
        #expect(brush.pixel(cell: .zero, at: SIMD2(1, 1), tileSize: 16) == SIMD2(0, 0))
        brush.flipHorizontally()
        let before = brush.pixel(cell: .zero, at: SIMD2(0, 1), tileSize: 16)
        brush.turn()
        #expect(brush.pixel(cell: .zero, at: SIMD2(1, 1), tileSize: 16) == before)
    }
}

struct ImageTests {
    @Test func pngKeepsEveryColorExactly() throws {
        var image = PixelImage(width: 37, height: 21)
        image.edit { pixels in
            for index in pixels.indices {
                pixels[index] = RGBA(r: UInt8(index * 7 % 256), g: UInt8(index * 13 % 256), b: UInt8(index * 29 % 256), a: UInt8(index % 256))
            }
        }
        #expect(PNG.decode(image.pngData)?.pixels == image.pixels)
    }

    @Test func systemDecoderReadsOurFiles() throws {
        var image = PixelImage(width: 5, height: 3, fill: .white)
        image[2, 1] = RGBA(r: 200, g: 30, b: 90, a: 255)
        let source = try #require(CGImageSourceCreateWithData(image.pngData as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(PixelImage(decoded).pixels == image.pixels)
    }
}

struct ProjectTests {
    @Test func savingAndOpeningKeepsEverything() throws {
        var project = Project.starter()
        let sheet = project.sheets[0]
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet.id)
        project.sheets[0].layers[0].image[3, 4] = RGBA(r: 12, g: 200, b: 7, a: 90)
        let bone = project.skeleton.add(parent: nil, head: .zero, tail: .up)
        project.layers[0].mesh.updateVertices([0]) { $1.setWeight(1, of: bone) }
        var clip = Clip(name: "Walk")
        clip.updateTrack(.bone(bone)) { $0.setKey(Keyframe(frame: 4, pose: Pose(translation: .up))) }
        project.clips = [clip]

        let opened = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(opened.layers[0].mesh.vertices == project.layers[0].mesh.vertices)
        #expect(opened.layers[0].mesh.faces == project.layers[0].mesh.faces)
        #expect(opened.sheets[0].layers[0].image.pixels == project.sheets[0].layers[0].image.pixels)
        #expect(opened.skeleton == project.skeleton)
        #expect(opened.clips[0].pose(of: .bone(bone), at: 4).translation == .up)
    }

    @Test func objectsBringTheirSheetsOnlyOnce() {
        var project = BuiltInTemplate.blocks.project
        #expect(project.sheets.map(\.name) == ["Stone", "Sand", "Marble", "Rock"])
        #expect(project.pixelsPerUnit == 18)
        let known = project.sheets[1]
        var copy = known
        copy.id = UUID()
        let new = Sheet(name: "New", width: 32, height: 32, tileSize: 16)
        let map = project.adopt([copy, new])
        #expect(project.sheets.count == 5)
        #expect(map[copy.id] == known.id)
        #expect(map[new.id] == project.sheets[4].id)
    }

    @Test @MainActor func picturesHaveTransparentCorners() throws {
        var project = Project.starter()
        let sheet = project.sheets[0]
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet.id)
        let picture = try #require(Renderer.thumbnail(of: project, size: 256))
        #expect(picture[0, 0] == .clear)
        #expect(picture[128, 128].a == 255)
        #expect(picture[128, 128].b > picture[128, 128].r)
    }

    @Test @MainActor func cutOutPicturesMatchTheView() throws {
        var project = Project.starter()
        let sheet = project.sheets[0]
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 32), SIMD2(32, 32), SIMD2(32, 0), .zero] }, sheet: sheet.id)
        var camera = OrbitCamera()
        camera.frame(project.bounds!)
        var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
        let whole = try #require(Renderer.pictures?.picture(of: frame, width: 800, height: 600))
        frame.window = SceneWindow(area: CGRect(x: 250, y: 100, width: 400, height: 300), in: CGSize(width: 800, height: 600))
        let part = try #require(Renderer.pictures?.picture(of: frame, width: 400, height: 300))
        let expected = whole.cropped(to: PixelRect(x: 250, y: 100, width: 400, height: 300))
        let different = zip(part.pixels, expected.pixels).filter { abs(Int($0.r) - Int($1.r)) > 8 || abs(Int($0.a) - Int($1.a)) > 8 }.count
        #expect(part.pixels.contains { $0.a == 255 })
        #expect(different < 400)
    }

    @Test func swappingSheetsKeepsTileNumbers() {
        var project = Project.starter()
        let old = project.sheets[0]
        let new = Sheet(name: "Large", width: 256, height: 256, tileSize: 32)
        project.sheets.append(new)
        project.layers[0].mesh.setFace(
            [.zero, .right, .right + .up, .up], uv: [SIMD2(16, 32), SIMD2(32, 32), SIMD2(32, 16), SIMD2(16, 16)], sheet: old.id)
        project.swapSheet(old.id, for: new.id, inLayers: [project.layers[0].id])
        let face = project.layers[0].mesh.faces[0]
        #expect(face.sheet == new.id)
        #expect(face.uvBounds.min == SIMD2(32, 32))
        #expect(face.uvBounds.max == SIMD2(64, 64))
    }

    @Test func weightsStayNormalized() {
        var vertex = Vertex(position: .zero)
        vertex.setWeight(0.5, of: 1)
        #expect(vertex.weight(of: 1) == 1)
        vertex.setWeight(0.25, of: 2)
        #expect(abs(vertex.weight(of: 1) - 0.75) < 1e-5)
        vertex.removeBone(1)
        #expect(vertex.weight(of: 2) == 1)
    }
}
