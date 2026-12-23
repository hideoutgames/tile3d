import Foundation
import simd
import Testing
@testable import Tile3D

/// With Clip, a tile whose points move shows more or less of its picture, which stays as large as it was.
@MainActor struct ClippingTests {
    private static let sizes: (UUID) -> [UUID: Float] = { [$0: 16] }

    /// A tile on a wall that shows the tile at (16, 0) of a sheet, upright. It is one unit wide, which is 16 pixels.
    private func wall(_ corners: [SIMD3<Float>] = [.zero, .right, .right + .up, .up], uv: [SIMD2<Float>] = [SIMD2(16, 16), SIMD2(32, 16), SIMD2(32, 0), SIMD2(16, 0)]) -> (Mesh, UUID) {
        var mesh = Mesh()
        let sheet = UUID()
        mesh.setFace(corners, uv: uv, sheet: sheet)
        return (mesh, sheet)
    }

    private func moved(_ mesh: Mesh, _ sheet: UUID, _ points: Set<Int>, keepsShape: Bool = true, _ change: (SIMD3<Float>) -> SIMD3<Float>) -> Mesh {
        PointMove(mesh, points, keepsShape: keepsShape, mirror: nil, clipping: Self.sizes(sheet)).moved(change)
    }

    /// The picture at every corner, by the place of the corner.
    private func picture(_ mesh: Mesh, face: Int = 0) -> [String: SIMD2<Float>] {
        Dictionary(uniqueKeysWithValues: (0..<mesh.faces[face].count).map { corner in
            let place = mesh.position(mesh.faces[face][corner]), uv = mesh.faces[face].uv(at: corner)
            return ("\(Int((place.x * 100).rounded())) \(Int((place.y * 100).rounded())) \(Int((place.z * 100).rounded()))", (uv * 100).rounded(.toNearestOrAwayFromZero) / 100)
        })
    }

    @Test func smallerTilesShowLess() {
        let (mesh, sheet) = wall()
        // The upper edge goes down by a quarter.
        let top = Set(mesh.vertices.indices.filter { mesh.position($0).y == 1 })
        #expect(picture(moved(mesh, sheet, top) { $0 - .up * 0.25 }) == ["0 0 0": SIMD2(16, 16), "100 0 0": SIMD2(32, 16), "100 75 0": SIMD2(32, 4), "0 75 0": SIMD2(16, 4)])
        // Going back shows all of it again, and beyond the tile it stretches instead of showing the neighbor.
        let smaller = moved(mesh, sheet, top) { $0 - .up * 0.25 }
        #expect(picture(moved(smaller, sheet, top) { $0 + .up * 0.25 }) == picture(mesh))
        #expect(picture(moved(smaller, sheet, top) { $0 + .up * 2 }) == ["0 0 0": SIMD2(16, 16), "100 0 0": SIMD2(32, 16), "100 275 0": SIMD2(32, 0), "0 275 0": SIMD2(16, 0)])
        // One corner cuts a slope, and nothing else changes.
        let corner = Set(mesh.vertices.indices.filter { mesh.position($0) == .right + .up })
        #expect(picture(moved(mesh, sheet, corner) { $0 - SIMD3(0.5, 0.25, 0) })["50 75 0"] == SIMD2(24, 4))
        #expect(picture(moved(mesh, sheet, corner) { $0 - SIMD3(0.5, 0.25, 0) }).values.filter { [SIMD2(16, 16), SIMD2(32, 16), SIMD2(16, 0)].contains($0) }.count == 3)
        // Without Clip, the picture stays pinned to the corners.
        let stretched = PointMove(mesh, top, keepsShape: true, mirror: nil).moved { $0 - .up * 0.25 }
        #expect(stretched.faces[0].uv == mesh.faces[0].uv)
    }

    /// A wall that becomes a slope is as long as the slope, whichever way that goes.
    @Test func slopesKeepTheSizeOfThePicture() {
        let (mesh, sheet) = wall([.zero, .right * 1, .right + .up * 0.5, .up * 0.5], uv: [SIMD2(16, 16), SIMD2(32, 16), SIMD2(32, 8), SIMD2(16, 8)])
        let top = Set(mesh.vertices.indices.filter { mesh.position($0).y == 0.5 })
        // The upper edge moves back, so the tile is 0.625 long instead of 0.5.
        let slope = moved(mesh, sheet, top) { $0 + SIMD3(0, 0, -0.375) }
        #expect(picture(slope) == ["0 0 0": SIMD2(16, 16), "100 0 0": SIMD2(32, 16), "100 50 -38": SIMD2(32, 6), "0 50 -38": SIMD2(16, 6)])
    }

    @Test func tilesThatMoveAsAWholeKeepTheirPicture() {
        let (mesh, sheet) = wall(), all = Set(mesh.vertices.indices)
        #expect(moved(mesh, sheet, all) { $0 + SIMD3(1, 2, 3) }.faces[0].uv == mesh.faces[0].uv)
        let turn = simd_quatf(angle: 0.7, axis: .forward), tilt = simd_quatf(angle: 1.1, axis: simd_normalize(SIMD3(1, 2, 0)))
        // Around a corner that stays where it is, the middle, and a place far away.
        for rotation in [turn, tilt] {
            for pivot in [SIMD3<Float>.zero, SIMD3(0.5, 0.5, 0), SIMD3(-3, 2, 5)] {
                let next = moved(mesh, sheet, all) { rotation.act($0 - pivot) + pivot }
                #expect(next.faces[0].uv == mesh.faces[0].uv)
            }
        }
        // Turned and made twice as small in one go.
        let both = moved(mesh, sheet, all, keepsShape: false) { turn.act($0 - SIMD3(0.5, 0.5, 0)) * 0.5 }
        #expect(zip(both.faces[0].uv.indices, [SIMD2<Float>(20, 12), SIMD2(28, 12), SIMD2(28, 4), SIMD2(20, 4)]).allSatisfy { simd_distance(both.faces[0].uv(at: $0), $1) < 0.01 })
        // Half as large around its middle, it shows the middle of the picture.
        let small = moved(mesh, sheet, all, keepsShape: false) { ($0 - SIMD3(0.5, 0.5, 0)) * 0.5 + SIMD3(0.5, 0.5, 0) }
        #expect(picture(small) == ["25 25 0": SIMD2(20, 12), "75 25 0": SIMD2(28, 12), "75 75 0": SIMD2(28, 4), "25 75 0": SIMD2(20, 4)])
    }

    /// Mirrored and turned pictures, several tiles of a sheet on one, and triangles.
    @Test func everyKindOfPictureIsCut() {
        let top = SIMD2<Float>(0, 0)
        for uv in [[SIMD2<Float>(32, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(32, 0)], [SIMD2(16, 0), SIMD2(16, 16), SIMD2(32, 16), SIMD2(32, 0)], [SIMD2(0, 32), SIMD2(32, 32), SIMD2(32, 0), top]] {
            let (mesh, sheet) = wall(uv: uv), right = Set(mesh.vertices.indices.filter { mesh.position($0).x == 1 })
            let next = moved(mesh, sheet, right) { $0 - .right * 0.5 }
            for corner in 0..<4 {
                let place = mesh.position(mesh.faces[0][corner]), old = uv[corner], neighbor = uv[(0..<4).first { mesh.position(mesh.faces[0][$0]) == SIMD3(0, place.y, 0) }!]
                #expect(simd_distance(next.faces[0].uv(at: corner), place.x == 1 ? (old + neighbor) / 2 : old) < 0.01)
            }
        }
        var triangle = Mesh()
        let sheet = UUID()
        triangle.setFace([.zero, .right, .up], uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(0, 0)], sheet: sheet)
        let tip = Set(triangle.vertices.indices.filter { triangle.position($0) == .up })
        #expect(picture(moved(triangle, sheet, tip) { $0 - .up * 0.5 })["0 50 0"] == SIMD2(0, 8))
    }

    @Test func theEditorFollowsTheSetting() {
        let editor = Editor(document: ProjectDocument(project: .starter())), modeling = editor.modeling!, settings = CanvasSettings.shared
        defer { settings.clipsTexture = false }
        editor.inOneStep { editor.changeMesh { $0.setFace([.zero, .right, .right + .up, .up], uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)], sheet: editor.activeSheet!.id) } }
        func lower(_ clips: Bool) -> Mesh {
            settings.clipsTexture = clips
            modeling.tool = .select
            modeling.elementKind = .point
            modeling.selection = ModelSelection(points: Set(editor.activeLayer!.mesh.vertices.indices.filter { editor.activeLayer!.mesh.position($0).y == 1 }))
            editor.inOneStep { modeling.moveSelection { $0 - .up * 0.5 } }
            defer { editor.undo() }
            return editor.activeLayer!.mesh
        }
        #expect(lower(false).faces[0].uvBounds.min == SIMD2(0, 0))
        #expect(lower(true).faces[0].uvBounds.min == SIMD2(0, 8))
        #expect(editor.activeLayer?.mesh.faces[0].uvBounds.min == SIMD2(0, 0))
    }
}
