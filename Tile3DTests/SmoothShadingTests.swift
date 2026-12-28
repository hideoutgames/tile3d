import Foundation
import simd
import Testing
@testable import Tile3D

/// Tiles that go over into each other instead of having edges.
@MainActor struct SmoothShadingTests {
    /// Something round with one color. Its tiles are much smaller at both ends than in the middle.
    private static func egg(isSmooth: Bool = true, stretch: SIMD3<Float> = .one) -> Project {
        let sheet = Sheet(name: "", image: PixelImage(width: 16, height: 16, fill: RGBA(r: 200, g: 200, b: 200, a: 255)), tileSize: 16), rings = 8, sides = 12
        var project = Project(layers: [ModelLayer(name: "Egg")], sheets: [sheet], palette: [])
        func place(_ ring: Int, _ side: Int) -> SIMD3<Float> {
            let up = Float(ring) / Float(rings) * .pi, around = Float(side % sides) / Float(sides) * 2 * .pi
            return SIMD3(ring % rings == 0 ? 0 : sin(up) * sin(around), -cos(up), ring % rings == 0 ? 0 : sin(up) * cos(around)) * stretch
        }
        for ring in 0..<rings {
            for side in 0..<sides {
                let corners = [place(ring, side), place(ring, side + 1), place(ring + 1, side + 1), place(ring + 1, side)], points = ring == 0 ? Array(corners.dropFirst()) : ring == rings - 1 ? Array(corners.dropLast()) : corners
                project.layers[0].mesh.setFace(points, uv: Array(Look.tile(0, 0).prefix(points.count)), sheet: sheet.id)
            }
        }
        project.layers[0].mesh.updateFaces { $1.isSmooth = isSmooth }
        return project
    }

    private static func frame(_ project: Project) -> SceneFrame {
        var camera = OrbitCamera(yaw: 0.4, pitch: 0.2)
        camera.frame((SIMD3(repeating: -1.6), SIMD3(repeating: 1.6)), space: 1, closest: 0.2)
        return Look.frame(project, camera)
    }

    /// The largest step between two pixels beside each other in the middle of a picture, away from the outline.
    private static func step(_ frame: SceneFrame) throws -> Int {
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 500, height: 500))
        func value(_ x: Int, _ y: Int) -> Int { Int(picture[x, y].g) }
        return (200..<300).flatMap { y in (200..<300).map { x in max(abs(value(x, y) - value(x + 1, y)), abs(value(x, y) - value(x, y + 1))) } }.max()!
    }

    @Test func pointsOfABallLookAwayFromItsMiddle() {
        let mesh = Self.egg().layers[0].mesh, normals = mesh.smoothNormals
        #expect(mesh.isClosed && mesh.volume > 0 && normals.count == mesh.vertices.count)
        #expect(zip(mesh.vertices, normals).allSatisfy { simd_distance(simd_normalize($0.position), $1) < 1e-3 })
        #expect(Self.egg(isSmooth: false).layers[0].mesh.smoothNormals.isEmpty)
    }

    /// Neither the sun nor a lamp leaves an edge, also where a tile is turned away from them already.
    @Test func lightGoesOverWithoutEdges() throws {
        for isLamp in [false, true] {
            let steps = try [true, false].map { isSmooth in
                var frame = Self.frame(Self.egg(isSmooth: isSmooth))
                if isLamp { (frame.night, frame.lights) = (1, [RenderLight(name: "", place: SIMD3(2.5, 1.5, 1.5), cone: nil, color: .white, reach: 9)]) }
                return try Self.step(frame)
            }
            #expect(steps[0] * 4 <= steps[1] && steps[0] <= (isLamp ? 25 : 5), "\(isLamp) \(steps)")
        }
    }

    /// Something that a bone turns looks the same as when it has been turned itself.
    @Test(arguments: [false, true]) func bonesTurnTheLight(_ isRigid: Bool) throws {
        let turn = simd_quatf(angle: 1.1, axis: simd_normalize(SIMD3(0.3, 1, 0.2)))
        var posed = Self.egg(stretch: SIMD3(1.4, 0.8, 0.6)), turned = posed
        let bone = posed.skeleton.add(name: "Bone", parent: nil, head: .zero, tail: .up)
        if isRigid { posed.layers[0].mesh.updateFaces { $1.bone = Int32(bone) } }
        posed.layers[0].mesh.updateVertices(posed.layers[0].mesh.vertices.indices) { $1.setWeight(1, of: bone) }
        turned.layers[0].mesh.updateVertices(turned.layers[0].mesh.vertices.indices) { $1.position = turn.act($1.position) }
        var frame = Self.frame(posed)
        frame.bones = posed.skeleton.skinMatrices { _ in Pose(rotation: turn) }
        let pictures = try [frame, Self.frame(turned)].map { try #require(Renderer.pictures?.picture(of: $0, width: 400, height: 400)) }
        // The shadow on the ground lies somewhere else, because the ground stays below what the bone has not turned yet.
        let gap = zip(pictures[0].pixels, pictures[1].pixels).filter { $0.a == 255 && $1.a == 255 }.map { abs(Int($0.g) - Int($1.g)) }
        #expect(gap.count > 5000 && gap.count { $0 > 3 } < 40)
    }

    /// Lines between the tiles would spoil something round, so only those see them who work on single tiles.
    @Test func linesStayAwayFromSmoothTiles() throws {
        func picture(_ isSmooth: Bool, _ change: (inout SceneFrame) -> Void) throws -> [RGBA] {
            var frame = Self.frame(Self.egg(isSmooth: isSmooth))
            change(&frame)
            return try #require(Renderer.pictures?.picture(of: frame, width: 300, height: 300)).pixels
        }
        let round = try picture(true) { _ in }, edged = try picture(false) { _ in }
        #expect(try picture(true) { $0.edgeOpacity = 0.4 } == round)
        #expect(try picture(false) { $0.edgeOpacity = 0.4 } != edged)
        #expect(try picture(true) { ($0.edgeOpacity, $0.showsSmoothEdges) = (0.4, true) } != round)
    }

    @Test func smoothTilesAreSaved() throws {
        var mesh = Self.egg().layers[0].mesh
        mesh.updateFaces { $1.isSmooth = $0 % 3 > 0 }
        let opened = try JSONDecoder().decode(Mesh.self, from: try JSONEncoder().encode(mesh))
        #expect(opened.faces == mesh.faces)
        // Files without any are the same as before.
        mesh.updateFaces { $1.isSmooth = false }
        let text = String(decoding: try JSONEncoder().encode(mesh), as: UTF8.self)
        #expect(!text.contains("smooth"))
    }

    /// A new picture, another tool or a cut does not bring the edges back.
    @Test func tilesStaySmoothWhenTheyChange() throws {
        var mesh = Self.egg().layers[0].mesh
        let points = mesh.positions(of: 30), sheet = mesh.faces[30].sheet
        #expect(mesh.setFace(points, uv: Look.tile(1, 0), sheet: sheet) == 30 && mesh.faces[30].isSmooth)
        var builder = MeshBuilder(mesh)
        builder.add(points, uv: Look.tile(0, 1), sheet: sheet)
        let pieces = Mesh.pieces(of: (0..<4).map { mesh.faces[30].corner($0) }, from: mesh.faces[30]) { mesh.position($0) }
        #expect((builder.mesh.faces + pieces).allSatisfy { $0.isSmooth })
    }
}
