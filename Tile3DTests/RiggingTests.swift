import Foundation
import Testing
import simd
@testable import Tile3D

/// What bones and weights do with models that are not just a body in the middle of the scene.
struct RiggingTests {
    private func rigged(_ name: String, _ build: Specimen.Build, _ style: WeightStyle) throws -> (project: Project, owners: [[Int]], specimen: Specimen) {
        let specimen = try #require(Specimen.collection.first { $0.name == name }), (mesh, owners) = specimen.mesh(build)
        var project = Project.starter()
        project.layers[0].mesh = mesh
        project.skeleton = Body.fitted(specimen.kind, project)
        project.skeleton.weightStyle = style
        project.addMissingWeights()
        return (project, owners, specimen)
    }

    // MARK: Floors

    @Test(arguments: [Specimen.Build.tiled, .grown], [WeightStyle.rigid, .smooth]) func aFloorStaysWhereItIs(build: Specimen.Build, style: WeightStyle) throws {
        let (project, owners, specimen) = try rigged("on a plate", build, style), mesh = project.layers[0].mesh
        #expect(!project.isMissingWeights)
        let floor = try #require(specimen.boxes.firstIndex { $0.part == .ground }), low = 1 * Figure.pixel
        for (index, face) in mesh.faces.enumerated() where owners[index] == [floor] {
            if style == .rigid { #expect(face.bone == Face.still) }
            for corner in face.indices where mesh.position(corner).y < low { #expect(!mesh.vertices[corner].isWeighted) }
        }
        // While somebody walks on it, the floor does not follow the feet.
        let apart = mesh.takenApart()
        for face in apart.faces where face.bone == Face.still { #expect(face.indices.allSatisfy { !apart.vertices[$0].isWeighted }) }
        #expect(style == .smooth || apart.faces.contains { $0.bone == Face.still })
    }

    /// Somebody on a floor walks the way they do without one, and does not pull up their legs because the floor is in the way.
    @Test(arguments: [WeightStyle.rigid, .smooth], [Motion.walk, .run]) func aFloorDoesNotGetInTheWay(style: WeightStyle, motion: Motion) throws {
        let (standing, _, _) = try rigged("on a plate", .tiled, style), (alone, _, _) = try rigged("figure", .tiled, style)
        let clips = try [standing, alone].map { try #require(motion.clip(named: "", skeleton: $0.skeleton, meshes: $0.layers.map(\.mesh))) }
        #expect(clips[0].frameCount == clips[1].frameCount)
        for bone in alone.skeleton.bones {
            let twin = try #require(standing.skeleton.bones.first { $0.name == bone.name })
            for frame in 0..<clips[1].frameCount {
                let a = clips[0].pose(of: .bone(twin.id), at: Double(frame)), b = clips[1].pose(of: .bone(bone.id), at: Double(frame))
                #expect(abs(simd_dot(a.rotation, b.rotation)) > 0.999 && simd_distance(a.translation, b.translation) < 0.1 * Figure.pixel, "\(bone.name) \(frame)")
            }
        }
    }

    /// Weights that are copied to the other side leave the floor alone, and without bones nothing of it is left.
    @Test(arguments: [WeightStyle.rigid, .smooth]) func aFloorStaysAFloor(style: WeightStyle) throws {
        var (project, _, _) = try rigged("on a plate", .tiled, style)
        let before = project.layers[0].mesh
        project.mirrorWeights(from: .left)
        #expect(!project.isMissingWeights && project.layers[0].mesh.withoutStillTiles.faces.count == before.withoutStillTiles.faces.count && before.withoutStillTiles.faces.count < before.faces.count)
        project.layers[0].mesh.removeWeights()
        #expect(project.layers[0].mesh.faces.allSatisfy { $0.bone == -1 } && project.layers[0].mesh.vertices.allSatisfy { $0.bones == SIMD4(repeating: -1) })
    }

    @Test func aBoneInTheFloorMovesIt() throws {
        var (project, _, _) = try rigged("on a plate", .tiled, .rigid)
        let plate = project.skeleton.add(name: "Plate", parent: nil, head: SIMD3(0, 0, 0), tail: SIMD3(0, 2, 0) * Figure.pixel)
        project.apply(project.solvedWeights(), for: project.layers, onlyMissing: false)
        let mesh = project.layers[0].mesh
        #expect(mesh.faces.indices.filter { mesh.center(of: $0).y < Figure.pixel }.allSatisfy { mesh.faces[$0].bone == Int32(plate) })
    }

    // MARK: Bending

    @Test func grownBodiesBendAroundTheirJoints() throws {
        let (project, _, _) = try rigged("figure", .grown, .smooth), mesh = project.layers[0].mesh
        func bone(_ name: String) throws -> Int { try #require(project.skeleton.bones.first { $0.name == name }).id }
        let knee = try #require(project.skeleton.bones.first { $0.name == "Shin.L" }).head.y, thigh = try bone("Thigh.L"), shin = try bone("Shin.L"), spine = try bone("Spine")
        var ring = 0
        for vertex in mesh.vertices where vertex.position.x > 1.5 * Figure.pixel {
            #expect(abs(vertex.weights.sum() - 1) < 1e-4)
            if abs(vertex.position.y - knee) < 1e-4 {
                ring += 1
                #expect(abs(vertex.weight(of: thigh) - 0.5) < 0.01 && abs(vertex.weight(of: shin) - 0.5) < 0.01)
            } else if vertex.position.y < knee - 3 * Figure.pixel {
                #expect(vertex.weight(of: shin) == 1)
            }
        }
        #expect(ring > 4)
        // An arm that hangs beside the body does not pull at the belly.
        for vertex in mesh.vertices where abs(vertex.position.x) < 2.5 * Figure.pixel && vertex.position.y > 17 * Figure.pixel && vertex.position.y < 21 * Figure.pixel { #expect(vertex.weight(of: spine) == 1) }
    }

    // MARK: Anything else

    private static func soup(_ count: Int, size: Int, isFlat: Bool = false) -> Mesh {
        var dice = Dice(UInt64(count + size)), vertices: [Vertex] = [], faces: [Face] = []
        func place(_ reach: Int) -> SIMD3<Float> { SIMD3(Float(dice.roll(-reach...reach)), isFlat ? 0 : Float(dice.roll(-reach...reach)), Float(dice.roll(-reach...reach))) / 100 }
        for index in 0..<count {
            let corner = place(100), a = place(size), b = place(size), first = Int32(index * 4)
            vertices += [corner, corner + a, corner + a + b, corner + b].map { Vertex(position: $0) }
            faces.append(Face(corners: SIMD4(first, first + 1, first + 2, index % 5 == 0 ? -1 : first + 3), uv: .zero, sheet: UUID()))
        }
        return Mesh(vertices: vertices, faces: faces)
    }

    private static func ball(_ rings: Int, _ segments: Int) -> Mesh {
        let vertices = (0...rings).flatMap { ring in
            (0..<segments).map { segment -> Vertex in
                let a = Float(ring) / Float(rings) * .pi, b = Float(segment) / Float(segments) * 2 * .pi
                return Vertex(position: SIMD3(sin(a) * cos(b), cos(a) + 1, sin(a) * sin(b)))
            }
        }
        let faces = (0..<rings).flatMap { ring in
            (0..<segments).map { segment -> Face in
                let next = (segment + 1) % segments
                return Face(corners: SIMD4(Int32(ring * segments + segment), Int32(ring * segments + next), Int32((ring + 1) * segments + next), Int32((ring + 1) * segments + segment)), uv: .zero, sheet: UUID())
            }
        }
        return Mesh(vertices: vertices, faces: faces)
    }

    private static func tile(_ corners: [SIMD3<Float>]) -> Mesh {
        Mesh(vertices: corners.map { Vertex(position: $0) }, faces: [Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: UUID())])
    }

    private static let oddThings: [(name: String, mesh: Mesh)] = [
        ("a tile on the ground", tile([.zero, .right, SIMD3(1, 0, 1), .forward])), ("a tile that stands", tile([.zero, .right, SIMD3(1, 1, 0), .up])),
        ("a needle", tile([.zero, .right * 1e-3, SIMD3(1e-3, 100, 0), .up * 100])), ("a ball", ball(24, 32)), ("a coarse ball", ball(3, 4)), ("a round ball", ball(100, 100)),
        ("three tiles", soup(3, size: 30)), ("loose tiles", soup(400, size: 5)), ("overlapping tiles", soup(400, size: 150)), ("tiles on the ground", soup(400, size: 100, isFlat: true)),
        ("a swarm", soup(8000, size: 3))
    ]

    /// Whatever somebody taps, something sensible comes out of it, and soon.
    @Test(arguments: SkeletonKind.allCases) func nothingIsTooStrange(kind: SkeletonKind) throws {
        for (name, mesh) in Self.oddThings {
            let start = ContinuousClock.now, skeleton = try #require(Skeleton.fitted(kind, to: [mesh], pixel: Figure.pixel), "\(name)")
            #expect(!skeleton.isEmpty && skeleton.bones.allSatisfy { $0.length > Figure.pixel / 8 && $0.length.isFinite && $0.head.sum().isFinite }, "\(name)")
            let known = Set(skeleton.bones.map { Int32($0.id) } + [Face.still])
            // Points that belong to no tile may stay without a bone.
            let used = Set(mesh.faces.flatMap(\.indices))
            for style in [WeightStyle.rigid, .smooth] {
                let result = AutoWeights(skeleton: skeleton, style: style, pixel: Figure.pixel).results(for: [mesh])[0]
                #expect(style == .smooth || result.faces.allSatisfy(known.contains), "\(name)")
                #expect(used.allSatisfy { abs(result.vertices[$0].weights.sum() - 1) < 1e-3 || result.vertices[$0].bones.x == Face.still }, "\(name)")
            }
            #expect(ContinuousClock.now - start < .seconds(3), "\(name)")
        }
    }

    @Test func nothingAtAllHasNoBones() {
        for kind in SkeletonKind.allCases {
            #expect(Skeleton.fitted(kind, to: [], pixel: 1) == nil && Skeleton.fitted(kind, to: [Mesh()], pixel: 1) == nil)
            #expect(Skeleton.fitted(kind, to: [Self.tile(Array(repeating: .one, count: 4))], pixel: 1) == nil)
        }
        #expect(AutoWeights(skeleton: Skeleton(), style: .rigid, pixel: 1).results(for: [Self.ball(3, 4)])[0].faces.allSatisfy { $0 == -1 })
    }

    /// Bones that somebody put beside the model still move what is closest to them.
    @Test func bonesBesideTheModelMoveIt() {
        var skeleton = Skeleton()
        let left = skeleton.add(parent: nil, head: SIMD3(20, 0, 0) * Figure.pixel, tail: SIMD3(20, 8, 0) * Figure.pixel), right = skeleton.add(parent: nil, head: SIMD3(-20, 0, 0) * Figure.pixel, tail: SIMD3(-20, 8, 0) * Figure.pixel)
        let boxes = [Figure.box(SIMD3(4, 0, -2), SIMD3(8, 8, 2), sheet: UUID()), Figure.box(SIMD3(-8, 0, -2), SIMD3(-4, 8, 2), sheet: UUID())]
        let results = AutoWeights(skeleton: skeleton, style: .rigid, pixel: Figure.pixel).results(for: boxes)
        #expect(results[0].faces.allSatisfy { $0 == Int32(left) } && results[1].faces.allSatisfy { $0 == Int32(right) })
    }
}
