import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

private let left = TrackTarget.bone(0), right = TrackTarget.bone(1)

private func clip(_ frames: [TrackTarget: [Int]]) -> Clip {
    var clip = Clip(name: "Test")
    for (target, list) in frames {
        clip.updateTrack(target) { track in
            for frame in list { track.setKey(Keyframe(frame: frame, pose: Pose(translation: SIMD3(Float(frame), 0, 0)))) }
        }
    }
    return clip
}

private func frames(_ clip: Clip, _ target: TrackTarget) -> [Int] { clip.track(target)?.keys.map(\.frame) ?? [] }

struct ClipEditingTests {
    @Test func firstLateKeyKeepsTheStartAtRest() {
        var clip = Clip(name: "Test")
        clip.setPose(Pose(translation: .up), of: left, at: 12)
        #expect(frames(clip, left) == [0, 12])
        #expect(clip.pose(of: left, at: 0).isRest)
        clip.setPose(Pose(translation: .right), of: right, at: 0)
        #expect(frames(clip, right) == [0])
    }

    @Test func newKeyContinuesTheEasingBeforeIt() {
        var clip = clip([left: [0, 10]])
        clip.setEasing(.hold, of: [KeyID(target: left, frame: 0)])
        clip.setPose(.rest, of: left, at: 5)
        #expect(clip.key(KeyID(target: left, frame: 5))?.easing == .hold)
        #expect(clip.easing(of: clip.allKeys) == nil)
    }

    @Test func movingKeysStaysInsideTheClip() {
        var clip = clip([left: [0, 6, 20], right: [6]])
        let column = clip.keys(at: 6)
        #expect(column.count == 2)
        let moved = clip.moveKeys(column, by: 4)
        #expect(moved == clip.keys(at: 10))
        #expect(frames(clip, left) == [0, 10, 20])
        #expect(frames(clip, right) == [10])
        clip.moveKeys([KeyID(target: left, frame: 10), KeyID(target: left, frame: 20)], by: 99)
        #expect(frames(clip, left) == [0, 14, 24])
        clip.moveKeys(clip.allKeys, by: -5)
        #expect(frames(clip, left) == [0, 14, 24])
    }

    @Test func aMovedKeyReplacesTheOneItLandsOn() {
        var clip = clip([left: [0, 4, 8]])
        clip.moveKeys([KeyID(target: left, frame: 4)], by: 4)
        #expect(frames(clip, left) == [0, 8])
        #expect(clip.pose(of: left, at: 8).translation.x == 4)
    }

    @Test func neighborsCanMoveTogether() {
        var clip = clip([left: [3, 4, 5]])
        clip.moveKeys(clip.allKeys, by: 1)
        #expect(clip.track(left)?.keys.map(\.pose.translation.x) == [3, 4, 5])
        #expect(frames(clip, left) == [4, 5, 6])
    }

    @Test func duplicatesLandOnFreeFrames() throws {
        var clip = clip([left: [0, 1, 2]])
        let found = clip.duplicateKeys([KeyID(target: left, frame: 0), KeyID(target: left, frame: 1)])
        let copies = try #require(found)
        #expect(copies.map(\.frame).sorted() == [3, 4])
        var full = Clip(name: "Full", frameCount: 2)
        for frame in 0...2 { full.setPose(.rest, of: left, at: frame) }
        let none = full.duplicateKeys([KeyID(target: left, frame: 1)])
        #expect(none == nil)
    }

    @Test func resizingDropsOrStretches() {
        let clip = clip([left: [0, 12, 24]])
        #expect(frames(clip.resized(to: 12, stretching: false), left) == [0, 12])
        #expect(frames(clip.resized(to: 12, stretching: true), left) == [0, 6, 12])
        #expect(frames(clip.resized(to: 48, stretching: true), left) == [0, 24, 48])
        #expect(clip.resized(to: 0, stretching: false).frameCount == 1)
    }

    @Test func closingTheLoopRepeatsTheStart() {
        var clip = clip([left: [0, 12]])
        clip.closeLoop()
        #expect(frames(clip, left) == [0, 12, 24])
        #expect(clip.pose(of: left, at: 24) == clip.pose(of: left, at: 0))
    }

    @Test func aWalkCycleLoopsWithoutAJump() {
        let project = Humanoid.project(), walk = Humanoid.walk(in: project)
        #expect(walk.keyFrames == [0, 6, 12, 18, 24])
        for track in walk.tracks { #expect(track.pose(at: 0).matches(track.pose(at: 24))) }
        let leg = Humanoid.bone("Thigh.L", in: project), other = Humanoid.bone("Thigh.R", in: project)
        #expect(walk.pose(of: leg, at: 0).matches(walk.pose(of: other, at: 12).mirrored(across: 0)))
    }

    @Test func removingTheLastKeyRemovesTheTrack() {
        var clip = clip([left: [3], right: [3, 5]])
        clip.removeKeys(clip.keys(at: 3))
        #expect(clip.track(left) == nil)
        #expect(clip.keyFrames == [5])
        #expect(clip.keyFrame(before: 9) == 5)
        #expect(clip.keyFrame(after: 5) == nil)
    }
}

struct MirrorTests {
    @Test func namesHaveTwoSides() {
        #expect(BoneSide.swapped("Arm.L") == "Arm.R")
        #expect(BoneSide.swapped("leg_r") == "leg_l")
        #expect(BoneSide.swapped("Spine") == nil)
    }

    @Test func mirroredPoseMovesTheMirroredPoint() {
        let pose = Pose(translation: SIMD3(1, 2, 3), rotation: simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3(1, 2, 0.5))), scale: SIMD3(1, 2, 1))
        let flip = SIMD3<Float>(-1, 1, 1), point = SIMD3<Float>(0.3, -0.8, 0.6)
        let a = pose.rotation.act(point * pose.scale) + pose.translation
        let b = pose.mirrored(across: 0).rotation.act(point * flip * pose.mirrored(across: 0).scale) + pose.mirrored(across: 0).translation
        #expect(simd_distance(a * flip, b) < 1e-5)
        #expect(pose.mirrored(across: 0).mirrored(across: 0).matches(pose))
    }

    @Test func sidesSwap() {
        let project = Humanoid.project()
        let arm = Humanoid.bone("Upper Arm.L", in: project), other = Humanoid.bone("Upper Arm.R", in: project)
        let spine = Humanoid.bone("Spine", in: project)
        let result = project.mirrored([arm: Pose(translation: .right), other: .rest, spine: Pose(translation: .right)])
        #expect(result[other]?.translation == -.right)
        #expect(result[arm]?.isRest == true)
        #expect(result[spine]?.translation == -.right)
    }
}

struct LimbTests {
    private let arm = [SIMD3<Float>(0, 2, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 0)]

    private func lengths(_ points: [SIMD3<Float>]) -> [Float] { zip(points, points.dropFirst()).map { simd_distance($0, $1) } }

    @Test func twoBonesReachExactly() {
        let target = SIMD3<Float>(0.4, 0.9, 0.7)
        let result = LimbSolver.solve(arm, target: target, bend: .forward)
        #expect(simd_distance(result[2], target) < 1e-4)
        #expect(lengths(result).allSatisfy { abs($0 - 1) < 1e-4 })
        #expect(result[0] == arm[0])
    }

    @Test func aStraightLimbFoldsTowardTheHint() {
        for z in [Float(-0.5), 0, 0.5] {
            let knee = LimbSolver.solve(arm, target: SIMD3(0, 0.6, z), bend: .forward)[1]
            let line = simd_normalize(SIMD3<Float>(0, 0.6, z) - arm[0])
            #expect((knee - arm[0]).across(line).z > 0)
        }
    }

    @Test func outOfReachStretchesStraight() {
        let result = LimbSolver.solve(arm, target: SIMD3(10, 2, 0), bend: .forward)
        #expect(simd_distance(result[2], SIMD3(2, 2, 0)) < 1e-4)
    }

    @Test func threeBonesReach() {
        let tail = [SIMD3<Float>(0, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, -2), SIMD3(0, 0, -3)]
        let target = SIMD3<Float>(1, 1, -1.5)
        let result = LimbSolver.solve(tail, target: target, bend: .up)
        #expect(simd_distance(result[3], target) < 1e-3)
        #expect(lengths(result).allSatisfy { abs($0 - 1) < 1e-3 })
    }

    @Test func limbsStopAtTheBody() {
        let project = Humanoid.project(), skeleton = project.skeleton
        func names(_ name: String) -> [String] {
            guard case .bone(let id) = Humanoid.bone(name, in: project) else { return [] }
            return skeleton.limb(endingAt: id).map(\.name)
        }
        #expect(names("Foot.L") == ["Thigh.L", "Shin.L", "Foot.L"])
        #expect(names("Forearm.R") == ["Upper Arm.R", "Forearm.R"])
        #expect(names("Head") == ["Head"])
    }

    @Test func pullingAFootBendsTheKneeForwardAndKeepsTheFootLevel() throws {
        let project = Humanoid.project(), skeleton = project.skeleton
        guard case .bone(let id) = Humanoid.bone("Foot.L", in: project) else { return }
        let foot = try #require(skeleton.bone(id)), shin = try #require(skeleton.bone(foot.parent))
        // The hips are turned and moved, so the parent space matters too.
        let body = Pose(translation: SIMD3(0.2, -0.1, 0), rotation: simd_quatf(angle: 0.4, axis: .up))
        let hips = try #require(skeleton.bones.first).id
        let start: (Int) -> Pose = { $0 == hips ? body : .rest }
        let before = skeleton.skinMatrices(start)[skeleton.index(of: id)!]
        let target = before.transform(point: foot.tail) + SIMD3(0, 0.4, 0.2)
        let result = skeleton.reach(id, to: target, from: start)
        let after = skeleton.skinMatrices { result[$0] ?? start($0) }
        let footNow = after[skeleton.index(of: id)!], shinNow = after[skeleton.index(of: shin.id)!]
        #expect(simd_distance(footNow.transform(point: foot.tail), target) < 1e-3)
        #expect(simd_distance(footNow.transform(direction: .forward), before.transform(direction: .forward)) < 1e-3)
        let knee = shinNow.transform(point: shin.head) - before.transform(point: shin.head)
        #expect(dot(knee, before.transform(direction: .forward)) > 0.1)
    }
}

struct PoseSpaceTests {
    @Test func turningAndMovingHappenInModelSpace() {
        let parent = simd_float4x4(translation: SIMD3(1, 2, 3), rotation: simd_quatf(angle: 1.1, axis: .up))
        let space = PoseSpace(parent: parent, pivot: SIMD3(0, 1, 0))
        let start = Pose(rotation: simd_quatf(angle: 0.3, axis: .right))
        let moved = space.moved(start, by: SIMD3(0.5, 0, 0))
        #expect(simd_distance(space.center(moved), space.center(start) + SIMD3(0.5, 0, 0)) < 1e-5)
        let turn = simd_quatf(angle: 0.5, axis: .forward)
        let turned = space.turned(start, by: turn)
        let expected = turn.act(space.matrix(start).transform(direction: .right))
        #expect(simd_distance(space.matrix(turned).transform(direction: .right), expected) < 1e-5)
    }

    @Test func movingAPivotKeepsThePoseInPlace() {
        var layer = Humanoid.project(isRigged: false).layers[0]
        let pose = Pose(translation: .right, rotation: simd_quatf(angle: 0.8, axis: .up), scale: SIMD3(1, 2, 1))
        let point = SIMD3<Float>(0.3, 0.7, 0.1), before = layer.matrix(for: pose).transform(point: point)
        let pivot = SIMD3<Float>(0.5, 2, -1), next = layer.pose(pose, afterMovingPivotTo: pivot)
        layer.pivot = pivot
        #expect(simd_distance(layer.matrix(for: next).transform(point: point), before) < 1e-4)
    }

    @Test func aSpotBelongsToItsStrongestBone() {
        var mesh = Mesh()
        mesh.setFace([.zero, .right, .right + .up, .up], uv: Array(repeating: .zero, count: 4), sheet: UUID())
        mesh.updateVertices([0, 3]) { $1.setWeight(1, of: 7) }
        mesh.updateVertices([1, 2]) { $1.setWeight(1, of: 9) }
        #expect(mesh.strongestBone(at: SIMD3(0.2, 0.5, 0), on: 0) == 7)
        #expect(mesh.strongestBone(at: SIMD3(0.8, 0.9, 0), on: 0) == 9)
    }
}

struct TimelineLayoutTests {
    private let layout = TimelineLayout(size: CGSize(width: 1048, height: 200), frameCount: 25)

    @Test func framesRoundTrip() {
        #expect(layout.pointsPerFrame == 40)
        for frame in 0...25 { #expect(layout.frame(at: layout.x(of: frame) + 15) == frame) }
        #expect(layout.frame(at: -50) == 0)
        #expect(layout.frame(at: 5000) == 25)
    }

    @Test func theNearestKeyWins() {
        #expect(layout.key(at: layout.x(of: 5) + 21, in: [5, 6]) == 6)
        #expect(layout.key(at: layout.x(of: 5) + 19, in: [5, 6]) == 5)
        #expect(layout.key(at: layout.x(of: 8), in: [5, 6]) == nil)
    }

    @Test func rowsFollowTheScrollPosition() {
        var layout = layout
        layout.offset.y = 45
        #expect(layout.row(at: 10, rows: 9) == .ruler)
        #expect(layout.row(at: 30, rows: 9) == .summary)
        #expect(layout.row(at: 61, rows: 9) == .track(1))
        #expect(layout.row(at: 180, rows: 3) == nil)
    }

    @Test func zoomKeepsTheTimeUnderTheFingers() {
        var layout = layout
        layout.setZoom(1.6, keeping: 12, at: 500)
        #expect(abs(layout.x(of: 12) - 500) < 0.01)
        layout.setZoom(0.2, keeping: 12, at: 500)
        #expect(layout.zoom == 1)
        #expect(layout.offset.x == 0)
    }

    @Test func aMarqueeFindsKeysInItsRows() {
        let area = CGRect(x: layout.x(of: 2) - 4, y: 62, width: 180, height: 50)
        #expect(layout.keys(in: area, rows: [[0, 2, 6], [3], [2]]) == [0: [2, 6], 1: [3]])
    }
}

struct CoveredCameraTests {
    @Test(arguments: [false, true])
    func pickingMatchesTheShrunkScene(isOrthographic: Bool) throws {
        var camera = OrbitCamera(isOrthographic: isOrthographic)
        camera.coveredHeight = 0.3
        let size = CGSize(width: 1200, height: 800), point = SIMD3<Float>(1, 2, 0.5)
        let place = try #require(camera.project(point, in: size))
        let ray = camera.ray(through: place, in: size)
        #expect(simd_length((point - ray.origin).across(ray.direction)) < 1e-2)
        let clip = camera.projectionMatrix(aspect: 1.5) * camera.viewMatrix * SIMD4(point, 1)
        #expect(abs(CGFloat(clip.x / clip.w + 1) * 600 - place.x) < 0.5)
        #expect(abs(CGFloat(1 - clip.y / clip.w) * 400 - place.y) < 0.5)
        // The middle of the scene is in the middle of the free part.
        let middle = try #require(camera.project(camera.target, in: size))
        #expect(abs(middle.y - 280) < 0.5)
    }
}

@MainActor
struct AnimationControllerTests {
    private func editor(isRigged: Bool = true) -> Editor {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: isRigged)))
        editor.undoManager = UndoManager()
        editor.undoManager?.groupsByEvent = false
        editor.mode = .animate
        editor.animation.isAutoKeyOn = true
        return editor
    }

    /// Runs one undoable step the way the main run loop would.
    private func step(_ editor: Editor, _ body: () -> Void) {
        editor.undoManager?.beginUndoGrouping()
        body()
        editor.undoManager?.endUndoGrouping()
    }

    private func touch(_ point: SIMD3<Float>, _ editor: Editor, moved: CGPoint = .zero) -> CanvasTouch {
        let size = CGSize(width: 1210, height: 834)
        let place = editor.camera.project(point, in: size)!
        return CanvasTouch(location: CGPoint(x: place.x + moved.x, y: place.y + moved.y), size: size, camera: editor.camera)
    }

    @Test func pullingAHandMakesAClipAndUndoRemovesIt() throws {
        let editor = editor(), animation = editor.animation!
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        #expect(animation.canGrab(touch(hand, editor)))
        step(editor) {
            animation.beginStroke(touch(hand, editor))
            animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 20, y: -60)))
            animation.endStroke()
        }
        #expect(editor.project.clips.count == 1)
        #expect(editor.project.clips[0].tracks.count == 2)
        #expect(animation.selection == .bone(id))
        editor.undo()
        #expect(editor.project.clips.isEmpty)
        #expect(animation.clip == nil)
        editor.redo()
        #expect(editor.project.clips.count == 1)
    }

    @Test func withoutAutoKeysAPoseWaitsForTheButton() throws {
        let editor = editor(), animation = editor.animation!
        animation.isAutoKeyOn = false
        defer { animation.isAutoKeyOn = true }
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        animation.beginStroke(touch(hand, editor))
        animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 20, y: -60)))
        animation.endStroke()
        #expect(editor.project.clips.isEmpty)
        #expect(animation.hasLoosePose)
        step(editor) { animation.addKey() }
        #expect(!animation.hasLoosePose)
        #expect(editor.project.clips.first?.tracks.count == 2)
    }

    @Test func tappingTheModelPicksTheBoneThere() {
        let editor = editor(), animation = editor.animation!
        // The outer edge of the left upper arm, away from the bone in its middle.
        animation.tap(touch(SIMD3(1.0, 2.4, 0.25), editor))
        #expect(animation.selection == Humanoid.bone("Upper Arm.L", in: editor.project))
        animation.tap(CanvasTouch(location: CGPoint(x: 5, y: 5), size: CGSize(width: 1210, height: 834), camera: editor.camera))
        #expect(animation.selection == nil)
    }

    @Test func layersAnimateWithoutARig() {
        let editor = editor(isRigged: false), animation = editor.animation!
        let head = editor.project.layers.last!
        animation.tap(touch(head.pivotPoint, editor))
        #expect(animation.selection == .layer(head.id))
        #expect(animation.tools.contains(.pivot))
        animation.setTime(6)
        step(editor) { animation.addKey() }
        #expect(editor.project.clips.first?.keyFrames == [0, 6])
    }

    @Test func mirroringAPulledHandCopiesTheWholeArm() throws {
        let editor = editor(), animation = editor.animation!
        let arm = Humanoid.bone("Upper Arm.L", in: editor.project), other = Humanoid.bone("Upper Arm.R", in: editor.project)
        guard case .bone(let id) = Humanoid.bone("Forearm.L", in: editor.project) else { return }
        let hand = try #require(editor.project.skeleton.bone(id)).tail
        step(editor) {
            animation.beginStroke(touch(hand, editor))
            animation.moveStroke(touch(hand, editor, moved: CGPoint(x: 30, y: -90)))
            animation.endStroke()
        }
        #expect(animation.canMirrorSelection)
        step(editor) { animation.mirrorSelection() }
        let clip = animation.shownClip
        #expect(clip.pose(of: other, at: 0).matches(clip.pose(of: arm, at: 0).mirrored(across: 0)))
        #expect(!clip.pose(of: other, at: 0).isRest)
    }

    @Test func aCopiedPoseAlsoBringsPartsBackToRest() {
        let editor = editor(), animation = editor.animation!
        animation.copyPose()
        #expect(animation.canPastePose)
        animation.select(Humanoid.bone("Head", in: editor.project))
        animation.setTime(4)
        step(editor) { animation.addKey() }
        animation.setTime(8)
        step(editor) { animation.pastePose() }
        // Only the head has ever moved, so only the head gets a key.
        #expect(animation.shownClip.tracks.count == 1)
        #expect(animation.shownClip.keyFrames == [0, 4, 8])
    }

    @Test func draggingKeysIsOneUndoStep() {
        let editor = editor(), animation = editor.animation!
        animation.setTime(6)
        step(editor) { animation.keyWholePose() }
        step(editor) {
            animation.beginKeyDrag(animation.shownClip.keys(at: 6))
            for offset in 1...5 { animation.dragKeys(by: offset) }
            #expect(animation.keyDragOffset == 5)
            animation.endKeyDrag()
        }
        #expect(animation.shownClip.keyFrames == [0, 11])
        editor.undo()
        #expect(animation.shownClip.keyFrames == [0, 6])
        #expect(animation.selectedKeys.isEmpty)
    }

    @Test func everySymbolExists() {
        let symbols = PoseTool.allCases.map(\.symbol) + Easing.allCases.map(\.symbol) + [
            "backward.end.fill", "play.fill", "pause.fill", "forward.end.fill", "plus.diamond", "plus.diamond.fill", "timer", "record.circle",
            "document.on.document", "document.on.clipboard", "repeat", "arrow.left.arrow.right", "arrow.counterclockwise"
        ]
        for symbol in symbols { #expect(UIImage(systemName: symbol) != nil, "\(symbol)") }
    }
}

/// A small figure made of blocks for trying out animation.
enum Humanoid {
    struct Part {
        var name: String
        var corner: SIMD3<Float>
        var size: SIMD3<Float>
        var tile: Int
    }

    /// Parts are named after the bone that moves them. The left side is at positive x.
    static let parts: [Part] = {
        let sides: [Part] = [(1, "L"), (-1, "R")].flatMap { side, letter -> [Part] in
            func part(_ name: String, _ x: Float, _ y: Float, _ z: Float, _ size: SIMD3<Float>, _ tile: Int) -> Part {
                Part(name: "\(name).\(letter)", corner: SIMD3(side > 0 ? x : -x - size.x, y, z), size: size, tile: tile)
            }
            return [
                part("Thigh", 0, 0.75, -0.25, SIMD3(0.5, 0.75, 0.5), 24),
                part("Shin", 0, 0.25, -0.25, SIMD3(0.5, 0.5, 0.5), 24),
                part("Foot", 0, 0, -0.25, SIMD3(0.5, 0.25, 0.75), 41),
                part("Upper Arm", 0.5, 2, -0.25, SIMD3(0.5, 0.75, 0.5), 16),
                part("Forearm", 0.5, 1.25, -0.25, SIMD3(0.5, 0.75, 0.5), 3)
            ]
        }
        return [
            Part(name: "Hips", corner: SIMD3(-0.5, 1.5, -0.25), size: SIMD3(1, 0.25, 0.5), tile: 24),
            Part(name: "Spine", corner: SIMD3(-0.5, 1.75, -0.25), size: SIMD3(1, 1, 0.5), tile: 16)
        ] + sides + [Part(name: "Head", corner: SIMD3(-0.5, 2.75, -0.5), size: SIMD3(1, 1, 1), tile: 3)]
    }()

    static func project(isRigged: Bool = true) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0]
        func mesh(_ part: Part, bone: Int?) -> Mesh {
            let x = Float(part.tile % 8) * 16, y = Float(part.tile / 8) * 16
            var mesh = Mesh()
            mesh.addBlock(
                at: .zero, size: 1, uv: { _ in [SIMD2(x, y + 16), SIMD2(x + 16, y + 16), SIMD2(x + 16, y), SIMD2(x, y)] }, sheet: sheet.id)
            mesh.updateVertices(mesh.vertices.indices) { _, vertex in
                vertex.position = part.corner + vertex.position * part.size
                if let bone { vertex.setWeight(1, of: bone) }
            }
            return mesh
        }
        guard isRigged else {
            project.layers = parts.map { part in
                var layer = ModelLayer(name: part.name)
                layer.mesh = mesh(part, bone: nil)
                return layer
            }
            return project
        }
        var skeleton = Skeleton()
        let hips = skeleton.add(name: "Hips", parent: nil, head: SIMD3(0, 1.5, 0), tail: SIMD3(0, 1.75, 0))
        let spine = skeleton.add(name: "Spine", parent: hips, head: SIMD3(0, 1.75, 0), tail: SIMD3(0, 2.75, 0))
        skeleton.add(name: "Head", parent: spine, head: SIMD3(0, 2.75, 0), tail: SIMD3(0, 3.75, 0))
        for (side, letter) in [(Float(1), "L"), (-1, "R")] {
            let arm = skeleton.add(name: "Upper Arm.\(letter)", parent: spine, head: SIMD3(0.75 * side, 2.6, 0), tail: SIMD3(0.75 * side, 2, 0))
            skeleton.add(name: "Forearm.\(letter)", parent: arm, head: SIMD3(0.75 * side, 2, 0), tail: SIMD3(0.75 * side, 1.25, 0))
        }
        for (side, letter) in [(Float(1), "L"), (-1, "R")] {
            let thigh = skeleton.add(name: "Thigh.\(letter)", parent: hips, head: SIMD3(0.25 * side, 1.5, 0), tail: SIMD3(0.25 * side, 0.75, 0))
            let shin = skeleton.add(name: "Shin.\(letter)", parent: thigh, head: SIMD3(0.25 * side, 0.75, 0), tail: SIMD3(0.25 * side, 0.2, 0))
            skeleton.add(name: "Foot.\(letter)", parent: shin, head: SIMD3(0.25 * side, 0.2, 0), tail: SIMD3(0.25 * side, 0.1, 0.45))
        }
        project.skeleton = skeleton
        var body = Mesh()
        for part in parts { body.append(mesh(part, bone: skeleton.bones.first { $0.name == part.name }?.id)) }
        project.layers[0].mesh = body
        return project
    }

    /// Two steps that loop. The second one is the first one mirrored.
    static func walk(in project: Project) -> Clip {
        func turn(_ angle: Float) -> Pose { Pose(rotation: simd_quatf(angle: angle, axis: .right)) }
        func poses(_ angles: [String: Float], lift: Float) -> [TrackTarget: Pose] {
            var result = Dictionary(uniqueKeysWithValues: angles.map { (bone($0.key, in: project), turn($0.value)) })
            result[bone("Hips", in: project)] = Pose(translation: SIMD3(0, lift, 0))
            return result
        }
        let stride = poses(
            ["Thigh.L": -0.6, "Shin.L": 0.15, "Thigh.R": 0.5, "Shin.R": 0.35, "Upper Arm.L": 0.6, "Upper Arm.R": -0.6, "Forearm.L": -0.2, "Forearm.R": -0.5],
            lift: -0.12)
        let pass = poses(
            ["Thigh.L": 0, "Shin.L": 0, "Thigh.R": -0.5, "Shin.R": 0.9, "Upper Arm.L": 0, "Upper Arm.R": 0, "Forearm.L": -0.3, "Forearm.R": -0.3],
            lift: 0)
        var clip = Clip(name: "Walk")
        for (frame, pose) in [(0, stride), (6, pass), (12, project.mirrored(stride)), (18, project.mirrored(pass))] {
            for (target, value) in pose { clip.setPose(value, of: target, at: frame) }
        }
        clip.closeLoop()
        return clip
    }

    static func bone(_ name: String, in project: Project) -> TrackTarget {
        .bone(project.skeleton.bones.first { $0.name == name }!.id)
    }

    /// Puts sample projects into the app's folder on the simulator. Run with TEST_RUNNER_SAVE_SAMPLES=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAVE_SAMPLES"] != nil))
    static func saveSamples() throws {
        var walking = project()
        walking.clips = [walk(in: walking)]
        for (name, project) in [("Figure", project()), ("Figure Layers", project(isRigged: false)), ("Figure Walk", walking)] {
            let url = URL.documentsDirectory.appending(path: "\(name).tile3d")
            try ProjectPackage.write(project).write(to: url, options: .atomic, originalContentsURL: nil)
        }
    }
}
