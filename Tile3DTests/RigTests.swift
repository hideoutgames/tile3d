import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// A blocky figure, 32 pixels tall, that faces positive z.
struct Figure {
    enum Part: String, CaseIterable {
        case head, body, armL, armR, legL, legR

        /// Corners in pixels.
        var box: (min: SIMD3<Float>, max: SIMD3<Float>) {
            switch self {
            case .head: (SIMD3(-4, 24, -4), SIMD3(4, 32, 4))
            case .body: (SIMD3(-4, 12, -2), SIMD3(4, 24, 2))
            case .armL: (SIMD3(4, 12, -2), SIMD3(8, 24, 2))
            case .armR: (SIMD3(-8, 12, -2), SIMD3(-4, 24, 2))
            case .legL: (SIMD3(0, 0, -2), SIMD3(4, 12, 2))
            case .legR: (SIMD3(-4, 0, -2), SIMD3(0, 12, 2))
            }
        }

        var bone: String {
            switch self {
            case .head: "Head"
            case .body: "Spine"
            case .armL: "Arm.L"
            case .armR: "Arm.R"
            case .legL: "Leg.L"
            case .legR: "Leg.R"
            }
        }
    }

    static let pixel: Float = 1 / 16

    /// A closed box with `rows` rows of tiles from bottom to top.
    static func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>, rows: Int = 1, sheet: UUID, uv: (BlockSide) -> [SIMD2<Float>] = { _ in unit }) -> Mesh {
        var mesh = Mesh()
        for row in 0..<rows {
            for side in BlockSide.allCases where (side != .bottom || row == 0) && (side != .top || row == rows - 1) {
                let points = side.corners.map { corner -> SIMD3<Float> in
                    var point = low + (high - low) * corner
                    point.y = low.y + (high.y - low.y) * (Float(row) + corner.y) / Float(rows)
                    return point * pixel
                }
                mesh.setFace(points, uv: uv(side), sheet: sheet)
            }
        }
        return mesh
    }

    static let unit: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)]

    static var skeleton: Skeleton {
        var skeleton = Skeleton()
        func add(_ name: String, _ parent: Int?, _ head: SIMD3<Float>, _ tail: SIMD3<Float>) -> Int {
            skeleton.add(name: name, parent: parent, head: head * pixel, tail: tail * pixel)
        }
        let spine = add("Spine", nil, SIMD3(0, 12, 0), SIMD3(0, 24, 0))
        _ = add("Head", spine, SIMD3(0, 24, 0), SIMD3(0, 32, 0))
        for (side, x) in [("L", Float(1)), ("R", -1)] {
            _ = add("Arm.\(side)", spine, SIMD3(6 * x, 23, 0), SIMD3(6 * x, 12, 0))
            _ = add("Leg.\(side)", spine, SIMD3(2 * x, 12, 0), SIMD3(2 * x, 0, 0))
        }
        return skeleton
    }

    static func tile(_ column: Int, _ row: Int) -> [SIMD2<Float>] { unit.map { $0 + SIMD2(Float(column), Float(row)) * 16 } }

    /// All parts in one layer. They touch, but share no points.
    static func project(rigged: Bool = false, rows: Int = 1) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        let tiles: [Part: [SIMD2<Float>]] = [
            .head: tile(3, 1), .body: tile(0, 2), .armL: tile(3, 1), .armR: tile(3, 1), .legL: tile(0, 4), .legR: tile(0, 4)
        ]
        for part in Part.allCases {
            project.layers[0].mesh.append(box(part.box.min, part.box.max, rows: rows, sheet: sheet) { _ in tiles[part]! })
        }
        if rigged { project.skeleton = skeleton }
        return project
    }
}

private func weights(_ project: Project, _ style: WeightStyle) -> [[AutoWeights.Influence]] {
    AutoWeights(skeleton: project.skeleton, style: style, pixel: Figure.pixel).results(for: project.layers.map(\.mesh)).map(\.vertices)
}

private extension AutoWeights.Influence {
    func weight(of bone: Int) -> Float { (0..<4).first { bones[$0] == Int32(bone) }.map { weights[$0] } ?? 0 }
}

struct SkeletonEditingTests {
    @Test func jointsThatTouchMoveTogether() {
        var skeleton = Skeleton()
        let upper = skeleton.add(parent: nil, head: .zero, tail: .up)
        let lower = skeleton.add(parent: upper, head: .up, tail: .up * 2)
        let other = skeleton.add(parent: nil, head: .up, tail: .right)
        let joints = skeleton.joints(touching: Joint(bone: lower, end: .head))
        #expect(joints == [Joint(bone: upper, end: .tail), Joint(bone: lower, end: .head)])
        skeleton.place(Dictionary(uniqueKeysWithValues: joints.map { ($0, SIMD3(1, 1, 0)) }))
        #expect(skeleton.bone(upper)?.tail == SIMD3(1, 1, 0))
        #expect(skeleton.bone(lower)?.head == SIMD3(1, 1, 0))
        #expect(skeleton.bone(other)?.head == .up)
    }

    @Test func aBoneNeverLosesItsLength() {
        var skeleton = Skeleton()
        let bone = skeleton.add(parent: nil, head: .zero, tail: .up)
        let hasMoved = skeleton.place([Joint(bone: bone, end: .tail): .zero])
        #expect(!hasMoved)
        #expect(skeleton.bone(bone)?.tail == .up)
    }

    @Test func mirroringBuildsTheOtherSide() throws {
        var skeleton = Skeleton()
        let spine = skeleton.add(name: "Spine", parent: nil, head: .zero, tail: .up)
        let arm = skeleton.add(name: "Arm", parent: spine, head: SIMD3(1, 1, 0), tail: SIMD3(2, 1, 0))
        let hand = skeleton.add(name: "Hand", parent: arm, head: SIMD3(2, 1, 0), tail: SIMD3(3, 1, 0.5))
        let match = skeleton.mirror(arm)
        let twin = try #require(match)
        #expect(skeleton.bone(arm)?.name == "Arm.L")
        #expect(skeleton.bone(hand)?.name == "Hand.L")
        #expect(skeleton.bone(twin)?.name == "Arm.R")
        #expect(skeleton.bone(twin)?.parent == spine)
        #expect(skeleton.bones.count == 5)
        let other = try #require(skeleton.bones.first { $0.name == "Hand.R" })
        #expect(other.parent == twin)
        #expect(other.tail == SIMD3(-3, 1, 0.5))

        // Mirroring again after an edit updates the pair and adds nothing.
        skeleton.update(hand) { $0.tail = SIMD3(3, 2, 0) }
        skeleton.mirror(arm)
        #expect(skeleton.bones.count == 5)
        #expect(skeleton.bone(other.id)?.tail == SIMD3(-3, 2, 0))

        // From the middle, both sides already exist and nothing is doubled.
        skeleton.mirror(spine)
        #expect(skeleton.bones.count == 5)
        #expect(skeleton.canMirror(spine))
    }

    @Test func bonesInTheMiddleHaveNoOtherSide() {
        var skeleton = Skeleton()
        let spine = skeleton.add(name: "Spine", parent: nil, head: .zero, tail: .up)
        #expect(!skeleton.canMirror(spine))
    }

    @Test func removingABoneHandsItsWeightsToTheParent() {
        var project = Figure.project(rigged: true)
        let bones = project.skeleton.bones
        let spine = bones[0].id, head = bones[1].id
        project.layers[0].mesh.updateVertices([0]) { $1.setWeight(1, of: head) }
        project.layers[0].mesh.updateVertices([1]) { _, vertex in
            vertex.setWeight(1, of: spine)
            vertex.setWeight(0.25, of: head)
        }
        project.removeBone(head)
        #expect(project.skeleton.bones.count == bones.count - 1)
        #expect(project.layers[0].mesh.vertices[0].weight(of: spine) == 1)
        #expect(abs(project.layers[0].mesh.vertices[1].weight(of: spine) - 1) < 1e-5)
    }
}

struct RigPickingTests {
    private let camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0, distance: 8)
    private let size = CGSize(width: 1000, height: 800)

    @Test func jointsLandInTheMiddleOfAPart() throws {
        let project = Figure.project()
        // A little beside the middle of the left leg.
        let point = try #require(camera.project(SIMD3(2.6, 6, 2) * Figure.pixel, in: size))
        let hit = try #require(VolumeHit(camera.ray(through: point, in: size), layers: project.layers))
        #expect(hit.piece.count == 6)
        let joint = hit.joint(in: project.layers[0].mesh, camera: camera, reach: 0.1, step: Figure.pixel)
        #expect(simd_distance(joint, SIMD3(2, 6, 0) * Figure.pixel) < 1e-4)
    }

    @Test func aTapNearAnEdgeStillFindsTheRightDepth() throws {
        let project = Figure.project()
        let camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.5, pitch: 0.3, distance: 6)
        // Close to the lower front edge of the head, where the finger only cuts a corner.
        let finger = try #require(camera.project(SIMD3(0, 24.3, 4) * Figure.pixel, in: size))
        let hit = try #require(VolumeHit(camera.ray(through: finger, in: size), layers: project.layers))
        let joint = hit.joint(in: project.layers[0].mesh, camera: camera, reach: 0.1, step: Figure.pixel)
        #expect(simd_distance(joint, SIMD3(0, 24, 0) * Figure.pixel) < 1e-4)
    }

    @Test func thinTilesTakeTheJointOnTheirSurface() throws {
        var layer = ModelLayer(name: "")
        layer.mesh.setFace([SIMD3(-1, 0, 0.5), SIMD3(1, 0, 0.5), SIMD3(1, 2, 0.5), SIMD3(-1, 2, 0.5)], uv: Figure.unit, sheet: UUID())
        let hit = try #require(VolumeHit(Ray(origin: SIMD3(0.5, 1, 5), direction: -.forward), layers: [layer]))
        #expect(hit.far == nil)
        #expect(hit.joint(in: layer.mesh, camera: camera, reach: 0.1, step: 0) == SIMD3(0.5, 1, 0.5))
    }

    @Test func aTurnedTileDoesNotOpenAShape() throws {
        var layer = ModelLayer(name: "")
        layer.mesh = Figure.box(.zero, SIMD3(16, 16, 16), sheet: UUID())
        let back = try #require(layer.mesh.faces.indices.first { layer.mesh.normal(of: $0).z < -0.9 })
        layer.mesh.flip([back])
        let hit = try #require(VolumeHit(Ray(origin: SIMD3(0.3, 0.4, 5), direction: -.forward), layers: [layer]))
        #expect(abs(hit.middle.z - 0.5) < 1e-4)
    }

    @Test func fingersPickBonesAndJoints() throws {
        let skeleton = Figure.skeleton
        let spine = try #require(skeleton.bones.first)
        let middle = try #require(camera.project((spine.head + spine.tail) / 2, in: size))
        #expect(skeleton.pick(at: middle, camera: camera, size: size) == BoneSelection(bone: spine.id))
        // Where two bones meet, the parent comes first.
        let neck = try #require(camera.project(spine.tail, in: size))
        #expect(skeleton.pick(at: neck, camera: camera, size: size) == BoneSelection(bone: spine.id, part: .tail))
        #expect(skeleton.pickJoint(at: neck, camera: camera, size: size) == Joint(bone: spine.id, end: .tail))
        #expect(skeleton.pick(at: .zero, camera: camera, size: size) == nil)
    }
}

struct AutoWeightTests {
    private func bone(_ name: String, in project: Project) -> Int { project.skeleton.bones.first { $0.name == name }!.id }

    @Test(arguments: [1, 3]) func everyBlockFollowsItsOwnBone(rows: Int) {
        let project = Figure.project(rigged: true, rows: rows)
        let result = weights(project, .rigid)[0]
        let count = project.layers[0].mesh.vertices.count / Figure.Part.allCases.count
        for (index, part) in Figure.Part.allCases.enumerated() {
            for vertex in index * count..<(index + 1) * count {
                #expect(result[vertex].weight(of: bone(part.bone, in: project)) == 1, "\(part)")
            }
        }
    }

    /// Hips and two legs that share points at the top, with a gap of two pixels between the legs.
    private func trousers() -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        var mesh = Mesh()
        func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>, skipping: Set<BlockSide>, rows: Int = 1) {
            for row in 0..<rows {
                for side in BlockSide.allCases where !skipping.contains(side) && !(side == .bottom && row > 0) && !(side == .top && row < rows - 1) {
                    mesh.setFace(side.corners.map { corner in
                        var point = low + (high - low) * corner
                        point.y = low.y + (high.y - low.y) * (Float(row) + corner.y) / Float(rows)
                        return point * Figure.pixel
                    }, uv: Figure.unit, sheet: sheet)
                }
            }
        }
        box(SIMD3(1, 0, -2), SIMD3(5, 12, 2), skipping: [.top], rows: 4)
        box(SIMD3(-5, 0, -2), SIMD3(-1, 12, 2), skipping: [.top], rows: 4)
        box(SIMD3(1, 12, -2), SIMD3(5, 16, 2), skipping: [.bottom, .left])
        box(SIMD3(-1, 12, -2), SIMD3(1, 16, 2), skipping: [.left, .right])
        box(SIMD3(-5, 12, -2), SIMD3(-1, 16, 2), skipping: [.bottom, .right])
        project.layers[0].mesh = mesh
        func add(_ name: String, _ parent: Int?, _ head: SIMD3<Float>, _ tail: SIMD3<Float>) -> Int {
            project.skeleton.add(name: name, parent: parent, head: head * Figure.pixel, tail: tail * Figure.pixel)
        }
        let hips = add("Hips", nil, SIMD3(0, 12, 0), SIMD3(0, 16, 0))
        for (side, x) in [("L", Float(3)), ("R", -3)] {
            let thigh = add("Thigh.\(side)", hips, SIMD3(x, 12, 0), SIMD3(x, 6, 0))
            _ = add("Shin.\(side)", thigh, SIMD3(x, 6, 0), SIMD3(x, 0, 0))
        }
        return project
    }

    @Test(arguments: [WeightStyle.rigid, .smooth]) func aLegNeverGrabsTheOtherLeg(style: WeightStyle) {
        let project = trousers()
        let mesh = project.layers[0].mesh
        #expect(mesh.pieces.count == 1)
        for (vertex, influence) in zip(mesh.vertices, weights(project, style)[0]) {
            #expect(abs(influence.weights.sum() - 1) < 1e-4)
            guard vertex.position.y < 11 * Figure.pixel else { continue }
            let other = vertex.position.x > 0 ? "R" : "L"
            #expect(influence.weight(of: bone("Thigh.\(other)", in: project)) == 0)
            #expect(influence.weight(of: bone("Shin.\(other)", in: project)) == 0)
        }
    }

    @Test func smoothWeightsBlendOnlyNearTheJoint() throws {
        let project = trousers()
        let mesh = project.layers[0].mesh, result = weights(project, .smooth)[0]
        let thigh = bone("Thigh.L", in: project), shin = bone("Shin.L", in: project)
        let knee = try #require(mesh.vertex(at: SIMD3(5, 6, 2) * Figure.pixel))
        #expect(abs(result[knee].weight(of: thigh) - 0.5) < 0.01)
        #expect(abs(result[knee].weight(of: shin) - 0.5) < 0.01)
        let foot = try #require(mesh.vertex(at: SIMD3(5, 0, 2) * Figure.pixel))
        #expect(result[foot].weight(of: shin) == 1)
    }

    @Test func smoothBlocksThatMeetAtAJointStayTogether() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh = Figure.box(SIMD3(-2, 8, -2), SIMD3(2, 16, 2), sheet: sheet)
        project.layers.append(ModelLayer(name: "Lower"))
        project.layers[1].mesh = Figure.box(SIMD3(-2, 0, -2), SIMD3(2, 8, 2), sheet: sheet)
        let upper = project.skeleton.add(parent: nil, head: .up, tail: .up * 0.5)
        let lower = project.skeleton.add(parent: upper, head: .up * 0.5, tail: .zero)
        let smooth = weights(project, .smooth), rigid = weights(project, .rigid)
        for (layer, own) in [(0, upper), (1, lower)] {
            for (index, vertex) in project.layers[layer].mesh.vertices.enumerated() {
                #expect(rigid[layer][index].weight(of: own) == 1)
                #expect(abs(smooth[layer][index].weight(of: own) - (vertex.position.y == 0.5 ? 0.5 : 1)) < 0.01)
            }
        }
    }

    @Test func aShoulderBoneDoesNotSplitTheArm() {
        var project = Figure.project(rigged: true, rows: 3)
        let spine = bone("Spine", in: project), arm = bone("Arm.L", in: project)
        let shoulder = project.skeleton.add(name: "Shoulder.L", parent: spine, head: SIMD3(0, 22, 0) * Figure.pixel, tail: SIMD3(6, 20, 0) * Figure.pixel)
        project.skeleton.place([Joint(bone: arm, end: .head): SIMD3(6, 20, 0) * Figure.pixel])
        project.skeleton.setParent(of: arm, to: shoulder)
        let result = weights(project, .rigid)[0]
        let count = project.layers[0].mesh.vertices.count / Figure.Part.allCases.count
        for vertex in 2 * count..<3 * count { #expect(result[vertex].weight(of: arm) == 1) }
    }

    @Test func anArmBesideTheBodyLeavesTheBodyAlone() {
        let project = Figure.project(rigged: true, rows: 3)
        let result = weights(project, .smooth)[0]
        let arms = [bone("Arm.L", in: project), bone("Arm.R", in: project)]
        let count = project.layers[0].mesh.vertices.count / Figure.Part.allCases.count
        for vertex in count..<2 * count {
            #expect(arms.allSatisfy { result[vertex].weight(of: $0) == 0 })
        }
    }

    @Test func thingsWithoutABoneFollowTheClosestOne() {
        var project = Figure.project(rigged: true)
        project.layers.append(ModelLayer(name: "Hat"))
        project.layers[1].mesh = Figure.box(SIMD3(-3, 33, -3), SIMD3(3, 36, 3), rows: 3, sheet: project.sheets[0].id)
        for style in [WeightStyle.rigid, .smooth] {
            let hat = weights(project, style)[1]
            #expect(hat.allSatisfy { $0.weight(of: bone("Head", in: project)) == 1 })
        }
    }

    @Test func flatFiguresBendAtTheirJoints() {
        var project = Project.starter()
        for row in 0..<4 {
            let y = Float(row)
            project.layers[0].mesh.setFace(
                [SIMD3(0, y, 0), SIMD3(1, y, 0), SIMD3(1, y + 1, 0), SIMD3(0, y + 1, 0)], uv: Figure.unit, sheet: project.sheets[0].id)
        }
        let lower = project.skeleton.add(parent: nil, head: SIMD3(0.5, 0, 0), tail: SIMD3(0.5, 2, 0))
        let upper = project.skeleton.add(parent: lower, head: SIMD3(0.5, 2, 0), tail: SIMD3(0.5, 4, 0))
        for (vertex, influence) in zip(project.layers[0].mesh.vertices, weights(project, .rigid)[0]) {
            #expect(influence.weight(of: vertex.position.y > 2 ? upper : lower) == 1)
        }
    }
}

struct WeightBrushTests {
    private func strip() -> Mesh {
        var mesh = Mesh()
        for x in 0..<8 {
            let x = Float(x) / 4
            mesh.setFace([SIMD3(x, 0, 0), SIMD3(x + 0.25, 0, 0), SIMD3(x + 0.25, 0.25, 0), SIMD3(x, 0.25, 0)], uv: Figure.unit, sheet: UUID())
        }
        return mesh
    }

    private var skeleton: Skeleton {
        var skeleton = Skeleton()
        skeleton.add(parent: nil, head: .zero, tail: .right)
        skeleton.add(parent: 0, head: .right, tail: .right * 2)
        return skeleton
    }

    @Test func theBrushFadesTowardItsRim() {
        let brush = WeightBrush(mode: .add, bone: 0, radius: 2, strength: 1)
        #expect(brush.falloff(0) == 1)
        #expect(brush.falloff(2) == 0)
        #expect(brush.falloff(5) == 0)
        #expect(brush.falloff(0.5) > brush.falloff(1))
    }

    @Test func dabsAreEvenlySpacedForAnyEventRate() {
        func samples(_ steps: Int) -> [StrokePath.Sample] {
            var path = StrokePath(spacing: 7)
            return (0...steps).flatMap { step in
                let t = CGFloat(step) / CGFloat(steps)
                return path.add(CGPoint(x: 100 * t, y: 40 * t), pressure: Float(t))
            }
        }
        let few = samples(3), many = samples(240)
        #expect(few.count == many.count)
        for (a, b) in zip(few, many) {
            #expect(hypot(a.point.x - b.point.x, a.point.y - b.point.y) < 0.01)
            #expect(abs(a.pressure - b.pressure) < 0.001)
        }
    }

    private func dab(at place: SIMD3<Float>, in mesh: Mesh, radius: Float) throws -> WeightBrush.Dab {
        var layer = ModelLayer(name: "")
        layer.mesh = mesh
        let hit = try #require(VolumeHit(Ray(origin: place + .forward, direction: -.forward), layers: [layer]))
        return WeightBrush.Dab(hit, in: mesh, radius: radius)
    }

    @Test func paintingMovesWeightBetweenBones() throws {
        var mesh = strip()
        mesh.updateVertices(mesh.vertices.indices) { $1.setWeight(1, of: 0) }
        let near = try #require(mesh.vertex(at: SIMD3(1, 0, 0))), far = try #require(mesh.vertex(at: SIMD3(2, 0, 0)))
        var brush = WeightBrush(mode: .add, bone: 1, radius: 0.4, strength: 0.5)
        let dab = try dab(at: SIMD3(1.02, 0.02, 0), in: mesh, radius: 0.4)
        brush.apply(dab, amount: 1, skeleton: skeleton, neighbors: [], to: &mesh)
        #expect(mesh.vertices[near].weight(of: 1) > 0.4)
        #expect(abs(mesh.vertices[near].weights.sum() - 1) < 1e-5)
        #expect(mesh.vertices[far].weight(of: 1) == 0)

        brush.mode = .subtract
        for _ in 0..<4 { brush.apply(dab, amount: 1, skeleton: skeleton, neighbors: [], to: &mesh) }
        #expect(mesh.vertices[near].weight(of: 1) == 0)
        #expect(mesh.vertices[near].weight(of: 0) == 1)

        // A bone that moves a point alone hands it to the closest other bone.
        brush.bone = 0
        brush.apply(dab, amount: 1, skeleton: skeleton, neighbors: [], to: &mesh)
        #expect(mesh.vertices[near].weight(of: 1) > 0.4)
    }

    @Test func smoothingEvensOutAStep() throws {
        var mesh = strip()
        mesh.updateVertices(mesh.vertices.indices) { $1.setWeight(1, of: $1.position.x > 1 ? 1 : 0) }
        let edge = try #require(mesh.vertex(at: SIMD3(1, 0, 0)))
        let brush = WeightBrush(mode: .smooth, bone: 1, radius: 0.5, strength: 1)
        let dab = try dab(at: SIMD3(1.02, 0.1, 0), in: mesh, radius: 0.5)
        brush.apply(dab, amount: 1, skeleton: skeleton, neighbors: mesh.neighbors, to: &mesh)
        #expect(mesh.vertices[edge].weight(of: 1) > 0.15)
        #expect(mesh.vertices[edge].weight(of: 1) < 0.6)
    }

    @Test func aSmallBrushStillReachesTheNearestCorner() throws {
        var mesh = Mesh()
        mesh.setFace([.zero, .right * 4, SIMD3(4, 4, 0), .up * 4], uv: Figure.unit, sheet: UUID())
        let brush = WeightBrush(mode: .add, bone: 0, radius: 0.1, strength: 1)
        let reach = brush.reach(of: try dab(at: SIMD3(1, 1.2, 0), in: mesh, radius: 0.1), in: mesh)
        #expect(reach.count == 1)
        #expect(reach.keys.first == mesh.vertex(at: .zero))
    }

    @Test func thinPartsArePaintedAllTheWayAround() throws {
        let mesh = Figure.box(SIMD3(-2, 0, -2), SIMD3(2, 12, 2), sheet: UUID())
        let brush = WeightBrush(mode: .add, bone: 0, radius: 0.3, strength: 1)
        let reach = brush.reach(of: try dab(at: SIMD3(0.01, 0.05, 0), in: mesh, radius: 0.3), in: mesh)
        #expect(reach.count == 4)
    }
}

@MainActor
struct RigControllerTests {
    @Test func theModelMovesBesidePanelsAndAboveTheGallery() async throws {
        let project = RigidPartTests.rigged(Body.grown, .person), editor = Editor(document: ProjectDocument(project: project)), rigging = editor.rigging!
        let size = CGSize(width: 1316, height: 907), bones = CGRect(x: 1004, y: 102, width: 295, height: 596), scene = CGRect(x: 695, y: 102, width: 295, height: 394)
        editor.mode = .rig
        rigging.panels = [bones]
        rigging.canvasSize = size
        // One panel at the edge is not in the way.
        #expect(editor.settledCamera.offset == .zero)
        rigging.panels = [bones, scene]
        try await Task.sleep(for: .milliseconds(500))
        let middle = try #require(editor.camera.project(editor.camera.target, in: size))
        #expect(editor.camera == editor.settledCamera && abs(middle.x - (90 + scene.minX) / 2) < 1)
        // Something short at the top does not cover the middle.
        rigging.panels = [bones, CGRect(x: 695, y: 102, width: 295, height: 170)]
        #expect(editor.settledCamera.offset == .zero)
        rigging.galleryHeight = 190
        #expect(editor.settledCamera.coveredHeight > 0.2)
        // Whoever goes on with something else gets the whole canvas back, also in the middle of the way.
        rigging.panels = [bones, scene]
        editor.mode = .model
        #expect(editor.settledCamera.offset == .zero && editor.settledCamera.coveredHeight == 0)
        try await Task.sleep(for: .milliseconds(500))
        #expect(editor.camera.offset == .zero && editor.camera.coveredHeight == 0)
    }

    @Test func cameraMovesAddUp() async throws {
        let editor = Editor(document: ProjectDocument(project: .starter()))
        editor.withCameraAnimation { $0.distance = 20 }
        try await Task.sleep(for: .milliseconds(60))
        editor.withCameraAnimation { $0.coveredHeight = 0.2 }
        #expect(editor.settledCamera.distance == 20)
        try await Task.sleep(for: .milliseconds(500))
        #expect(editor.camera.distance == 20 && editor.camera.coveredHeight == 0.2 && editor.settledCamera == editor.camera)
    }

    private let size = CGSize(width: 1100, height: 800)

    private func makeEditor(_ project: Project) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .rig
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0, distance: 6)
        editor.rigging.editsBothSides = false
        return editor
    }

    private func finishWeights(_ editor: Editor) async throws {
        while editor.rigging.isWeighting { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func touch(_ pixels: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(pixels * Figure.pixel, in: size)!, size: size, camera: editor.camera)
    }

    private func grouped(_ editor: Editor, _ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    @Test func aFewTapsBuildAChainAndUndoStepsBack() {
        let editor = makeEditor(Figure.project())
        let rig = editor.rigging!
        #expect(rig.tool == .add)
        rig.tap(touch(SIMD3(6, 22, 2), editor))
        #expect(rig.isStartingBone)
        #expect(!editor.project.hasRig)
        grouped(editor) { rig.tap(touch(SIMD3(6, 17, 2), editor)) }
        grouped(editor) { rig.tap(touch(SIMD3(6, 13, 2), editor)) }
        let bones = editor.project.skeleton.bones
        #expect(bones.count == 2)
        #expect(bones[1].parent == bones[0].id)
        #expect(bones[1].head == bones[0].tail)
        #expect(abs(bones[0].head.z) < 1e-4)

        editor.undo()
        #expect(editor.project.skeleton.bones.count == 1)
        #expect(rig.selection?.bone == bones[0].id)
        grouped(editor) { rig.tap(touch(SIMD3(6, 14, 2), editor)) }
        #expect(editor.project.skeleton.bones.last?.parent == bones[0].id)
    }

    /// The first tap only shows where a bone begins. It can be taken back like everything else.
    @Test func theFirstTapOfABoneCanBeTakenBack() throws {
        let editor = makeEditor(Figure.project())
        editor.mode = .rig
        let rig = editor.rigging!
        #expect(rig.tool == .add && !editor.canUndo)
        rig.tap(touch(SIMD3(6, 22, 2), editor))
        let place = try #require(rig.position(of: rig.chainStart))
        #expect(rig.isStartingBone && editor.canUndo && !editor.canRedo)
        editor.undo()
        #expect(rig.chainStart == nil && !editor.canUndo && editor.canRedo && editor.notice != nil)
        editor.redo()
        #expect(rig.position(of: rig.chainStart) == place && editor.canUndo && !editor.canRedo)
        // Behind the bone comes its first joint, and the other way around.
        grouped(editor) { rig.tap(touch(SIMD3(6, 17, 2), editor)) }
        #expect(editor.project.skeleton.bones.count == 1)
        editor.undo()
        #expect(!editor.project.hasRig && rig.isStartingBone)
        editor.undo()
        #expect(rig.chainStart == nil && !editor.canUndo)
        editor.redo()
        #expect(!editor.project.hasRig && rig.isStartingBone)
        editor.redo()
        #expect(editor.project.skeleton.bones.count == 1 && rig.isInChain && !rig.isStartingBone && !editor.canRedo)
        // Whoever starts another bone and takes that back gets the bones before it next.
        rig.endChain()
        rig.tap(touch(SIMD3(-6, 22, 2), editor))
        editor.undo()
        #expect(editor.project.skeleton.bones.count == 1 && rig.chainStart == nil)
        editor.undo()
        #expect(!editor.project.hasRig)
        editor.redo()
        #expect(editor.project.skeleton.bones.count == 1 && !rig.isStartingBone && editor.canRedo)
        editor.redo()
        #expect(rig.isStartingBone)
        // It does not come back after something else was done, or in another mode.
        editor.undo()
        grouped(editor) { rig.rename(editor.project.skeleton.bones[0].id, to: "Arm") }
        #expect(!editor.canRedo)
        rig.tap(touch(SIMD3(-6, 22, 2), editor))
        editor.mode = .model
        #expect(rig.chainStart == nil)
        editor.undo()
        #expect(editor.project.skeleton.bones[0].name != "Arm")
    }

    @Test func draggingAJointIsOneUndoStep() throws {
        let editor = makeEditor(Figure.project(rigged: true))
        let rig = editor.rigging!
        rig.tool = .select
        let before = editor.project.skeleton
        rig.tap(touch(SIMD3(0, 24, 0), editor))
        #expect(rig.selection?.part == .tail)
        let start = touch(SIMD3(0, 24, 0), editor)
        #expect(rig.canGrab(start))
        grouped(editor) {
            rig.beginStroke(start)
            for step in 1...10 { rig.moveStroke(touch(SIMD3(0.3 * Float(step), 24, 0), editor)) }
            rig.endStroke()
        }
        let moved = editor.project.skeleton
        #expect(simd_distance(moved.bones[0].tail, SIMD3(3, 24, 0) * Figure.pixel) < 1e-4)
        #expect(moved.bones[1].head == moved.bones[0].tail)
        editor.undo()
        #expect(editor.project.skeleton == before)
    }

    @Test func aPaintStrokeIsOneUndoStep() throws {
        let editor = makeEditor(Figure.project(rigged: true, rows: 4))
        let rig = editor.rigging!
        let result = weights(editor.project, .rigid)
        grouped(editor) { editor.change { $0.layers[0].mesh.apply(AutoWeights.Result(vertices: result[0], faces: $0.layers[0].mesh.faces.map { _ in -1 })) } }
        let before = editor.project.layers[0].mesh.vertices
        rig.tool = .paint
        rig.brushSize = 48
        let head = editor.project.skeleton.bones[1].id
        rig.select(head)
        #expect(rig.canGrab(touch(SIMD3(0, 22, 2), editor)))
        #expect(!rig.canGrab(touch(SIMD3(20, 22, 2), editor)))
        grouped(editor) {
            rig.beginStroke(touch(SIMD3(-2, 21, 2), editor))
            for step in 0...8 { rig.moveStroke(touch(SIMD3(-2 + Float(step) / 2, 21, 2), editor)) }
            rig.endStroke()
        }
        #expect(editor.project.layers[0].mesh.vertices != before)
        #expect(editor.project.layers[0].mesh.vertices.contains { $0.weight(of: head) > 0.1 && $0.position.y < 1.4 })
        editor.undo()
        #expect(editor.project.layers[0].mesh.vertices == before)
    }

    @Test func testingLeavesTheProjectAlone() throws {
        let editor = makeEditor(Figure.project(rigged: true))
        let rig = editor.rigging!
        let result = weights(editor.project, .rigid)
        grouped(editor) { editor.change { $0.layers[0].mesh.apply(AutoWeights.Result(vertices: result[0], faces: $0.layers[0].mesh.faces.map { _ in -1 })) } }
        let skeleton = editor.project.skeleton, revision = editor.project.layers[0].mesh.revision
        rig.tool = .test
        rig.beginStroke(touch(SIMD3(6, 14, 0), editor))
        rig.moveStroke(touch(SIMD3(16, 20, 0), editor))
        #expect(rig.selectedBone?.name == "Arm.L")
        var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection()))
        rig.decorate(&frame, size: size)
        let index = try #require(skeleton.index(of: rig.selection?.bone))
        #expect(try #require(frame.bones)[index].transform(point: skeleton.bones[index].tail).x > 0.6)
        rig.endStroke()
        #expect(editor.project.skeleton == skeleton)
        #expect(editor.project.layers[0].mesh.revision == revision)
    }

    @Test func weightsFollowEveryChangeUntilSomeonePaints() async throws {
        var project = Figure.project(rows: 3)
        var hidden = project.layers[0]
        (hidden.id, hidden.isVisible) = (UUID(), false)
        project.layers.append(hidden)
        let editor = makeEditor(project), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        #expect(rig.tool == .select && editor.project.skeleton.bones.count == 11)
        try await finishWeights(editor)
        // A layer that is hidden right now has to move as well when it shows up again.
        #expect(editor.project.layers.allSatisfy { $0.mesh.faces.allSatisfy { $0.bone >= 0 } })
        #expect(rig.idleBones.isEmpty)

        let arm = try #require(editor.project.skeleton.bones.first { $0.name == "Forearm.L" })
        func forearm() -> Int { editor.project.layers[0].mesh.faces.count { $0.bone == Int32(arm.id) } }
        let before = forearm()
        grouped(editor) { rig.delete(arm.id) }
        try await finishWeights(editor)
        #expect(forearm() == 0 && !editor.project.isMissingWeights)
        // The weights belong to the step before them.
        editor.undo()
        #expect(forearm() == before)

        rig.tool = .paint
        let head = try #require(editor.project.skeleton.bones.first { $0.name == "Head" }).id
        rig.select(head)
        rig.tileScope = .part
        grouped(editor) { rig.tap(touch(SIMD3(6, 18, 2), editor)) }
        #expect(editor.project.keepsWeights)
        let painted = editor.project.layers[0].mesh.faces.map(\.bone)
        grouped(editor) { rig.extend(head) }
        try await finishWeights(editor)
        #expect(editor.project.layers[0].mesh.faces.map(\.bone) == painted)
        grouped(editor) { rig.setWeightStyle(.rigid) }
        try await finishWeights(editor)
        #expect(!editor.project.keepsWeights && editor.project.layers[0].mesh.faces.map(\.bone) != painted)
        // Nobody can work out again what was painted by hand, so undo has to bring it back.
        editor.undo()
        try await finishWeights(editor)
        #expect(editor.project.keepsWeights && editor.project.layers[0].mesh.faces.map(\.bone) == painted)
        grouped(editor) { rig.paintAutomatically() }
        try await finishWeights(editor)
        let automatic = editor.project.layers[0].mesh.faces.map(\.bone)
        #expect(!editor.project.keepsWeights && automatic != painted && editor.project.weightStyle == .rigid)
        // Once more changes nothing, and is no step to undo.
        let count = editor.changeCount
        grouped(editor) { rig.paintAutomatically() }
        try await finishWeights(editor)
        #expect(editor.changeCount == count && editor.project.layers[0].mesh.faces.map(\.bone) == automatic)
        editor.undo()
        try await finishWeights(editor)
        #expect(editor.project.keepsWeights && editor.project.layers[0].mesh.faces.map(\.bone) == painted)
    }

    @Test func undoBringsBackTheWeightsOfAMovedJoint() async throws {
        let editor = makeEditor(Figure.project(rows: 6)), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        try await finishWeights(editor)
        let before = editor.project.layers[0].mesh.faces.map(\.bone)
        func elbow() -> SIMD3<Float> { editor.project.skeleton.bones.first { $0.name == "Forearm.L" }!.head / Figure.pixel }
        let start = elbow()
        grouped(editor) {
            rig.beginStroke(touch(start, editor))
            rig.moveStroke(touch(start + SIMD3(0, 4, 0), editor))
            rig.endStroke()
        }
        try await finishWeights(editor)
        #expect(elbow().y > start.y + 3)
        let moved = editor.project.layers[0].mesh.faces.map(\.bone)
        #expect(moved != before)
        editor.undo()
        try await finishWeights(editor)
        #expect(elbow() == start)
        #expect(editor.project.layers[0].mesh.faces.map(\.bone) == before)
        editor.redo()
        try await finishWeights(editor)
        #expect(editor.project.layers[0].mesh.faces.map(\.bone) == moved)
    }

    @Test func bothSidesMoveTogether() async throws {
        let editor = makeEditor(Figure.project(rows: 3)), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        rig.editsBothSides = true
        func place(_ name: String, _ end: Joint.End) -> SIMD3<Float> { editor.project.skeleton.bones.first { $0.name == name }!.position(end) / Figure.pixel }
        let hand = touch(place("Forearm.L", .tail), editor)
        // No need to select a joint before dragging it.
        #expect(rig.canGrab(hand))
        grouped(editor) {
            rig.beginStroke(hand)
            rig.moveStroke(touch(place("Forearm.L", .tail) + SIMD3(2, 1, 0), editor))
            rig.endStroke()
        }
        #expect(simd_distance(place("Forearm.L", .tail), SIMD3(8, 13, 0)) < 0.01)
        #expect(simd_distance(place("Forearm.R", .tail), SIMD3(-8, 13, 0)) < 0.01)
        // The neck belongs to both sides and stays in the middle.
        let neck = touch(place("Head", .head), editor)
        rig.selection = nil
        grouped(editor) {
            rig.beginStroke(neck)
            rig.moveStroke(touch(place("Head", .head) + SIMD3(3, 1, 0), editor))
            rig.endStroke()
        }
        #expect(simd_distance(place("Head", .head), SIMD3(0, 25, 0)) < 0.01)
        #expect(simd_distance(place("Spine", .tail), SIMD3(0, 25, 0)) < 0.01)
        try await finishWeights(editor)
        editor.undo()
        #expect(place("Head", .head).y == 24)
    }

    @Test func aChainGrowsOnBothSides() {
        let editor = makeEditor(Figure.project()), rig = editor.rigging!
        rig.editsBothSides = true
        rig.tap(touch(SIMD3(6, 22, 2), editor))
        grouped(editor) { rig.tap(touch(SIMD3(6, 13, 2), editor)) }
        let bones = editor.project.skeleton.bones
        #expect(bones.count == 2 && BoneSide.swapped(bones[0].name) == bones[1].name)
        #expect(bones[1].head == bones[0].head * SIMD3(-1, 1, 1))
        grouped(editor) { rig.delete(bones[0].id) }
        #expect(editor.project.skeleton.isEmpty)
    }

    @Test func aTapPaintsOneBlockHoweverWideTheBrushIs() async throws {
        let editor = makeEditor(Body.grown), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        try await finishWeights(editor)
        let arm = try #require(editor.project.skeleton.bones.first { $0.name == "Upper Arm.L" }).id
        rig.tool = .paint
        rig.select(arm)
        rig.brushSize = 130
        func tiles() -> Set<Int> { Set(editor.project.layers[0].mesh.faces.indices.filter { editor.project.layers[0].mesh.faces[$0].bone == Int32(arm) }) }
        let before = tiles()
        // The block at the bottom of the chest, on the left side of the body.
        let chest = SIMD3<Float>(2, 14, 4)
        grouped(editor) { rig.tap(touch(chest, editor)) }
        let mesh = editor.project.layers[0].mesh, new = tiles().subtracting(before)
        #expect(!new.isEmpty && new.allSatisfy { simd_distance(mesh.center(of: $0) / Figure.pixel, SIMD3(2, 14, 2)) < 2.1 })
        // A stroke uses the whole brush.
        grouped(editor) {
            rig.beginStroke(touch(chest, editor))
            rig.moveStroke(touch(chest + SIMD3(0.5, 0.5, 0), editor))
            rig.endStroke()
        }
        #expect(tiles().count > before.count + new.count + 4)
    }

    @Test func paintingTilesReachesTheOtherSide() async throws {
        let editor = makeEditor(Figure.project(rows: 3)), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        try await finishWeights(editor)
        rig.editsBothSides = true
        rig.tool = .paint
        rig.brushSize = 14
        rig.tileScope = .tiles
        let skeleton = editor.project.skeleton
        let upper = try #require(skeleton.bones.first { $0.name == "Upper Arm.L" }), other = try #require(skeleton.counterpart(of: upper.id))
        rig.select(upper.id)
        // The lowest tile in front of the left arm belongs to the forearm.
        func bone(at place: SIMD3<Float>) -> Int32? {
            let mesh = editor.project.layers[0].mesh
            return mesh.faces.indices.first { simd_distance(mesh.center(of: $0) / Figure.pixel, place) < 0.1 }.map { mesh.faces[$0].bone }
        }
        #expect(bone(at: SIMD3(6, 14, 2)) != Int32(upper.id))
        grouped(editor) { rig.tap(touch(SIMD3(6, 14, 2), editor)) }
        #expect(bone(at: SIMD3(6, 14, 2)) == Int32(upper.id))
        #expect(bone(at: SIMD3(-6, 14, 2)) == Int32(other))
        editor.undo()
        #expect(bone(at: SIMD3(-6, 14, 2)) != Int32(other) && !editor.project.keepsWeights)
    }

    @Test func weightsCanBeMirrored() throws {
        var project = RigidPartTests.rigged(Figure.project(rows: 3), .person)
        let hand = try #require(project.skeleton.bones.first { $0.name == "Forearm.L" }), other = try #require(project.skeleton.counterpart(of: hand.id))
        let mesh = project.layers[0].mesh
        let tiles = Set(mesh.faces.indices.filter { mesh.center(of: $0).x > 0.3 && mesh.center(of: $0).y > 1.3 })
        project.layers[0].mesh.attach(tiles, to: hand.id)
        project.mirrorWeights(from: .left)
        let result = project.layers[0].mesh
        for tile in tiles {
            let twin = try #require(result.faces.indices.first { simd_distance(result.center(of: $0), result.center(of: tile) * SIMD3(-1, 1, 1)) < 1e-3 })
            #expect(result.faces[twin].bone == Int32(other))
        }
    }

    @Test func anotherSkeletonKeepsTheClips() async throws {
        let editor = makeEditor(Figure.project(rows: 3)), rig = editor.rigging!
        grouped(editor) { rig.fit(.person) }
        let walk = try #require(Motion.walk.clip(named: "Walk", skeleton: editor.project.skeleton, meshes: editor.project.layers.map(\.mesh)))
        grouped(editor) { editor.change { $0.clips = [walk] } }
        grouped(editor) { rig.fit(.person) }
        #expect(editor.project.clips[0].tracks.count == walk.tracks.count)
        grouped(editor) { rig.turn() }
        #expect(editor.project.skeleton.facing == .right)
        let bones = editor.project.skeleton.bones.count
        grouped(editor) { rig.removeSkeleton() }
        #expect(editor.project.clips[0].tracks.isEmpty && !editor.project.hasRig && rig.tool == .add)
        #expect(!editor.project.layers[0].mesh.hasWeights)
        editor.undo()
        #expect(editor.project.skeleton.bones.count == bones)
    }

    /// Puts figures into the app's Documents folder for trying things out by hand.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAVE_FIGURES"] != nil)) func saveFigures() throws {
        for (name, project) in [("Figure", Figure.project()), ("Rigged Figure", Figure.project(rigged: true, rows: 3))] {
            let url = URL.documentsDirectory.appending(path: "\(name).tile3d")
            try ProjectPackage.write(project).write(to: url, options: .atomic, originalContentsURL: nil)
        }
    }
}
