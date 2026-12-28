import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Single points that somebody adds to a model.
@MainActor struct PointAddingTests {
    private static let sheet = UUID()

    /// Blocks that show the pixels of their sides, 16 for each block.
    private func blocks(_ count: SIMD3<Int> = .one) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: .zero, count: count, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: Self.sheet)
        return mesh
    }

    private func tile(_ mesh: Mesh, facing normal: SIMD3<Float>, at center: SIMD3<Float>? = nil) -> Int {
        mesh.faces.indices.first { dot(mesh.normal(of: $0), normal) > 0.99 && (center == nil || simd_distance(mesh.center(of: $0), center!) < 0.01) }!
    }

    private func adding(_ place: SIMD3<Float>, to mesh: Mesh, facing normal: SIMD3<Float>, at center: SIMD3<Float>? = nil, _ mirror: Mirror? = nil) -> (mesh: Mesh, points: Set<Int>) {
        let face = tile(mesh, facing: normal, at: center)
        var result = mesh
        let points = result.addPoint(Mesh.NewPoint(place: place, center: mesh.center(of: face), normal: mesh.normal(of: face)), across: mirror)
        return (result, points)
    }

    private func area(_ mesh: Mesh) -> Float {
        mesh.faces.indices.reduce(0) { sum, index in
            let points = mesh.positions(of: index)
            return sum + mesh.faces[index].triangles.reduce(0) { $0 + length(cross(points[$1.1] - points[$1.0], points[$1.2] - points[$1.0])) / 2 }
        }
    }

    /// The surface is where it was, it is closed, no tile is turned over or empty, and it shows the same picture everywhere.
    private func expectSame(_ mesh: Mesh, as old: Mesh, _ note: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(EdgeTable(mesh).borders.isEmpty && abs(area(mesh) - area(old)) < 1e-3, note, sourceLocation: sourceLocation)
        for index in mesh.faces.indices {
            for corners in mesh.faces[index].triangles {
                let all = [corners.0, corners.1, corners.2], points = all.map { mesh.position(mesh.faces[index][$0]) }, center = points.reduce(.zero, +) / 3
                #expect(length(cross(points[1] - points[0], points[2] - points[0])) > 1e-4, note, sourceLocation: sourceLocation)
                let normal = cross(points[1] - points[0], points[2] - points[0]).normalizedOrZero, uv = all.map { mesh.faces[index].uv(at: $0) }.reduce(.zero, +) / 3
                guard let hit = old.hit(Ray(origin: center + normal * 0.1, direction: -normal)) else { #expect(Bool(false), note, sourceLocation: sourceLocation); continue }
                #expect(simd_distance(texture(of: old, hit.face, at: center), uv) < 0.02, note, sourceLocation: sourceLocation)
            }
        }
    }

    /// What a tile of blocks shows at a place.
    private func texture(of mesh: Mesh, _ index: Int, at place: SIMD3<Float>) -> SIMD2<Float> {
        let points = mesh.positions(of: index), face = mesh.faces[index], right = points[1] - points[0], up = points[3] - points[0], way = place - points[0]
        return face.uv(at: 0) + (face.uv(at: 1) - face.uv(at: 0)) * dot(way, right) / dot(right, right) + (face.uv(at: 3) - face.uv(at: 0)) * dot(way, up) / dot(up, up)
    }

    /// Every tile has a counterpart on the other sides.
    private func isSymmetric(_ mesh: Mesh, _ mirror: Mirror) -> Bool {
        func key(_ points: [SIMD3<Float>]) -> Set<SIMD3<Int32>> { Set(points.map { SIMD3<Int32>(($0 * 1000).rounded(.toNearestOrAwayFromZero)) }) }
        let known = Set(mesh.faces.indices.map { key(mesh.positions(of: $0)) })
        return mirror.reflections.allSatisfy { reflection in mesh.faces.indices.allSatisfy { known.contains(key(mesh.positions(of: $0).map { reflection($0) })) } }
    }

    // MARK: One point

    @Test func aPointOnASideDividesBothTiles() {
        let old = blocks(), (mesh, points) = adding(SIMD3(0.25, 1, 1), to: old, facing: SIMD3(0, 0, 1))
        #expect(points == [8] && mesh.position(8) == SIMD3(0.25, 1, 1) && mesh.vertices.count == 9)
        expectSame(mesh, as: old, "on a side")
        // The four other tiles are still whole.
        #expect(mesh.faces.count { !$0.indices.contains(8) && $0.count == 4 } >= 4 && mesh.faces.count == 8)
    }

    @Test func aPointInsideMeetsEveryCorner() {
        let old = blocks(), (mesh, points) = adding(SIMD3(0.25, 0.75, 1), to: old, facing: SIMD3(0, 0, 1))
        #expect(points.count == 1 && mesh.faces.count == 9 && mesh.faces.count { $0.count == 3 } == 4)
        expectSame(mesh, as: old, "inside")
        // In one of these triangles there is room for another one.
        let center = mesh.center(of: mesh.faces.indices.first { mesh.faces[$0].count == 3 }!)
        let more = adding(center, to: mesh, facing: SIMD3(0, 0, 1), at: center)
        #expect(more.points.count == 1 && more.mesh.faces.count == 11)
        expectSame(more.mesh, as: old, "inside of a triangle")
    }

    @Test func thereIsOnlyOnePointAtAPlace() {
        let old = blocks()
        #expect(adding(SIMD3(1, 1, 1), to: old, facing: SIMD3(0, 0, 1)).points.isEmpty)
        let once = adding(SIMD3(0.5, 0.5, 1), to: old, facing: SIMD3(0, 0, 1)).mesh
        #expect(adding(SIMD3(0.5, 0.5, 1), to: once, facing: SIMD3(0, 0, 1)).points.isEmpty)
        // Beside the model there is no tile for it.
        #expect(adding(SIMD3(1.5, 0.5, 1), to: old, facing: SIMD3(0, 0, 1)).points.isEmpty)
    }

    /// Without the point, everything is as it was.
    @Test func deletingItBringsTheTilesBack() {
        for place in [SIMD3<Float>(0.25, 1, 1), SIMD3(0.25, 0.75, 1)] {
            var (mesh, points) = adding(place, to: blocks(), facing: SIMD3(0, 0, 1))
            mesh.dissolve(points, among: Set(mesh.faces.indices), mirror: nil)
            #expect(mesh.vertices.count == 8 && mesh.faces.count { $0.count == 4 } >= 5)
            expectSame(mesh, as: blocks(), "deleted again")
        }
    }

    @Test func aBentTileKeepsItsShape() {
        var old = blocks()
        old.updateVertices([old.vertex(at: SIMD3(1, 1, 1))!]) { $1.position += SIMD3(0, 0, 0.5) }
        let face = old.faces.indices.first { old.normal(of: $0).z > 0.7 }!, corners = old.faces[face].triangles[0]
        let place = [corners.0, corners.1, corners.2].map { old.position(old.faces[face][$0]) }.reduce(.zero, +) / 3
        var mesh = old
        let points = mesh.addPoint(Mesh.NewPoint(place: place, center: old.center(of: face), normal: old.normal(of: face)))
        #expect(points.count == 1 && mesh.faces.count == 9 && EdgeTable(mesh).borders.isEmpty && abs(area(mesh) - area(old)) < 1e-4)
    }

    /// Bones hold on to it the way they do in between its neighbors.
    @Test func itFollowsTheBonesAroundIt() {
        var old = blocks()
        old.updateVertices(Array(old.vertices.indices)) { _, vertex in (vertex.bones[0], vertex.weights[0]) = (vertex.position.x < 0.5 ? 0 : 1, 1) }
        let (mesh, points) = adding(SIMD3(0.25, 0.5, 1), to: old, facing: SIMD3(0, 0, 1)), vertex = mesh.vertices[points.first!]
        let weights = Dictionary(uniqueKeysWithValues: (0..<4).filter { vertex.weights[$0] > 0 }.map { (vertex.bones[$0], vertex.weights[$0]) })
        #expect(abs((weights[0] ?? 0) - 0.75) < 0.01 && abs((weights[1] ?? 0) - 0.25) < 0.01)
    }

    // MARK: Mirrors

    /// A tile that is on both sides of the mirror has to be divided the same way on each, wherever the point is.
    @Test func bothSidesGetTheSame() {
        let old = blocks(), middle = SIMD3<Float>(repeating: 0.5)
        let places: [(place: SIMD3<Float>, normal: SIMD3<Float>)] = [
            (SIMD3(0.25, 0.7, 1), SIMD3(0, 0, 1)), (SIMD3(0.5, 0.7, 1), SIMD3(0, 0, 1)), (SIMD3(0.5, 0.5, 1), SIMD3(0, 0, 1)),
            (SIMD3(0.3, 1, 1), SIMD3(0, 0, 1)), (SIMD3(0.5, 1, 1), SIMD3(0, 0, 1)), (SIMD3(1, 0.3, 1), SIMD3(0, 0, 1)), (SIMD3(1, 0.5, 1), SIMD3(0, 0, 1)),
            (SIMD3(0.2, 1, 0.3), SIMD3(0, 1, 0)), (SIMD3(0.25, 1, 0.5), SIMD3(0, 1, 0)), (SIMD3(0.5, 1, 0), SIMD3(0, 1, 0)), (SIMD3(1, 0.8, 0.4), SIMD3(1, 0, 0))
        ]
        for axes in [[0], [1], [2], [0, 2], [0, 1], [0, 1, 2]] {
            let mirror = Mirror(axes: axes, place: middle)
            for (place, normal) in places {
                let (mesh, points) = adding(place, to: old, facing: normal, mirror), note: Comment = "\(axes) \(place)"
                let expected = Set(([place] + mirror.reflections.map { $0(place) }).map { SIMD3<Int32>(($0 * 1000).rounded(.toNearestOrAwayFromZero)) }).count
                #expect(points.count == expected, note)
                #expect(isSymmetric(mesh, mirror), note)
                expectSame(mesh, as: old, note)
            }
        }
    }

    @Test func otherTilesOfAMirrorFollow() {
        let old = blocks(SIMD3(2, 1, 1)), mirror = Mirror(axes: [0], place: SIMD3(1, 0, 0))
        for place in [SIMD3<Float>(0.25, 0.5, 1), SIMD3(0.25, 1, 1), SIMD3(1, 0.5, 1)] {
            let (mesh, points) = adding(place, to: old, facing: SIMD3(0, 0, 1), at: SIMD3(0.5, 0.5, 1), mirror)
            #expect(points.count == (place.x == 1 ? 1 : 2) && isSymmetric(mesh, mirror))
            expectSame(mesh, as: old, "\(place)")
        }
    }

    // MARK: The place under a finger

    @Test func fingersFindSidesAndPixels() throws {
        let mesh = blocks(), face = tile(mesh, facing: SIMD3(0, 0, 1))
        func find(_ x: Float, _ y: Float, _ pixels: Int = 1, reach: Float = 0.1) -> SIMD3<Float>? { mesh.newPoint(on: face, at: SIMD3(x, y, 1), reach: reach, pixels: pixels)?.point.place }
        #expect(find(0.27, 0.95) == SIMD3(0.25, 1, 1))
        let side = try #require(mesh.newPoint(on: face, at: SIMD3(0.27, 0.95, 1), reach: 0.1, pixels: 1)?.side)
        #expect(Set([side.before, side.after]) == [4, 12])
        #expect(simd_distance(try #require(find(0.27, 0.6)), SIMD3(0.25, 0.625, 1)) < 1e-4)
        #expect(simd_distance(try #require(find(0.27, 0.6, 4)), SIMD3(0.25, 0.5, 1)) < 1e-4)
        #expect(find(0.27, 0.6, 0) == SIMD3(0.27, 0.6, 1))
        // However far away the model is, the middle of a tile stays its middle.
        #expect(simd_distance(try #require(find(0.5, 0.52, reach: 9)), SIMD3(0.5, 0.5, 1)) < 1e-4)
        // Close to a side, but not on it, there is still a pixel between them.
        #expect(simd_distance(try #require(find(0.5, 0.98, reach: 0.001)), SIMD3(0.5, 0.9375, 1)) < 1e-4)
    }

    // MARK: The tool

    @Test func theNewPointsAreInHandAfterwards() throws {
        let editor = Editor(document: ProjectDocument(project: .starter())), modeling = editor.modeling!, size = CGSize(width: 1194, height: 834)
        editor.camera = OrbitCamera(target: SIMD3(0.5, 0.5, 0.5), yaw: 0.4, pitch: 0.4, distance: 4)
        let sheet = editor.activeSheet!.id
        editor.inOneStep {
            editor.changeMesh { mesh in
                mesh = Mesh()
                mesh.addBlocks(at: .zero, count: .one, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet)
            }
        }
        func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: size)!, size: size, camera: editor.camera) }
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.tool = .cut(.point)
        modeling.hover(touch(SIMD3(0.25, 0.5, 1)))
        guard case .point(_, _, let points, let edges) = modeling.preview else { #expect(Bool(false)); return }
        #expect(points.count == 1 && edges.count == 4 && editor.activeLayer!.mesh.vertices.count == 8)
        let steps = editor.changeCount
        for place in [SIMD3<Float>(0.25, 0.5, 1), SIMD3(0.75, 1, 1)] { editor.inOneStep { modeling.tap(touch(place)) } }
        #expect(editor.activeLayer!.mesh.vertices.count == 10 && editor.changeCount == steps + 2 && modeling.selection.isEmpty)
        modeling.tool = .select
        #expect(modeling.elementKind == .point && modeling.selection.points == [8, 9] && modeling.gizmo != nil)
        editor.undo()
        editor.undo()
        #expect(editor.activeLayer!.mesh.vertices.count == 8)
        // Whoever only looked at the tool goes on with what they had.
        modeling.elementKind = .object
        modeling.tool = .cut(.point)
        modeling.tool = .select
        #expect(modeling.elementKind == .object && modeling.selection.isEmpty)
    }
}
