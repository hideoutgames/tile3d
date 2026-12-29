import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Smooth, Bevel and Round, which only change what everybody sees.
@MainActor struct ModifierTests {
    nonisolated private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// A closed box of tiles.
    nonisolated private static func box(_ count: SIMD3<Int> = .one, size: Float = 1) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: .zero, count: count, size: size, uv: { _, _ in uv }, sheet: UUID())
        return mesh
    }

    /// A tube of flat tiles, closed at both ends by triangles.
    nonisolated private static func tube(_ sides: Int) -> Mesh {
        var points: [Vertex] = [], faces: [Face] = []
        let sheet = UUID()
        for level in [Float(0), 2] { for side in 0..<sides { points.append(Vertex(position: SIMD3(cos(Float(side) / Float(sides) * 2 * .pi), level, -sin(Float(side) / Float(sides) * 2 * .pi)))) } }
        points += [Vertex(position: .zero), Vertex(position: SIMD3(0, 2, 0))]
        func corner(_ vertex: Int, _ uv: SIMD2<Float>) -> FaceCorner { FaceCorner(vertex: vertex, uv: uv, tint: .white) }
        for side in 0..<sides {
            let next = (side + 1) % sides
            faces.append(Face([corner(side, uv[0]), corner(next, uv[1]), corner(sides + next, uv[2]), corner(sides + side, uv[3])], from: Face(corners: .zero, uv: .zero, sheet: sheet)))
            faces.append(Face([corner(next, uv[0]), corner(side, uv[1]), corner(2 * sides, uv[2])], from: Face(corners: .zero, uv: .zero, sheet: sheet)))
            faces.append(Face([corner(sides + side, uv[0]), corner(sides + next, uv[1]), corner(2 * sides + 1, uv[2])], from: Face(corners: .zero, uv: .zero, sheet: sheet)))
        }
        return Mesh(vertices: points, faces: faces)
    }

    /// Every edge has exactly two tiles, and they agree about where outside is.
    private func isClosed(_ mesh: Mesh) -> Bool {
        var sides: [SIMD2<Int>: Int] = [:]
        for face in mesh.faces { for corner in 0..<face.count { sides[SIMD2(face[corner], face[(corner + 1) % face.count]), default: 0] += 1 } }
        return sides.allSatisfy { $0.value == 1 && sides[SIMD2($0.key.y, $0.key.x)] == 1 }
    }

    /// Positive when all tiles look to the outside.
    private func volume(_ mesh: Mesh) -> Float {
        mesh.faces.reduce(0) { sum, face in
            face.triangles.reduce(sum) { $0 + dot(mesh.position(face[$1.0]), cross(mesh.position(face[$1.1]), mesh.position(face[$1.2]))) / 6 }
        }
    }

    // MARK: Shapes

    @Test(arguments: 1...4) func bevelsStayClosed(segments: Int) throws {
        for count in [SIMD3(1, 1, 1), SIMD3(3, 2, 2)] {
            let mesh = Self.box(count), result = Modifiers(bevel: 3, segments: segments).finish(mesh, pixel: 1 / 16)
            #expect(isClosed(result) && result.faces.count > mesh.faces.count, "\(count)")
            let old = volume(mesh), new = volume(result)
            #expect(new < old && new > old * 0.8, "\(count): \(new) of \(old)")
            // Nothing sticks out, and nobody can see where a tile was divided.
            let bounds = try #require(result.bounds), outer = try #require(mesh.bounds)
            #expect(all(bounds.min .>= outer.min - 1e-4) && all(bounds.max .<= outer.max + 1e-4))
        }
        // The more segments there are, the closer the edges come to a circle.
        let mesh = Modifiers(bevel: 4, segments: segments).finish(Self.box(), pixel: 1 / 16), inner = SIMD3<Float>(0.75, 0.5, 0.75)
        let edge = mesh.vertices.map(\.position).filter { abs($0.y - 0.5) < 0.26 && $0.x > 0.75 && $0.z > 0.75 }
        for point in edge { #expect(abs(simd_length(SIMD2(point.x - inner.x, point.z - inner.z)) - 0.25) < 0.01, "\(point)") }
        #expect(edge.isEmpty == (segments == 1))
    }

    /// Tiles are divided from their first corner, and a thin triangle there would lean to the side and look like a scratch.
    @Test(arguments: 2...4) func cornersHaveNoSlivers(segments: Int) {
        let mesh = Modifiers(bevel: 3, segments: segments).finish(Self.box(), pixel: 1 / 16), middle = SIMD3<Float>(repeating: 1 - 3 / 16)
        var count = 0
        for face in mesh.faces where face.indices.allSatisfy({ all(mesh.position($0) .>= middle - 1e-4) }) {
            for (a, b, c) in face.triangles {
                let (p, q, r) = (mesh.position(face[a]), mesh.position(face[b]), mesh.position(face[c]))
                #expect(dot(simd_normalize(cross(q - p, r - p)), simd_normalize((p + q + r) / 3 - middle)) > 0.9)
                count += 1
            }
        }
        #expect(count == [6, 27, 36][segments - 2])
    }

    @Test func onlySharpEdgesAreBeveled() {
        #expect(Self.box(SIMD3(3, 3, 3)).sharpEdges(from: 31, to: 170).count == 36 && Self.tube(8).sharpEdges(from: 31, to: 170).count == 24)
        // The sides of a round tube are one surface, and only both ends have an edge.
        #expect(Self.tube(16).sharpEdges(from: 31, to: 170).count == 32)
        #expect(Modifiers(bevel: 2).finish(Mesh(), pixel: 1 / 16).isEmpty)
    }

    @Test func roundingMakesABallOutOfABox() {
        let mesh = Self.box(), once = Modifiers(rounds: 1).finish(mesh, pixel: 1 / 16), ball = Modifiers(rounds: 3).finish(mesh, pixel: 1 / 16)
        #expect(once.faces.count == 24 && ball.faces.count == 6 * 64 && isClosed(once) && isClosed(ball))
        let away = ball.vertices.map { simd_distance($0.position, SIMD3(repeating: 0.5)) }
        #expect(away.max()! / away.min()! < 1.12 && volume(ball) > 0)
        // Each quarter shows its quarter of the picture.
        #expect(once.faces.allSatisfy { $0.uvBounds.max - $0.uvBounds.min == SIMD2(8, 8) } && Set(once.faces.map(\.uvBounds.min)).count == 4)
        #expect(once.faces.allSatisfy { $0.innerSides == 0b0110 })
        // A huge model stops in time.
        #expect(Modifiers(rounds: 3).finish(Self.box(SIMD3(60, 1, 60)), pixel: 1 / 16).faces.count <= 80_000)
    }

    /// A sign stays a sign, and what was open stays open.
    @Test func flatPiecesKeepTheirCorners() {
        var sign = Self.box()
        sign.removeFaces([1, 2, 3, 4, 5])
        let result = Modifiers(rounds: 2).finish(sign, pixel: 1 / 16), corners = Set(sign.vertices.map(\.position)), found = result.vertices.map(\.position)
        #expect(result.faces.count == 16 && corners.filter { corner in sign.faces[0].indices.contains { sign.position($0) == corner } }.allSatisfy { corner in found.contains { simd_distance($0, corner) < 1e-4 } })
    }

    // MARK: Smooth

    @Test func tilesOnlyGoOverIntoFlatNeighbors() {
        let tube = Self.tube(12), soft = tube.smoothed(upTo: 40), normals = soft.smoothNormals
        #expect(soft.faces.count == tube.faces.count && zip(soft.faces, tube.faces).allSatisfy { $0.uv == $1.uv && $0.count == $1.count })
        #expect(zip(soft.faces, tube.faces).allSatisfy { a, b in (0..<a.count).allSatisfy { soft.position(a[$0]) == tube.position(b[$0]) } })
        for (index, face) in soft.faces.enumerated() {
            // Every third tile is a side, and the others are at the ends.
            #expect(face.isSmooth == (index % 3 == 0))
            guard face.isSmooth else { continue }
            for corner in 0..<4 {
                let place = soft.position(face[corner]), out = simd_normalize(SIMD3(place.x, 0, place.z))
                #expect(dot(normals[face[corner]], out) > 0.999)
            }
        }
        // What bends at its edges is smooth in its middle as well, or only some of its tiles would show lines.
        let bent = Modifiers(smooth: 40, bevel: 2, segments: 3).finish(Self.box(SIMD3(5, 5, 5)), pixel: 1 / 16)
        #expect(!bent.faces.contains { !$0.isSmooth })
        // A box has no such neighbors until somebody asks for all of them.
        let box = Self.box(SIMD3(2, 2, 2))
        #expect(!box.smoothed(upTo: 60).faces.contains(where: \.isSmooth) && box.smoothed(upTo: 60).vertices.count == 26 + 8 * 2 + 12)
        let all = box.smoothed(upTo: 180)
        #expect(all.vertices.count == box.vertices.count && all.faces.allSatisfy(\.isSmooth))
    }

    @Test func aLargeModelIsSmoothInAMoment() {
        let mesh = Self.box(SIMD3(50, 50, 50)), clock = ContinuousClock()
        var results: [(String, Duration)] = []
        for (name, modifiers) in [("smooth", Modifiers(smooth: 45)), ("bevel", Modifiers(bevel: 2, segments: 3)), ("round", Modifiers(rounds: 1))] {
            results.append((name, clock.measure { _ = modifiers.finish(mesh, pixel: 1 / 16) }))
        }
        for (name, time) in results { print("MODIFIERS \(name) of \(mesh.faces.count) tiles: \(time)") }
        #expect(results.allSatisfy { $0.1 < .milliseconds(90) })
    }

    // MARK: Outlines

    /// See through lines show every place where they meet, unless they are one way.
    @Test func outlinesAreClosedWays() {
        let camera = OrbitCamera(yaw: 0.6, pitch: 0.5), size = CGSize(width: 1200, height: 800)
        for (name, mesh) in [("box", Self.box(SIMD3(3, 2, 2))), ("bevel", Modifiers(bevel: 4, segments: 4).finish(Self.box(), pixel: 1 / 16)), ("ball", Modifiers(rounds: 3).finish(Self.box(), pixel: 1 / 16)), ("tube", Self.tube(12))] {
            let paths = Contour(mesh).paths(camera, in: size, moved: .identity)
            #expect(paths.count == 1 && paths.allSatisfy { $0.first == $0.last }, "\(name): \(paths.map(\.count))")
            var overlay = SceneOverlay()
            for path in paths { overlay.path(path, .one) }
            #expect(overlay.lines.count == paths[0].count - 1 && overlay.lines.allSatisfy { $0.continues == 1 })
            // Many short pieces would make it darker, and only a few points are worth keeping.
            let places = paths[0].map { camera.project($0, in: size)! }, lengths = zip(places, places.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
            #expect(lengths.count { $0 < 3 } < 4 && lengths.count < 60, "\(name): \(lengths.map { Int($0) })")
        }
        // The corners of a large box are where they are without all of its tiles, from wherever somebody looks.
        for step in 0..<12 {
            var camera = OrbitCamera(yaw: Float(step) * 0.5 + 0.1, pitch: 0.4)
            camera.target = SIMD3(repeating: 20)
            camera.distance = 90 + Float(step) * 30
            func places(_ mesh: Mesh) -> [SIMD2<Double>] { Contour(mesh).paths(camera, in: size, moved: .identity)[0].map { camera.project($0, in: size)! }.map { SIMD2($0.x, $0.y) } }
            let fine = places(Self.box(SIMD3(40, 40, 40))), plain = places(Self.box(size: 40))
            let away = plain.map { corner in
                zip(fine, fine.dropFirst()).map { a, b in simd_distance(corner, a + (b - a) * min(max(dot(corner - a, b - a) / simd_length_squared(b - a), 0), 1)) }.min()!
            }.max()!
            #expect(plain.count == 7 && fine.count < 10 && away < 1, "\(step): \(away) \(fine.count)")
        }
        // An open way starts somewhere.
        var overlay = SceneOverlay()
        overlay.path([.zero, SIMD3(1, 0, 0), SIMD3(1, 1, 0)], .one)
        #expect(overlay.lines.map(\.continues) == [0, 1])
    }

    /// Smooth light divides points at sharp edges, and those are no outline.
    @Test func smoothLayersHaveTheSameOutline() {
        let editor = editor(), id = editor.project.layers[0].id
        editor.modeling.elementKind = .object
        editor.modeling.select(objects: [editor.project.activeObjectID])
        func length() -> Int { editor.modeling.objectContours.flatMap { $0.paths(editor.camera, in: CGSize(width: 1200, height: 800), moved: .identity) }.map(\.count).reduce(0, +) }
        let before = length()
        editor.inOneStep { editor.modify([id]) { $0.smooth = 40 } }
        #expect(length() == before && editor.project.finished().layers[0].mesh.vertices.count > editor.project.layers[0].mesh.vertices.count)
        editor.inOneStep { editor.modify([id]) { $0.rounds = 2 } }
        #expect(length() > before)
    }

    // MARK: Projects

    private func editor() -> Editor {
        var project = Project.starter()
        project.layers[0].mesh = Self.box(SIMD3(2, 2, 2))
        let sheet = project.sheets[0].id
        project.layers[0].mesh.updateFaces { $1.sheet = sheet }
        return Editor(document: ProjectDocument(project: project))
    }

    @Test func nobodyChangesTheTilesThatPeopleWorkOn() throws {
        let editor = editor(), id = editor.project.layers[0].id, before = editor.project.layers[0].mesh
        editor.inOneStep { editor.modify([id]) { ($0.bevel, $0.segments, $0.smooth) = (3, 2, 60) } }
        #expect(editor.project.layers[0].mesh.revision == before.revision && editor.project.layers[0].isModified)
        let finished = editor.project.finished(), again = editor.project.finished()
        #expect(finished.layers[0].mesh.faces.count > before.faces.count && finished.layers[0].mesh.revision == again.layers[0].mesh.revision)
        #expect(!finished.hasModifiers && finished.finished().layers[0].mesh.revision == finished.layers[0].mesh.revision)
        // Files keep the numbers, and so does undo.
        let saved = try ProjectPackage.read(ProjectPackage.write(editor.project))
        #expect(saved.layers[0].modifiers == Modifiers(smooth: 60, bevel: 3, segments: 2) && saved.layers[0].mesh.faces.count == before.faces.count)
        editor.undo()
        #expect(editor.project.layers[0].modifiers == nil)
        editor.redo()
        editor.inOneStep { editor.modify([id]) { $0 = Modifiers() } }
        #expect(editor.project.layers[0].modifiers == nil && !editor.project.hasModifiers)
    }

    @Test func applyMakesOrdinaryTiles() throws {
        let editor = editor(), id = editor.project.layers[0].id
        editor.inOneStep { editor.modify([id]) { ($0.rounds, $0.smooth) = (1, 60) } }
        let shape = editor.project.layers[0].finished(pixel: editor.project.pixelLength, keepsShape: false).mesh
        editor.inOneStep { editor.applyModifiers([id]) }
        let layer = editor.project.layers[0]
        #expect(layer.mesh.faces.count == shape.faces.count && layer.mesh.faces.allSatisfy { $0.innerSides == 0 } && isClosed(layer.mesh))
        // It still looks smooth, and nothing else is left to apply.
        #expect(layer.modifiers == Modifiers(smooth: 60) && layer.finished(pixel: editor.project.pixelLength).mesh.faces.contains(where: \.isSmooth))
        editor.undo()
        #expect(editor.project.layers[0].modifiers == Modifiers(smooth: 60, rounds: 1) && editor.project.layers[0].mesh.faces.count == 24)
    }

    @Test func copiesAndNewLayersLookTheSame() {
        let editor = editor(), first = editor.project.activeObjectID, second = editor.inOneStep { editor.duplicateObjects([first], linked: true) }.first!
        func layer(_ object: UUID) -> ModelLayer { editor.project.objects.first { $0.id == object }!.layers[0] }
        editor.inOneStep { editor.modify([layer(first).id]) { $0.bevel = 2 } }
        #expect(layer(second).modifiers == Modifiers(bevel: 2))
        editor.modeling.select(objects: [first, second])
        #expect(editor.modeling.modifiedLayers == [layer(first).id, layer(second).id])
        editor.activate(first)
        editor.modeling.elementKind = .face
        editor.modeling.select(faces: [0, 1])
        editor.inOneStep { editor.modeling.moveSelectionToNewLayer() }
        #expect(editor.project.layers.count == 2 && editor.project.layers.allSatisfy { $0.modifiers == Modifiers(bevel: 2) })
    }

    /// Nothing looks different after layers have become one.
    @Test func mergedLayersKeepTheirLook() {
        let editor = editor()
        var project = editor.project
        let first = project.layers[0]
        func merged(_ a: Modifiers?, _ b: Modifiers?) -> ModelLayer {
            var second = first
            (second.id, project.layers) = (UUID(), [first])
            second.mesh.updateVertices(second.mesh.vertices.indices) { $1.position.x += 5 }
            project.layers.append(second)
            (project.layers[0].modifiers, project.layers[1].modifiers) = (a, b)
            var copy = project
            copy.mergeLayers([first.id, second.id], into: first.id)
            let shown = project.finished().layers.reduce(0) { $0 + $1.mesh.faces.count }
            #expect(copy.layers.count == 1 && copy.finished().layers[0].mesh.faces.count == shown)
            return copy.layers[0]
        }
        let round = Modifiers(smooth: 50, bevel: 2, segments: 2)
        #expect(merged(round, round).modifiers == round && merged(round, round).mesh.faces.count == 48)
        #expect(merged(nil, nil).modifiers == nil)
        // Only one of them had a bevel, so that becomes ordinary tiles.
        #expect(merged(round, nil).modifiers == Modifiers(smooth: 50) && merged(nil, round).mesh.faces.count > 48)
        #expect(merged(Modifiers(bevel: 1), Modifiers(rounds: 1)).modifiers == nil)
    }

    /// Whoever works on points sees them where they are.
    @Test func theCanvasShowsWhatPeopleWorkOn() {
        let editor = editor(), id = editor.project.layers[0].id, tiles = editor.project.layers[0].mesh.faces.count
        editor.inOneStep { editor.modify([id]) { ($0.rounds, $0.smooth) = (1, 180) } }
        func shown() -> Mesh { editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: CGSize(width: 800, height: 600), isPreview: false).project.layers[0].mesh }
        editor.modeling.tool = .select
        editor.modeling.elementKind = .object
        #expect(shown().faces.count == tiles * 4 && shown().faces.allSatisfy(\.isSmooth))
        for kind in [ElementKind.point, .edge, .face] {
            editor.modeling.elementKind = kind
            #expect(shown().faces.count == tiles && shown().faces.allSatisfy(\.isSmooth), "\(kind)")
        }
        editor.mode = .rig
        #expect(shown().faces.count == tiles)
        editor.mode = .animate
        #expect(shown().faces.count == tiles * 4)
    }

    /// A forest is only finished once, and not for every image.
    @Test func largeScenesAreFinishedOnce() {
        var project = Project.starter()
        let object = project.objects[0]
        project.objects = (0..<3000).map { index in
            var copy = object
            copy.id = UUID()
            copy.layers[0].id = UUID()
            copy.layers[0].mesh = Self.box()
            copy.layers[0].modifiers = Modifiers(smooth: 60, bevel: 2, rounds: 1)
            return copy
        }
        project.activeObjectID = project.objects[0].id
        let clock = ContinuousClock()
        let first = clock.measure { _ = project.finished() }, revisions = project.finished().objects.map { $0.layers[0].mesh.revision }
        let times = (0..<9).map { _ in clock.measure { _ = project.finished() } }.sorted()
        print("MODIFIERS 3000 objects: \(first) once, then \(times[4])")
        #expect(project.finished().objects.map { $0.layers[0].mesh.revision } == revisions && times[4] < .milliseconds(8) && times[4] * 10 < first)
    }

    @Test func filesGetTheFinishedShape() throws {
        let editor = editor(), id = editor.project.layers[0].id
        func corners(_ project: Project) throws -> Int {
            let data = try GLBExporter.data(for: project, name: "Box", options: ExportOptions(hasCleanEdges: false)), length = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 12, as: UInt32.self)) }
            let file = try #require(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any])
            return (file["accessors"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "VEC3" ? $0["count"] as? Int : nil }.max() ?? 0
        }
        let before = try corners(editor.project)
        editor.inOneStep { editor.modify([id]) { $0.rounds = 1 } }
        #expect(try corners(editor.project) > before * 2)
    }

    @Test func laterVersionsMayKnowMore() throws {
        let data = Data(#"{"smooth": 900, "bevel": -3, "segments": 9, "twist": 4}"#.utf8)
        #expect(try JSONDecoder().decode(Modifiers.self, from: data) == Modifiers(smooth: 180, bevel: 0, segments: 4, rounds: 0))
    }

    // MARK: Pictures

    /// Pieces can be thinner than a pixel of the sheet, and then none of them may show the tile beside its own.
    @Test(arguments: [Modifiers(bevel: 3, segments: 4), Modifiers(bevel: 1, segments: 2), Modifiers(rounds: 3)]) func piecesOnlyShowTheirOwnTile(modifiers: Modifiers) throws {
        let red = RGBA(r: 255, g: 0, b: 0, a: 255), blue = RGBA(r: 0, g: 0, b: 255, a: 255), renderer = try #require(Renderer.pictures)
        var project = Project.starter()
        project.sheets[0] = Sheet(name: "Two", image: PixelImage(width: 64, height: 64, pixels: (0..<64 * 64).map { (16..<32).contains($0 % 64) && (16..<32).contains($0 / 64) ? red : blue }), tileSize: 16)
        let sheet = project.sheets[0].id
        project.layers[0].mesh = Self.box(SIMD3(2, 2, 2))
        project.layers[0].mesh.updateFaces { _, face in
            face.sheet = sheet
            for corner in 0..<face.count { face.setUV(face.uv(at: corner) + 16, at: corner) }
        }
        project.layers[0].modifiers = modifiers
        project = project.finished()
        // From far away, smaller copies of the sheet are used.
        for distance in [Float(1), 4, 12] {
            var camera = OrbitCamera(yaw: 0.6, pitch: 0.5)
            camera.frame(try #require(project.sceneBounds))
            camera.distance *= distance
            var frame = Look.frame(project, camera)
            frame.isLit = false
            let picture = try #require(renderer.picture(of: frame, width: 400, height: 400)), shown = picture.pixels.filter { $0.a == 255 }
            #expect(shown.count > 100 && shown.allSatisfy { $0.b < 40 || $0.g > 40 }, "\(distance): \(shown.count { $0.b >= 40 && $0.g <= 40 }) of \(shown.count)")
        }
    }

    /// Smooth light on a tube has no steps, and lines only show where tiles end.
    @Test func piecesOfATileHaveNoLines() throws {
        let editor = editor(), id = editor.project.layers[0].id, renderer = try #require(Renderer.pictures)
        editor.inOneStep { editor.modify([id]) { ($0.bevel, $0.segments) = (5, 4) } }
        func lines(_ change: (inout Mesh) -> Void) throws -> Int {
            var project = editor.project.finished()
            change(&project.layers[0].mesh)
            var camera = OrbitCamera(yaw: 0.6, pitch: 0.5)
            camera.frame(try #require(project.sceneBounds))
            func picture(_ opacity: Float) throws -> PixelImage {
                var frame = Look.frame(project, camera)
                frame.edgeOpacity = opacity
                return try #require(renderer.picture(of: frame, width: 300, height: 300))
            }
            return zip(try picture(0).pixels, try picture(1).pixels).count { $0 != $1 }
        }
        let some = try lines { _ in }, all = try lines { mesh in mesh.updateFaces { $1.innerSides = 0 } }, none = try lines { mesh in mesh.updateFaces { $1.innerSides = 0b1111 } }
        #expect(some > 0 && all > some && none < some / 4, "\(none), \(some), \(all)")
    }
}
