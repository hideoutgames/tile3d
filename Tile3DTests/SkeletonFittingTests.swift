import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Models of many kinds and proportions, measured in pixels.
enum Body {
    typealias Box = (low: SIMD3<Float>, high: SIMD3<Float>, tile: Int)

    /// Separate boxes, the way people place blocks that they stretch.
    static func boxes(_ list: [Box], turned facing: Facing = .front, at offset: SIMD3<Float> = .zero) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for box in list {
            let uv = Figure.tile(box.tile % 8, box.tile / 8)
            project.layers[0].mesh.append(Figure.box(box.low, box.high, sheet: sheet) { _ in uv })
        }
        project.layers[0].mesh.updateVertices(project.layers[0].mesh.vertices.indices) {
            $1.position = facing.turn.act($1.position) + offset * Figure.pixel
        }
        return project
    }

    /// Whole blocks that touch become one closed shape, the way the block tool builds.
    static func blocks(_ list: [(cell: SIMD3<Float>, count: SIMD3<Int>, tile: Int)], size: Float = 4) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for item in list {
            let uv = Figure.tile(item.tile % 8, item.tile / 8)
            for x in 0..<item.count.x {
                for y in 0..<item.count.y {
                    for z in 0..<item.count.z {
                        let cell = item.cell + SIMD3(Float(x), Float(y), Float(z))
                        project.layers[0].mesh.addBlock(at: cell * size * Figure.pixel, size: size * Figure.pixel, uv: { _ in uv }, sheet: sheet)
                    }
                }
            }
        }
        return project
    }

    static let shirt = 16, skin = 3, trousers = 24, shoes = 41, fur = 42, dark = 45, red = 19

    /// Four blocks tall legs and arms that grew together with the body.
    static var grown: Project {
        blocks([
            (SIMD3(-1, 0, 0), SIMD3(1, 3, 1), trousers), (SIMD3(0, 0, 0), SIMD3(1, 3, 1), trousers),
            (SIMD3(-1, 3, 0), SIMD3(2, 3, 1), shirt), (SIMD3(-2, 3, 0), SIMD3(1, 3, 1), skin), (SIMD3(1, 3, 0), SIMD3(1, 3, 1), skin),
            (SIMD3(-1, 6, -1), SIMD3(2, 2, 2), skin)
        ])
    }

    static var reaching: Project {
        boxes([
            (SIMD3(1, 0, -2), SIMD3(5, 12, 2), trousers), (SIMD3(-5, 0, -2), SIMD3(-1, 12, 2), trousers),
            (SIMD3(-5, 12, -3), SIMD3(5, 24, 3), shirt), (SIMD3(5, 20, -2), SIMD3(18, 24, 2), skin), (SIMD3(-18, 20, -2), SIMD3(-5, 24, 2), skin),
            (SIMD3(-4, 25, -4), SIMD3(4, 33, 4), skin), (SIMD3(-1, 24, -1), SIMD3(1, 25, 1), skin)
        ])
    }

    /// A big head on a small body with stubby legs.
    static var small: Project {
        boxes([
            (SIMD3(0.5, 0, -2), SIMD3(3.5, 4, 3), shoes), (SIMD3(-3.5, 0, -2), SIMD3(-0.5, 4, 3), shoes),
            (SIMD3(-4, 4, -3), SIMD3(4, 11, 3), red), (SIMD3(4, 5, -1.5), SIMD3(6, 10, 1.5), skin), (SIMD3(-6, 5, -1.5), SIMD3(-4, 10, 1.5), skin),
            (SIMD3(-7, 11, -6), SIMD3(7, 23, 6), skin)
        ])
    }

    static func armed(facing: Facing = .front, at offset: SIMD3<Float> = .zero) -> Project {
        boxes([
            (SIMD3(0, 0, -2), SIMD3(4, 12, 2), trousers), (SIMD3(-4, 0, -2), SIMD3(0, 12, 2), trousers),
            (SIMD3(0, 0, 2), SIMD3(4, 3, 4), shoes), (SIMD3(-4, 0, 2), SIMD3(0, 3, 4), shoes),
            (SIMD3(-4, 12, -2), SIMD3(4, 24, 2), shirt), (SIMD3(4, 12, -2), SIMD3(8, 24, 2), skin), (SIMD3(-8, 12, -2), SIMD3(-4, 24, 2), skin),
            (SIMD3(-4, 24, -4), SIMD3(4, 32, 4), skin), (SIMD3(-7, 11, 2), SIMD3(-5, 13, 18), dark)
        ], turned: facing, at: offset)
    }

    static func dog(facing: Facing = .front) -> Project {
        let legs = [SIMD3<Float>(1, 0, 6), SIMD3(-4, 0, 6), SIMD3(1, 0, -8), SIMD3(-4, 0, -8)].map { ($0, $0 + SIMD3(3, 7, 3), fur) }
        return boxes(legs + [
            (SIMD3(-4, 7, -9), SIMD3(4, 14, 9), fur), (SIMD3(-3.5, 11, 9), SIMD3(3.5, 18, 15), fur), (SIMD3(-1.5, 11, 15), SIMD3(1.5, 14, 18), dark),
            (SIMD3(-1, 12, -16), SIMD3(1, 14, -9), dark), (SIMD3(2, 18, 10), SIMD3(3.5, 20, 12), dark), (SIMD3(-3.5, 18, 10), SIMD3(-2, 20, 12), dark)
        ], turned: facing)
    }

    static var horse: Project {
        let legs = [SIMD3<Float>(1, 0, 7), SIMD3(-4, 0, 7), SIMD3(1, 0, -10), SIMD3(-4, 0, -10)].flatMap { low -> [Box] in
            [(low, low + SIMD3(3, 6, 3), fur), (low + SIMD3(0, 6, 0), low + SIMD3(3, 13, 3), fur)]
        }
        return boxes(legs + [
            (SIMD3(-5, 13, -11), SIMD3(5, 22, 11), fur), (SIMD3(-2, 20, 8), SIMD3(2, 32, 12), fur), (SIMD3(-3, 30, 8), SIMD3(3, 36, 18), fur),
            (SIMD3(-1, 10, -14), SIMD3(1, 21, -11), dark)
        ])
    }

    static var bird: Project {
        boxes([
            (SIMD3(1, 0, -1), SIMD3(2, 4, 1), 20), (SIMD3(-2, 0, -1), SIMD3(-1, 4, 1), 20),
            (SIMD3(-4, 4, -5), SIMD3(4, 11, 5), 21), (SIMD3(-3, 11, 0), SIMD3(3, 17, 6), 21), (SIMD3(-1, 13, 6), SIMD3(1, 15, 9), 20),
            (SIMD3(4, 8, -4), SIMD3(12, 9, 4), 13), (SIMD3(-12, 8, -4), SIMD3(-4, 9, 4), 13),
            (SIMD3(12, 8, -3), SIMD3(18, 9, 2), 13), (SIMD3(-18, 8, -3), SIMD3(-12, 9, 2), 13), (SIMD3(-2, 8, -10), SIMD3(2, 9, -5), 13)
        ])
    }

    static var snake: Project {
        boxes((0..<7).map { index in
            let z = Float(index) * -4, half: Float = index == 0 ? 3 : 2.5 - Float(index) * 0.25
            return (SIMD3(-half, 0, z - 4), SIMD3(half, half * 1.6, z), index % 2 == 0 ? 14 : 22)
        })
    }

    /// A figure whose sides have many small tiles, for measuring.
    static func dense(tilesAlongSide count: Int) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        var vertices: [Vertex] = [], faces: [Face] = []
        for part in Figure.Part.allCases {
            let (low, high) = part.box
            for side in BlockSide.allCases {
                let corners = side.corners.map { (low + (high - low) * $0) * Figure.pixel }
                let first = vertices.count
                for row in 0...count {
                    for column in 0...count {
                        let x = Float(column) / Float(count), y = Float(row) / Float(count)
                        let bottom = corners[0] + (corners[1] - corners[0]) * x, top = corners[3] + (corners[2] - corners[3]) * x
                        vertices.append(Vertex(position: bottom + (top - bottom) * y))
                    }
                }
                for row in 0..<count {
                    for column in 0..<count {
                        let start = first + row * (count + 1) + column
                        faces.append(Face(corners: SIMD4(Int32(start), Int32(start + 1), Int32(start + count + 2), Int32(start + count + 1)), uv: .zero, sheet: sheet))
                    }
                }
            }
        }
        project.layers[0].mesh = Mesh(vertices: vertices, faces: faces)
        project.layers[0].mesh.weld()
        return project
    }

    static let all: [(name: String, kind: SkeletonKind, project: Project)] = [
        ("figure", .person, Figure.project(rows: 3)), ("grown", .person, grown), ("reaching", .person, reaching), ("small", .person, small),
        ("armed", .person, armed()), ("armed-side", .person, armed(facing: .left, at: SIMD3(20, 0, 8))), ("humanoid", .person, Humanoid.project(isRigged: false)),
        ("dog", .animal, dog()), ("dog-side", .animal, dog(facing: .right)), ("horse", .animal, horse),
        ("bird", .bird, bird), ("snake", .chain, snake), ("crate", .object, blocks([(SIMD3(-1, 0, -1), SIMD3(2, 2, 2), 40)]))
    ]

    static func fitted(_ kind: SkeletonKind, _ project: Project, facing: Facing? = nil) -> Skeleton {
        Skeleton.fitted(kind, to: project.layers.map(\.mesh), pixel: Figure.pixel, facing: facing)!
    }

    /// A picture drawn off screen, or nil when TILE3D_PICTURES names no folder.
    @MainActor static func picture(
        _ project: Project, yaw: Float = 0.6, pitch: Float = 0.3, zoom: Float = 1, showsBones: Bool = true, size: Int = 420, change: (inout SceneFrame) -> Void = { _ in }
    ) -> PixelImage? {
        guard folder != nil else { return nil }
        var camera = OrbitCamera()
        camera.frame(project.bounds!)
        (camera.yaw, camera.pitch, camera.distance) = (yaw, pitch, camera.distance * 0.92 / zoom)
        var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
        change(&frame)
        if showsBones {
            let view = CGSize(width: size / 2, height: size / 2)
            let matrices = frame.bones ?? project.skeleton.bones.map { _ in .identity }
            for (bone, matrix) in zip(project.skeleton.bones, matrices) {
                BoneShape(head: matrix.transform(point: bone.head), tail: matrix.transform(point: bone.tail))
                    .draw(into: &frame.overlay, camera: camera, size: view, color: BoneShape.color, outline: BoneShape.outline)
            }
        }
        return Renderer.pictures?.picture(of: frame, width: size, height: size, background: RGBA(r: 236, g: 236, b: 236, a: 255))
    }

    /// Saves projects for trying things out by hand next to the pictures.
    static func save(_ name: String, _ project: Project) throws {
        guard let folder else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try ProjectPackage.write(project).write(to: URL(filePath: folder).appending(path: "\(name).tile3d"), options: .atomic, originalContentsURL: nil)
    }

    private static var folder: String? { ProcessInfo.processInfo.environment["TILE3D_PICTURES"] }

    /// Puts pictures side by side into one file on this Mac.
    static func save(_ name: String, _ pictures: [PixelImage?], columns: Int) throws {
        let pictures = pictures.compactMap(\.self)
        guard let folder, let first = pictures.first else { return }
        let rows = (pictures.count + columns - 1) / columns
        var sheet = PixelImage(width: first.width * columns, height: first.height * rows)
        sheet.edit { out in
            for (index, picture) in pictures.enumerated() {
                let left = index % columns * first.width, top = index / columns * first.height
                for y in 0..<first.height {
                    for x in 0..<first.width { out[(top + y) * first.width * columns + left + x] = picture.pixels[y * first.width + x] }
                }
            }
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try sheet.pngData.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}

struct SkeletonFittingTests {
    @MainActor @Test func pictures() throws {
        try Body.save("fit", Body.all.map { body in
            var project = body.project
            project.skeleton = Body.fitted(body.kind, project)
            return Body.picture(project)
        }, columns: 5)
        for (name, project) in [("Motion Blocks", Body.grown), ("Motion Dog", Body.dog()), ("Motion Bird", Body.bird)] { try Body.save(name, project) }
    }

    /// The place of a joint in pixels.
    private func place(_ name: String, _ end: Joint.End, in skeleton: Skeleton) throws -> SIMD3<Float> {
        try #require(skeleton.bones.first { $0.name == name }, "\(name)").position(end) / Figure.pixel
    }

    private func names(_ skeleton: Skeleton) -> Set<String> { Set(skeleton.bones.map(\.name)) }

    @Test(arguments: [Figure.project(rows: 3), Body.grown]) func jointsSitWhereBlocksMeet(project: Project) throws {
        let skeleton = Body.fitted(.person, project)
        // A model that grew together gives its parts away just as well as one of separate boxes.
        #expect(names(skeleton) == ["Hips", "Spine", "Head", "Upper Arm.L", "Forearm.L", "Upper Arm.R", "Forearm.R", "Thigh.L", "Shin.L", "Thigh.R", "Shin.R"])
        #expect(try place("Head", .head, in: skeleton).y == 24)
        #expect(try place("Forearm.L", .head, in: skeleton).y == 16)
        #expect(try place("Forearm.L", .head, in: skeleton).x == 6)
        #expect(try place("Thigh.R", .head, in: skeleton).y == 12)
        #expect(try place("Thigh.R", .head, in: skeleton).x == -2)
        #expect(skeleton.kind == .person)
    }

    @Test func armsThatReachOutStartAtTheBody() throws {
        let skeleton = Body.fitted(.person, Body.reaching)
        #expect(try simd_distance(place("Arm.L", .head, in: skeleton), SIMD3(5, 22, 0)) < 0.6)
        #expect(try simd_distance(place("Arm.R", .tail, in: skeleton), SIMD3(-18, 22, 0)) < 0.6)
        // A plain box cannot bend, so it gets one bone.
        #expect(!names(skeleton).contains("Forearm.L") && names(skeleton).contains("Leg.L"))
    }

    @Test func aBigHeadDoesNotConfuseTheNeck() throws {
        let skeleton = Body.fitted(.person, Body.small)
        #expect(try place("Head", .head, in: skeleton).y == 11)
        #expect(try place("Leg.L", .head, in: skeleton).y == 4)
    }

    @Test(arguments: [Facing.front, .right, .back, .left]) func theFrontIsFoundFromTheFeet(facing: Facing) throws {
        // The sword reaches further than the arms and only exists on one side.
        let project = Body.armed(facing: facing, at: SIMD3(20, 0, 8)), skeleton = Body.fitted(.person, project)
        #expect(skeleton.facing == facing)
        let toes = try place("Foot.L", .tail, in: skeleton) - place("Foot.L", .head, in: skeleton)
        #expect(dot(simd_normalize(toes), facing.forward) > 0.8)
        let left = try place("Arm.L", .head, in: skeleton), right = try place("Arm.R", .head, in: skeleton)
        #expect(simd_distance((left - right), facing.side * 12) < 1e-3)
        #expect(simd_distance((left + right) / 2 * SIMD3(1, 0, 1), SIMD3(20, 0, 8)) < 0.6)
    }

    @Test func animalsKeepTheirHeadInFront() throws {
        for facing in [Facing.front, .right, .back, .left] {
            let skeleton = Body.fitted(.animal, Body.dog(facing: facing))
            #expect(skeleton.facing == facing)
            #expect(names(skeleton) == ["Body", "Head", "Tail", "Front Leg.L", "Front Leg.R", "Back Leg.L", "Back Leg.R"])
            #expect(try dot(place("Head", .tail, in: skeleton), facing.forward) > 15)
            #expect(try dot(place("Tail", .tail, in: skeleton), facing.forward) < -15)
        }
        let horse = Body.fitted(.animal, Body.horse)
        #expect(names(horse).isSuperset(of: ["Neck", "Tail", "Front Shin.L", "Back Shin.R"]))
        #expect(horse.kind == .animal)
    }

    @Test func birdsChainsAndThings() throws {
        let bird = Body.fitted(.bird, Body.bird)
        #expect(names(bird) == ["Body", "Head", "Wing.L", "Wing Tip.L", "Wing.R", "Wing Tip.R", "Tail", "Leg.L", "Leg.R"])
        #expect(try place("Wing Tip.L", .head, in: bird).x == 12)
        let snake = Body.fitted(.chain, Body.snake)
        #expect(snake.bones.count == 6 && snake.kind == .chain)
        for (bone, next) in zip(snake.bones, snake.bones.dropFirst()) { #expect(next.parent == bone.id && next.head == bone.tail) }
        // The head is thicker, so the chain starts there.
        #expect(snake.bones[0].head.z > snake.bones[5].tail.z)
        #expect(Body.fitted(.object, Body.grown).bones.count == 1)
        #expect(Skeleton.fitted(.person, to: [Mesh()], pixel: 1) == nil)
    }

    /// Any model gets a skeleton that can be used, even when it looks nothing like the kind that was picked.
    @Test(arguments: SkeletonKind.allCases) func everyKindSurvivesEveryShape(kind: SkeletonKind) {
        for body in Body.all {
            let skeleton = Body.fitted(kind, body.project)
            #expect(!skeleton.isEmpty)
            #expect(skeleton.bones.allSatisfy { $0.length > Skeleton.touchDistance && $0.head.x.isFinite && $0.tail.y.isFinite }, "\(kind) on \(body.name)")
        }
    }

    /// These limits are for builds without optimization, which are many times slower than the app.
    @Test func aModelWithManyTilesStaysQuick() throws {
        var project = Body.dense(tilesAlongSide: 24)
        #expect(project.layers[0].mesh.faces.count > 20_000)
        let clock = ContinuousClock()
        let fitting = clock.measure { project.skeleton = Body.fitted(.person, project) }
        let weighting = clock.measure { project.addMissingWeights() }
        var apart = Mesh()
        let cutting = clock.measure { apart = project.layers[0].mesh.takenApart() }
        let clip = try #require(Motion.walk.clip(named: "", skeleton: project.skeleton, meshes: project.layers.map(\.mesh)))
        let posing = clock.measure {
            for frame in 0..<100 { _ = project.skeleton.skinMatrices { clip.pose(of: .bone($0), at: Double(frame) / 5) } }
        } / 100
        print("TIME fitting \(fitting) weighting \(weighting) cutting \(cutting) posing \(posing)")
        #expect(!project.isMissingWeights && apart.faces.count >= project.layers[0].mesh.faces.count)
        #expect(fitting < .seconds(8) && weighting < .seconds(60) && cutting < .seconds(8) && posing < .milliseconds(8))
    }
}

struct RigidPartTests {
    /// Takes a ready made skeleton and the weights that come with it.
    static func rigged(_ project: Project, _ kind: SkeletonKind) -> Project {
        var project = project
        project.skeleton = Body.fitted(kind, project)
        project.addMissingWeights()
        return project
    }

    @Test func everyPartIsClosed() throws {
        let project = Self.rigged(Body.grown, .person), mesh = project.layers[0].mesh.takenApart()
        #expect(mesh.faces.count > project.layers[0].mesh.faces.count)
        for bone in project.skeleton.bones {
            let faces = mesh.faces.indices.filter { mesh.faces[$0].bone == Int32(bone.id) }
            #expect(!faces.isEmpty, "\(bone.name)")
            // Every edge is used once in each direction, so nobody can look inside.
            var sides: [SIMD2<Int32>: Int] = [:]
            for face in faces {
                let corners = mesh.faces[face].indices
                for (a, b) in zip(corners, corners.dropFirst() + corners.prefix(1)) { sides[SIMD2(Int32(a), Int32(b)), default: 0] += 1 }
            }
            let open = sides.filter { $0.value != 1 || sides[SIMD2($0.key.y, $0.key.x)] != 1 }
            #expect(open.isEmpty, "\(bone.name) \(open.map { "\(mesh.position(Int($0.key.x)) / Figure.pixel) \(mesh.position(Int($0.key.y)) / Figure.pixel) \($0.value)" })")
        }
    }

    @Test func theModelItselfStaysWhole() {
        let project = Self.rigged(Body.grown, .person), before = Body.grown.layers[0].mesh
        #expect(project.layers[0].mesh.vertices.count == before.vertices.count)
        #expect(project.layers[0].mesh.faces.map(\.corners) == before.faces.map(\.corners))
        #expect(project.layers[0].mesh.faces.allSatisfy { $0.bone >= 0 })
    }

    @Test func separateBlocksAreNotCut() {
        let project = Self.rigged(Figure.project(), .person)
        #expect(project.layers[0].mesh.takenApart().faces.count == project.layers[0].mesh.faces.count)
    }

    @Test func coversShowTheTilesAroundThem() throws {
        let project = Self.rigged(Body.grown, .person), mesh = project.layers[0].mesh, apart = mesh.takenApart()
        let spine = try #require(project.skeleton.bones.first { $0.name == "Spine" }), shirt = Figure.tile(Body.shirt % 8, Body.shirt / 8)
        for face in apart.faces.dropFirst(mesh.faces.count) where face.bone == Int32(spine.id) {
            #expect((0..<face.count).allSatisfy { face.uv(at: $0).x >= shirt[0].x && face.uv(at: $0).x <= shirt[1].x && face.uv(at: $0).y >= shirt[2].y && face.uv(at: $0).y <= shirt[0].y })
        }
    }

    @Test func flatFiguresGetNoCovers() {
        var project = Project.starter()
        for row in 0..<4 {
            let y = Float(row)
            project.layers[0].mesh.setFace([SIMD3(0, y, 0), SIMD3(1, y, 0), SIMD3(1, y + 1, 0), SIMD3(0, y + 1, 0)], uv: Figure.unit, sheet: project.sheets[0].id)
        }
        let lower = project.skeleton.add(parent: nil, head: SIMD3(0.5, 0, 0), tail: SIMD3(0.5, 2, 0))
        project.skeleton.add(parent: lower, head: SIMD3(0.5, 2, 0), tail: SIMD3(0.5, 4, 0))
        project.addMissingWeights()
        #expect(project.layers[0].mesh.faces.map(\.bone) == [0, 0, 1, 1])
        #expect(project.layers[0].mesh.takenApart().faces.count == 4)
    }

    @Test func aSwordFollowsTheHandThatHoldsIt() throws {
        let project = Self.rigged(Body.armed(), .person), hand = try #require(project.skeleton.bones.first { $0.name == "Arm.R" })
        #expect(project.layers[0].mesh.faces.suffix(6).allSatisfy { $0.bone == Int32(hand.id) })
    }

    @Test func newTilesGetWeightsAndPaintedOnesKeepTheirs() throws {
        var project = Self.rigged(Figure.project(), .person)
        #expect(!project.isMissingWeights)
        let head = try #require(project.skeleton.bones.first { $0.name == "Head" })
        project.layers[0].mesh.updateFaces { if $0 == 0 { $1.bone = 0 } }
        project.skeleton.isPainted = true
        project.layers.append(ModelLayer(name: "Hat"))
        project.layers[1].mesh = Figure.box(SIMD3(-3, 33, -3), SIMD3(3, 36, 3), sheet: project.sheets[0].id)
        #expect(project.isMissingWeights)
        project.addMissingWeights()
        #expect(project.layers[1].mesh.faces.allSatisfy { $0.bone == Int32(head.id) })
        #expect(project.layers[0].mesh.faces[0].bone == 0)
        // The ground below a character has nothing to do with its feet.
        project.layers[1].ignoresBones = true
        project.apply(project.solvedWeights(), for: project.layers, onlyMissing: false)
        #expect(!project.layers[1].mesh.hasWeights && !project.isMissingWeights)
    }

    @Test func oldRigsStayAsTheyWere() {
        var project = Humanoid.project()
        project.layers.append(ModelLayer(name: "Ground"))
        project.layers[1].mesh = Figure.box(SIMD3(-30, -2, -30), SIMD3(30, 0, 30), sheet: project.sheets[0].id)
        #expect(project.weightStyle == .smooth && project.keepsWeights && !project.isMissingWeights)
    }

    @Test func bonesOfTilesAreSaved() throws {
        let project = Self.rigged(Body.grown, .person)
        let copy = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(copy.layers[0].mesh.faces.map(\.bone) == project.layers[0].mesh.faces.map(\.bone))
        #expect(copy.skeleton == project.skeleton)
    }
}

struct MotionTests {
    /// The same models with their parts pulled away from each other, to see how the cuts are covered.
    @MainActor @Test func cuts() throws {
        var pictures: [PixelImage?] = []
        for body in Body.all.prefix(3) {
            var project = RigidPartTests.rigged(body.project, body.kind)
            project.layers[0].mesh = project.layers[0].mesh.takenApart()
            let bounds = project.bounds!, middle = (bounds.min + bounds.max) / 2
            for yaw in [Float(0.6), -2.2] {
                pictures.append(Body.picture(project, yaw: yaw, pitch: yaw > 0 ? 0.35 : -0.3, zoom: 0.75, showsBones: false, size: 600) { frame in
                    frame.bones = project.skeleton.bones.map { bone in simd_float4x4(translation: ((bone.head + bone.tail) / 2 - middle) * 0.45) }
                })
            }
        }
        try Body.save("cuts", pictures, columns: 2)
    }

    private func clip(_ motion: Motion, _ project: Project) throws -> Clip {
        try #require(motion.clip(named: "Test", skeleton: project.skeleton, meshes: project.layers.map(\.mesh)))
    }

    /// Every motion of every body as rows of pictures.
    @MainActor @Test(arguments: Body.all.indices) func pictures(index: Int) throws {
        let body = Body.all[index]
        var project = RigidPartTests.rigged(body.project, body.kind)
        project.layers[0].mesh = project.layers[0].mesh.takenApart()
        var pictures: [PixelImage?] = []
        for motion in Motion.all(for: body.kind) {
            let clip = try clip(motion, project)
            for step in 0..<8 {
                let time = Double(clip.frameCount) * Double(step) / (clip.loops ? 8 : 7)
                pictures.append(Body.picture(project, yaw: motion == .attack ? -0.7 : 0.7, pitch: 0.2, zoom: 0.85, showsBones: false, size: 250) { frame in
                    frame.apply { clip.pose(of: $0, at: time) }
                    frame.overlay.showsGrid = true
                    frame.plane.orientation = .floor
                })
            }
        }
        try Body.save("motion-\(body.name)", pictures, columns: 8)
    }

    @Test(arguments: Body.all.indices) func clipsStartAndEndWell(index: Int) throws {
        let body = Body.all[index], project = RigidPartTests.rigged(body.project, body.kind)
        #expect(project.skeleton.kind == body.kind)
        for motion in Motion.all(for: body.kind) {
            let clip = try clip(motion, project)
            #expect(!clip.tracks.isEmpty)
            for track in clip.tracks {
                #expect(track.key(at: 0) != nil && track.keys.allSatisfy { (0...clip.frameCount).contains($0.frame) })
                if clip.loops {
                    // The last frame of a loop is the first one again.
                    let end = track.pose(at: Double(clip.frameCount), loop: clip.frameCount)
                    #expect(motion == .spin || end.matches(track.pose(at: 0, loop: clip.frameCount)), "\(body.name) \(motion)")
                } else if ![.pop, .fall, .sit].contains(motion) {
                    // It ends the way it begins, so that it can follow any other clip.
                    let turn = abs(dot(track.keys.last!.pose.rotation.vector, track.keys[0].pose.rotation.vector))
                    #expect(turn > 0.995 && simd_distance(track.keys.last!.pose.translation, track.keys[0].pose.translation) < 0.02, "\(body.name) \(motion)")
                }
                // Few enough keys to work with.
                #expect(track.keys.count <= max(clip.frameCount * 2 / 3, 10), "\(body.name) \(motion) \(track.keys.count)")
            }
        }
    }

    /// How far the lowest point of the model is above the ground at a time, in pixels.
    private func height(_ project: Project, _ clip: Clip, _ time: Double) -> Float {
        let matrices = project.skeleton.skinMatrices { clip.pose(of: .bone($0), at: time) }
        let bones = Dictionary(uniqueKeysWithValues: zip(project.skeleton.bones.map { Int32($0.id) }, matrices))
        return project.layers.map { $0.mesh.takenApart().posed(bones, layer: .identity).bounds!.min.y }.min()! / Figure.pixel
    }

    @Test(arguments: Body.all.indices) func feetStayOnTheGround(index: Int) throws {
        let body = Body.all[index], project = RigidPartTests.rigged(body.project, body.kind)
        guard [.person, .animal].contains(body.kind) else { return }
        let size = project.bounds!.max.y / Figure.pixel
        for motion in [Motion.idle, .walk, .attack] {
            let clip = try clip(motion, project)
            for frame in 0...clip.frameCount {
                let gap = height(project, clip, Double(frame))
                #expect(abs(gap) < size * 0.045, "\(body.name) \(motion) at \(frame): \(gap)")
            }
        }
        let jump = try clip(.jump, project)
        #expect((0...jump.frameCount).map { height(project, jump, Double($0)) }.max()! > size * 0.15)
    }

    /// What a puppet does over a round, a hundred times: how high its body is, and where its left foot touches the ground.
    private func act(_ index: Int, _ motion: Motion, stands ground: Float = 0.3) -> (hips: [Float], contact: [Float]) {
        let body = Body.all[index], project = RigidPartTests.rigged(body.project, body.kind)
        var puppet = Puppet(skeleton: project.skeleton, places: project.layers.flatMap { $0.mesh.vertices.map(\.position) }), hips: [Float] = [], contact: [Float] = []
        for step in 0..<100 {
            let phase = Float(step) / 100
            puppet.rest()
            switch (body.kind, motion) {
            case (.person, .run): puppet.personRun(phase)
            case (.person, _): puppet.personWalk(phase)
            case (.animal, _): puppet.animalWalk(phase)
            default: puppet.birdWalk(phase)
            }
            let skeleton = puppet.skeleton, matrices = Dictionary(uniqueKeysWithValues: zip(skeleton.bones.map(\.id), skeleton.skinMatrices { puppet.poses[$0] ?? .rest }))
            hips.append(matrices[puppet.root!.id]!.transform(point: puppet.root!.head).y / puppet.height)
            guard phase > 0.01, phase < ground - 0.01 else { continue }
            let leg = puppet.legs.first { $0.isLeft }!, matrix = matrices[(leg.foot ?? leg.bones.last!).id]!
            let low = leg.sole.min { matrix.transform(point: $0).y < matrix.transform(point: $1).y }!
            contact.append(dot(matrix.transform(point: low) - low, puppet.forward) / puppet.height)
        }
        return (hips, contact)
    }

    @Test(arguments: Body.all.indices) func nobodyDropsWhenAFootLands(index: Int) {
        let body = Body.all[index]
        guard [.person, .animal, .bird].contains(body.kind) else { return }
        for motion in body.kind == .person ? [Motion.walk, .run] : [.walk] {
            let hips = act(index, motion).hips
            let steepest = zip(hips, hips.dropFirst() + [hips[0]]).map { abs($0 - $1) }.max()!
            #expect(steepest < 0.018, "\(body.name) \(motion): \(steepest)")
        }
    }

    /// The ground goes by at one pace, so a foot that stands on it has to do the same, also while it rolls over its toes.
    @Test(arguments: [(Motion.walk, Float(0.54)), (.run, 0.36)]) func feetKeepUpWithTheGround(motion: Motion, ground: Float) {
        let contact = act(Body.all.firstIndex { $0.name == "humanoid" }!, motion, stands: ground).contact
        let steps: [Float] = zip(contact, contact.dropFirst()).map { $1 - $0 }
        let pace = steps.reduce(0, +) / Float(steps.count), uneven = steps.map { abs($0 - pace) }.max()!
        #expect(pace < 0 && uneven < -pace * 0.02)
    }

    @Test(arguments: Body.all.indices) func nobodyKneelsWhileStanding(index: Int) throws {
        let body = Body.all[index], project = RigidPartTests.rigged(body.project, body.kind)
        guard [.person, .animal, .bird].contains(body.kind) else { return }
        let idle = try clip(.idle, project)
        for bone in project.skeleton.bones where [.shin, .frontShin].contains(bone.role) {
            for frame in 0...idle.frameCount {
                let angle = idle.pose(of: .bone(bone.id), at: Double(frame)).rotation.angle * 180 / .pi
                #expect(min(angle, 360 - angle) < 6, "\(body.name) \(bone.name) at \(frame): \(angle)")
            }
        }
    }

    @Test func theFinderGoesOnBesideAPlaceThatHasNoRoom() {
        // A jerk on an odd frame cannot be caught by keys on even frames, but the slow swing around it can.
        let poses = (0...24).map { frame in
            Pose(rotation: simd_quatf(angle: (frame == 7 ? 1.2 : 0) + 0.8 * cos(Float(frame) / 24 * 4 * .pi), axis: .up))
        }
        let finder = KeyFinder(poses: poses, loops: true, step: 2, turn: 2, distance: 0.01)
        var track = Track(target: .bone(0))
        finder.keys().forEach { track.setKey($0) }
        #expect(track.keys.allSatisfy { $0.frame.isMultiple(of: 2) } && track.keys.count < 13)
        for frame in 0...24 where frame != 7 {
            #expect(abs(dot(track.pose(at: Double(frame), loop: 24).rotation.vector, poses[frame].rotation.vector)) > cos(2.6 / 2 * .pi / 180), "\(frame)")
        }
    }

    /// Keys land on whole frames, and feet may not slip or sink because of that.
    @Test(arguments: [15, 17, 31, 36, 48, 71]) func feetStayOnTheGroundAtAnyLength(length: Int) throws {
        for (body, kind) in [(Body.grown, SkeletonKind.person), (Body.dog(), .animal)] {
            let project = RigidPartTests.rigged(body, kind), size = project.bounds!.max.y / Figure.pixel
            let result = try clip(.walk, project).resized(to: length, keysFollow: true)
            #expect(result.limit == nil && result.clip.frameCount == length)
            for frame in 0...length {
                let gap = height(project, result.clip, Double(frame))
                #expect(abs(gap) < size * 0.05, "\(kind) with \(length) frames at \(frame): \(gap)")
            }
        }
    }

    /// Fast motion has keys on neighboring frames. It still has to get shorter, and nobody may sink into the ground for it.
    @Test(arguments: Body.all.indices) func everyClipGetsShorter(index: Int) throws {
        let body = Body.all[index], project = RigidPartTests.rigged(body.project, body.kind), size = project.bounds!.max.y / Figure.pixel
        for motion in Motion.all(for: body.kind) {
            let clip = try clip(motion, project), half = clip.retimed([], by: 0.5)
            #expect(Double(half.length) < Double(clip.frameCount) * 0.87, "\(body.name) \(motion): \(half.length) of \(clip.frameCount)")
            #expect(half.clip.allKeys.count == clip.allKeys.count)
            // Whoever falls or sits down touches the ground with everything, so with half of the keys something goes a little deeper.
            guard [.person, .animal, .bird].contains(body.kind), ![.fall, .sit].contains(motion) else { continue }
            func deepest(_ clip: Clip) -> Float { (0...clip.frameCount * 2).map { -height(project, clip, Double($0) / 2) }.max()! }
            #expect(deepest(half.clip) < deepest(clip) + size * 0.025, "\(body.name) \(motion)")
        }
    }

    /// Somebody who looks from either side sees the hand, and not a big head in front of it.
    @Test func everyoneCanSeeAWavingHand() throws {
        var projects = Body.all.filter { $0.kind == .person && $0.name != "armed-side" }.map { (name: $0.name, project: RigidPartTests.rigged($0.project, .person)) }
        projects.append(("hero", try #require(StarterScene.hero.open())))
        for (name, project) in projects {
            let skeleton = project.skeleton, clip = try clip(.wave, project), arm = try #require(skeleton.withRoles.bone(.upperArm, isLeft: true))
            let hand = try #require(skeleton.descendants(of: arm.id).last.flatMap(skeleton.bone) ?? skeleton.bone(arm.id))
            for frame in stride(from: 14.0, through: 34, by: 4) {
                let matrices = Dictionary(uniqueKeysWithValues: zip(skeleton.bones.map(\.id), skeleton.skinMatrices { clip.pose(of: .bone($0), at: frame) }))
                let bones = Dictionary(uniqueKeysWithValues: matrices.map { (Int32($0.key), $0.value) }), place = matrices[hand.id]!.transform(point: hand.tail)
                for yaw in [Float(-0.6), 0.6] {
                    let back = SIMD3<Float>(sin(yaw), 0, cos(yaw)), ray = Ray(origin: place + back * 20, direction: -back)
                    let nearest = project.layers.compactMap { $0.mesh.takenApart().posed(bones, layer: .identity).hit(ray)?.distance }.min() ?? .infinity
                    #expect(nearest > 20 - 6 * Figure.pixel, "\(name) at \(frame) from \(yaw): \((20 - nearest) / Figure.pixel)")
                }
            }
        }
    }

    /// He is the first one that people try this with. His run is over in 16 frames and has no time to give away.
    @Test(arguments: ["Idle", "Walk", "Jump", "Strike"]) func theHeroGetsShorterToo(name: String) throws {
        let clip = try #require(StarterScene.hero.open()?.clips.first { $0.name == name }), half = clip.retimed([], by: 0.5)
        #expect(Double(half.length) < Double(clip.frameCount) * 0.85 && half.clip.allKeys.count == clip.allKeys.count)
    }

    @Test func turnedModelsMoveTheSameWay() throws {
        let front = RigidPartTests.rigged(Body.dog(), .animal), side = RigidPartTests.rigged(Body.dog(facing: .right), .animal)
        let a = try clip(.walk, front), b = try clip(.walk, side)
        let names = front.skeleton.bones.map(\.name)
        for name in names {
            let first = Humanoid.bone(name, in: front), second = Humanoid.bone(name, in: side)
            for frame in stride(from: 0.0, to: 28, by: 4) {
                let turn = Facing.right.turn, pose = a.pose(of: first, at: frame), other = b.pose(of: second, at: frame)
                #expect(simd_distance(turn.act(pose.translation), other.translation) < 0.02)
                #expect(abs(dot((turn * pose.rotation * turn.inverse).vector, other.rotation.vector)) > 0.999)
            }
        }
    }

    @Test func handMadeSkeletonsMoveByTheirNames() throws {
        let project = Humanoid.project()
        #expect(project.skeleton.withRoles.kind == .person)
        let walk = try clip(.walk, project)
        #expect(walk.track(Humanoid.bone("Thigh.L", in: project)) != nil && walk.track(Humanoid.bone("Foot.R", in: project)) != nil)
        #expect(Motion.fly.clip(named: "", skeleton: project.skeleton, meshes: []) == nil)
    }
}
