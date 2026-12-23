import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Models that were moved, turned, scaled or mirrored as a whole, with their bones and motion.
struct TurnedModelTests {
    private static func character(_ project: Project, _ kind: SkeletonKind, _ motion: Motion, style: WeightStyle = .rigid) -> SceneObject {
        var project = project
        project.skeleton = Body.fitted(kind, project)
        project.skeleton.weightStyle = style
        project.addMissingWeights()
        project.clips = [motion.clip(named: "Test", skeleton: project.skeleton, meshes: project.layers.map(\.mesh))!]
        return project.activeObject
    }

    /// Where every corner of every tile is at a moment of the first clip.
    private func corners(_ object: SceneObject, at frame: Double) -> [SIMD3<Float>] {
        var project = Project.starter()
        (project.objects, project.activeObjectID) = ([object], object.id)
        let clip = object.clips[0], places = project.layerMatrices { clip.pose(of: .layer($0), at: frame) }
        let bones = Dictionary(uniqueKeysWithValues: zip(object.skeleton.bones.map { Int32($0.id) }, object.skeleton.skinMatrices { clip.pose(of: .bone($0), at: frame) }))
        var result: [SIMD3<Float>] = []
        for layer in object.layers {
            let bent = layer.mesh.posed(bones, layer: .identity), place = places[layer.id] ?? .identity
            for face in layer.mesh.faces {
                for corner in face.indices {
                    result.append(place.transform(point: face.bone < 0 ? bent.position(corner) : bones[face.bone]!.transform(point: layer.mesh.position(corner))))
                }
            }
        }
        return result
    }

    private func expectSameMotion(_ object: SceneObject, _ matrix: simd_float4x4, _ comment: Comment? = nil) {
        var turned = object
        turned.transform(by: matrix)
        let isRightAngle = [matrix.directions.columns.0, matrix.directions.columns.1].allSatisfy { simd_abs($0).max() > 0.9999 }
        for frame in stride(from: 0, through: Double(object.clips[0].frameCount), by: 3) {
            let old = corners(object, at: frame).map(matrix.transform(point:)), new = corners(turned, at: frame)
            // A mirror lists the corners of a tile the other way around, but tiles stay in order and have four.
            let gap = new.indices.map { index in
                matrix.isMirroring ? old[index / 4 * 4..<index / 4 * 4 + 4].map { simd_distance($0, new[index]) }.min()! : simd_distance(old[index], new[index])
            }.max()!
            // Between two keys every axis moves by itself, so there other angles take a slightly different way.
            #expect(gap < (frame == 0 || isRightAngle ? 2e-3 : Figure.pixel / 2), comment)
        }
    }

    private static func turn(_ degrees: Float, _ axis: SIMD3<Float> = .up, at place: SIMD3<Float> = SIMD3(3, 0.5, -2)) -> simd_float4x4 {
        simd_float4x4(translation: place, rotation: simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis)))
    }

    @Test(arguments: [WeightStyle.rigid, .smooth]) func aTurnedCharacterWalksTheSameWay(style: WeightStyle) {
        let walker = Self.character(Body.grown, .person, .walk, style: style)
        #expect(corners(walker, at: 0) != corners(walker, at: 6))
        for (degrees, axis) in [(Float(90), SIMD3<Float>.up), (30, .up), (200, .up), (90, .right), (57, SIMD3(1, 2, 0.5))] {
            expectSameMotion(walker, Self.turn(degrees, axis), "\(degrees) degrees around \(axis)")
        }
        expectSameMotion(walker, simd_float4x4(scale: SIMD3(repeating: 2.5)))
    }

    /// Squashing runs along the axes of the scene, which only fits after some turns.
    @Test func squashingSurvivesTheUsualTurns() {
        let ball = Self.character(Body.all.last!.project, .object, .bounce)
        #expect(ball.clips[0].tracks.contains { $0.keys.contains { $0.pose.scale.y < 0.95 } })
        for degrees in [Float(30), 90, 135] { expectSameMotion(ball, Self.turn(degrees)) }
        expectSameMotion(ball, Self.turn(90, .right))
    }

    @Test func layersThatMoveOnTheirOwnTurnAlong() {
        var project = Humanoid.project(isRigged: false)
        func id(_ name: String) -> UUID { project.layers.first { $0.name == name }!.id }
        project.setParent(ofLayer: id("Forearm.L"), to: id("Upper Arm.L"))
        project.layers[project.layerIndex(id("Forearm.L"))!].pivot = project.naturalPivot(ofLayer: id("Forearm.L"), on: id("Upper Arm.L"))
        var clip = Clip(name: "Wave", frameCount: 12)
        clip.setPose(Pose(rotation: simd_quatf(angle: 1.2, axis: .forward)), of: .layer(id("Upper Arm.L")), at: 6)
        clip.setPose(Pose(translation: SIMD3(0.1, 0.2, 0), rotation: simd_quatf(angle: -0.7, axis: .right)), of: .layer(id("Forearm.L")), at: 6)
        project.clips = [clip]
        expectSameMotion(project.activeObject, Self.turn(30))
        expectSameMotion(project.activeObject, Self.turn(90, .forward))
    }

    @Test func inAMirrorLeftBecomesRight() throws {
        let walker = Self.character(Body.armed(), .person, .walk)
        let mirror = simd_float4x4(translation: SIMD3(2, 0, 0)) * simd_float4x4(scale: SIMD3(-1, 1, 1))
        expectSameMotion(walker, mirror)
        var other = walker
        other.transform(by: mirror)
        let before = try #require(walker.skeleton.bones.first { $0.name == "Arm.L" }), after = try #require(other.skeleton.bones.first { $0.name == "Arm.L" })
        // Both are on the left side of a body that looks forward.
        #expect(before.head.x > 0 && after.head.x > 2 && before.id != after.id)
        #expect(other.skeleton.facing == .front && abs(other.skeleton.middle - 2) < 1e-5)
        other.transform(by: mirror.inverse)
        #expect(other.skeleton.bones.map(\.name) == walker.skeleton.bones.map(\.name))
    }

    @Test func bothSidesStillMatchAfterTurning() throws {
        var object = Self.character(Body.grown, .person, .wave)
        object.transform(by: Self.turn(30))
        var project = Project.starter()
        (project.objects, project.activeObjectID) = ([object], object.id)
        let skeleton = project.skeleton
        for bone in skeleton.bones where BoneSide(name: bone.name) == .left {
            let twin = try #require(skeleton.counterpart(of: bone.id).flatMap { skeleton.bone($0) })
            #expect(simd_distance(skeleton.mirrored(bone.tail), twin.tail) < 1e-3)
        }
        #expect(skeleton.twin(of: Joint(bone: skeleton.bones.first { $0.name == "Forearm.L" }!.id, end: .tail)) != nil)
        // Swapping left and right looks like a mirror between them.
        let clip = object.clips[0], frame = 20.0
        var mirrored = object
        mirrored.clips = [project.mirrored(clip)]
        let seen = corners(object, at: frame).map { skeleton.mirrored($0) }
        for corner in corners(mirrored, at: frame) { #expect(seen.contains { simd_distance($0, corner) < 2e-3 }) }
    }

    /// The front of a figure with shoes is known, so the skeleton has to come out the same way.
    @Test(arguments: [Float(30), -20, 125, 200]) func skeletonsFitModelsThatStandAtAnAngle(degrees: Float) throws {
        var project = Body.armed()
        let straight = Body.fitted(.person, project), turn = Self.turn(degrees)
        project.layers[0].mesh.transform(by: turn)
        let skeleton = Body.fitted(.person, project)
        #expect(dot(skeleton.facing.forward, straight.facing.transformed(by: turn).forward) > 0.9999)
        #expect(skeleton.bones.map(\.name) == straight.bones.map(\.name))
        for (new, old) in zip(skeleton.bones, straight.bones) {
            #expect(simd_distance(new.head, turn.transform(point: old.head)) < Figure.pixel && simd_distance(new.tail, turn.transform(point: old.tail)) < Figure.pixel)
        }
        // Everything that follows from the skeleton works at an angle, too.
        project.skeleton = skeleton
        project.addMissingWeights()
        #expect(project.layers[0].mesh.faces.allSatisfy { $0.bone >= 0 })
        let walk = try #require(Motion.walk.clip(named: "", skeleton: skeleton, meshes: project.layers.map(\.mesh)))
        #expect(walk.tracks.count > 6)
    }

    @Test(arguments: Body.all.indices) func weightsDoNotDependOnTheAngle(index: Int) {
        let body = Body.all[index]
        var project = RigidPartTests.rigged(body.project, body.kind)
        let before = project.layers.map { $0.mesh.faces.map(\.bone) }
        project.updateObject(project.activeObjectID) { $0.transform(by: Self.turn(30)) }
        for layer in project.layers.indices { project.layers[layer].mesh.removeWeights() }
        project.addMissingWeights()
        let same = zip(before.joined(), project.layers.flatMap { $0.mesh.faces.map(\.bone) }).filter { $0 == $1 }.count
        #expect(same == before.joined().count, "\(body.name): \(same) of \(before.joined().count)")
    }

    @Test func movingAnObjectKeepsItsWeights() {
        var project = RigidPartTests.rigged(Body.grown, .person)
        let solved = SolvedWeights(project)
        #expect(solved.fit(project.skeleton))
        project.updateObject(project.activeObjectID) { $0.transform(by: Self.turn(30) * simd_float4x4(scale: SIMD3(repeating: 3))) }
        #expect(solved.fit(project.skeleton))
        let hand = project.skeleton.bones.last!.id
        project.skeleton.update(hand) { $0.tail += SIMD3(0.2, 0, 0) }
        #expect(!solved.fit(project.skeleton))
    }

    // MARK: Files

    @Test func theFourOldDirectionsLoad() throws {
        for (name, facing, middle) in [("front", Facing.front, Float(1.5)), ("back", .back, -1.5), ("right", .right, -1.5), ("left", .left, 1.5)] {
            let old = #"{"bones":[],"nextID":3,"direction":"\#(name)","center":1.5}"#
            let skeleton = try JSONDecoder().decode(Skeleton.self, from: Data(old.utf8))
            #expect(skeleton.facing == facing && skeleton.middle == middle)
            // The plane between left and right stands at 1.5 along the axis across the model, as it did before.
            let place = skeleton.mirrored(.zero)
            #expect(place == (name == "front" || name == "back" ? SIMD3(3, 0, 0) : SIMD3(0, 0, 3)), "\(name)")
            #expect(try JSONDecoder().decode(Skeleton.self, from: JSONEncoder().encode(skeleton)) == skeleton)
        }
        let first = try JSONDecoder().decode(Skeleton.self, from: Data(#"{"bones":[],"nextID":0}"#.utf8))
        #expect(first == Skeleton())
        var turned = Skeleton()
        turned.facing = Facing(forward: SIMD3(0.5, 0, 1), up: SIMD3(0.1, 1, 0))
        turned.center = 0.25
        let loaded = try JSONDecoder().decode(Skeleton.self, from: JSONEncoder().encode(turned))
        #expect(simd_distance(loaded.facing.forward, turned.facing.forward) < 1e-6 && simd_distance(loaded.facing.up, turned.facing.up) < 1e-6 && loaded.center == 0.25)
    }
}

/// Several characters that move at the same time.
@MainActor
struct SceneMotionTests {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []
    private static let size = CGSize(width: 1210, height: 834)

    /// Two people next to each other, walking and waving.
    private func editor(_ mode: EditorMode) -> (Editor, hero: UUID, friend: UUID) {
        var project = RigidPartTests.rigged(Body.grown, .person)
        let meshes = project.layers.map(\.mesh)
        let clips = [Motion.walk, .wave].map { $0.clip(named: $0.rawValue, skeleton: project.skeleton, meshes: meshes)! }
        project.clips = [clips[0]]
        project.objects[0].name = "Hero"
        let hero = project.activeObjectID
        var friend = project.activeObject.copied(named: "Friend")
        friend.clips = [clips[1]]
        friend.transform(by: simd_float4x4(translation: SIMD3(2, 0, 0)))
        project.add(friend)
        project.activate(hero)
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = mode
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 0), yaw: 0, pitch: 0, distance: 8)
        Self.editors.append(editor)
        return (editor, hero, friend.id)
    }

    private func touch(_ point: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(point, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    @Test func everyoneFollowsThePlayhead() throws {
        let (editor, hero, friend) = editor(.animate), animation = editor.animation!
        animation.setTime(12)
        #expect(animation.sceneTime == 0.5)
        let arm = Humanoid.bone("Upper Arm.R", in: editor.project), wave = editor.project.objects[1].clips[0]
        let pose = try #require(animation.otherPoses[friend])
        #expect(animation.otherPoses[hero] == nil && pose(arm).matches(wave.pose(of: arm, at: 12)) && !pose(arm).matches(.rest))
        var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        animation.decorate(&frame, size: Self.size)
        #expect(Set(frame.objectPoses.keys) == [friend])
        // Hidden objects have nothing to do.
        editor.updateObject(friend) { $0.isVisible = false }
        #expect(animation.otherPoses.isEmpty)
    }

    @Test func aTapContinuesWithAnotherCharacter() throws {
        let (editor, hero, friend) = editor(.animate), animation = editor.animation!
        animation.setTime(6)
        animation.select(Humanoid.bone("Head", in: editor.project))
        animation.selectKeys(animation.shownClip.allKeys)
        animation.tap(touch(SIMD3(2, 1.1, 0.12), editor))
        #expect(editor.project.activeObjectID == friend)
        #expect(animation.shownClip.name == "wave" && animation.selection == nil && animation.selectedKeys.isEmpty)
        // It stays in the pose that it had.
        #expect(animation.time == 6 && animation.otherPoses.keys.contains(hero))
        #expect(editor.notice != nil)
        animation.select(Humanoid.bone("Shin.L", in: editor.project))
        animation.togglePin()
        let own = animation.pins
        animation.tap(touch(SIMD3(0, 1.1, 0.12), editor))
        #expect(editor.project.activeObjectID == hero && animation.shownClip.name == "walk")
        #expect(animation.pins != own && animation.chosenPins[friend] == own)
        // Nothing of this belongs into the history.
        #expect(!editor.canUndo)
    }

    /// The name at the start of the timeline opens a list of them.
    @Test func everythingWithTilesCanBeChosen() throws {
        var project = Project.starter()
        project.objects = [SamplePiece.crate.project.activeObject, .empty(named: "Nothing"), SamplePiece.cat.project.activeObject]
        project.activeObjectID = project.objects[2].id
        let editor = Editor(document: ProjectDocument(project: project)), animation = editor.animation!
        editor.mode = .animate
        #expect(animation.objects.map(\.name) == ["Crate", "Cat"] && animation.clips.count == 1)
        // What moves already comes first.
        #expect(animation.objectGroups.map { $0.map(\.name) } == [["Cat"], ["Crate"]])
        editor.activate(animation.objects[0].id)
        #expect(animation.clips.isEmpty && editor.project.activeObject.name == "Crate" && !editor.canUndo)
        // The one in hand is part of the list, even without any tiles.
        editor.activate(project.objects[1].id)
        #expect(animation.objects.map(\.name) == ["Crate", "Nothing", "Cat"])
    }

    @Test func playingGoesOnWhileCharactersChange() async throws {
        let (editor, _, friend) = editor(.animate), animation = editor.animation!
        animation.play()
        for _ in 0..<100 where animation.sceneTime < 0.1 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(animation.isPlaying && animation.sceneTime >= 0.1)
        editor.continueWith(friend)
        #expect(animation.isPlaying && abs(animation.time - animation.sceneTime * 24) < 0.01)
        animation.pause()
        #expect(!animation.isPlaying && animation.time == animation.time.rounded())
        // Even something without motion of its own can watch the others.
        editor.addObject()
        #expect(animation.clip == nil && animation.canPlay)
        editor.change { project in for object in project.objects.indices { project.objects[object].clips = [] } }
        #expect(!animation.canPlay)
    }

    @Test func anotherClipPlaysOn() async throws {
        let (editor, _, friend) = editor(.animate), animation = editor.animation!
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) } }
        animation.duplicateClip()
        let (first, second) = (animation.clips[0].id, animation.clips[1].id)
        // Without playing, the moment stays the same.
        animation.setTime(6)
        animation.showClip(first)
        #expect(!animation.isPlaying && animation.time == 6 && animation.clip?.id == first)
        animation.play()
        try await wait { animation.sceneTime > 0.4 }
        let other = animation.frame(of: editor.project.objects.first { $0.id == friend }!)
        animation.showClip(second)
        // It starts from its beginning, and nobody else notices.
        #expect(animation.isPlaying && animation.clip?.id == second && animation.time == 0 && animation.frame(of: editor.project.objects.first { $0.id == friend }!) == other)
        try await wait { animation.time > 2 }
        #expect(animation.isPlaying && animation.time > 2)
        // The same one again changes nothing.
        let now = animation.time
        animation.showClip(second)
        #expect(animation.isPlaying && animation.time == now)
        animation.pause()
    }

    @Test func withoutALoopTheClipPlaysOnce() async throws {
        let (editor, _, friend) = editor(.animate), animation = editor.animation!
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) } }
        // One round takes a quarter of a second.
        animation.setSpeed(4)
        animation.play()
        try await wait { animation.sceneTime > 0.3 }
        #expect(animation.isPlaying && animation.time < 24)
        // Switched off on the way, the round is still played to its end, and then everyone stops.
        let now = animation.time
        animation.setLoops(false)
        #expect(animation.isPlaying && animation.time == now && abs(animation.frame(of: editor.project.objects[0]) - now) < 1e-6)
        try await wait { !animation.isPlaying }
        #expect(!animation.isPlaying && animation.time == 24 && animation.frame == 24)
        let other = animation.frame(of: editor.project.objects[1])
        try await Task.sleep(for: .milliseconds(60))
        #expect(animation.frame(of: editor.project.objects[1]) == other)
        // The next time it begins again.
        animation.play()
        #expect(animation.isPlaying && animation.time == 0 && animation.sceneTime == 0)
        animation.setLoops(true)
        try await wait { animation.sceneTime > 0.3 }
        #expect(animation.isPlaying)
        // Everyone else follows their own clip.
        editor.updateObject(friend) { $0.clips[0].loops = false }
        let clip = editor.project.objects[1].clips[0]
        try await wait { animation.sceneTime > clip.duration + 0.1 }
        #expect(animation.isPlaying && animation.frame(of: editor.project.objects[1]) == Double(clip.frameCount))
        animation.pause()
    }

    @Test func everyoneKeepsTheirOwnSpeed() async throws {
        let (editor, hero, friend) = editor(.animate), animation = editor.animation!
        editor.updateObject(friend) { $0.clips[0].speed = 0.5 }
        animation.setSpeed(2)
        animation.setTime(12)
        // Twelve frames at double speed take a quarter of a second, and half as fast that is three frames.
        #expect(animation.sceneTime == 0.25)
        #expect(animation.frame(of: editor.project.objects[1]) == 3)
        animation.play()
        for _ in 0..<100 where animation.sceneTime < 0.35 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(animation.sceneTime >= 0.35 && abs(animation.time - (animation.sceneTime * 48).truncatingRemainder(dividingBy: 24)) < 0.01)
        // Nobody jumps when the speed changes, and nobody jumps when another one is taken in hand.
        let own = animation.time, other = animation.frame(of: editor.project.objects[1])
        animation.setSpeed(0.75)
        #expect(animation.time == own && animation.frame(of: editor.project.objects[1]) == other)
        editor.continueWith(friend)
        #expect(abs(animation.time - other) < 1e-6 && abs(animation.frame(of: editor.project.objects[0]) - own) < 1e-6)
        animation.pause()
        #expect(editor.project.objects[0].clips[0].speed == 0.75 && editor.project.activeObjectID != hero)
    }

    @Test func posesFitCharactersThatStandDifferently() throws {
        let (editor, hero, friend) = editor(.animate), animation = editor.animation!
        let turn = simd_float4x4(translation: .zero, rotation: simd_quatf(angle: .pi / 3, axis: .up), scale: SIMD3(repeating: 2))
        editor.updateObject(friend) { object in
            object.clips = []
            object.transform(by: turn)
        }
        animation.setTime(6)
        animation.copyPose()
        let hips = Humanoid.bone("Hips", in: editor.project), arm = Humanoid.bone("Upper Arm.L", in: editor.project)
        let old = animation.currentPose(hips), oldArm = animation.currentPose(arm)
        editor.continueWith(friend)
        animation.setTime(0)
        animation.pastePose()
        #expect(animation.currentPose(arm).matches(oldArm.turned(by: turn.nearestTurn)))
        #expect(simd_distance(animation.currentPose(hips).translation, turn.transform(direction: old.translation)) < 1e-3)
        #expect(simd_length(old.translation) > 0.001 && editor.project.activeObjectID != hero)
    }

    @Test func riggingChangesObjectsToo() throws {
        let (editor, hero, friend) = editor(.rig), rig = editor.rigging!
        rig.select(try #require(editor.project.skeleton.bones.last).id)
        rig.tap(touch(SIMD3(2.2, 0.9, 0.12), editor))
        #expect(editor.project.activeObjectID == friend && rig.selection == nil && rig.tool == .select)
        // An object without bones starts from the beginning, and nothing of the other one is left.
        editor.addObject()
        #expect(rig.tool == .add && rig.chainStart == nil && rig.trail.isEmpty)
        rig.tap(touch(SIMD3(0, 0.9, 0.12), editor))
        #expect(editor.project.activeObjectID == hero && rig.tool == .select && rig.chainStart == nil)
        rig.tool = .paint
        let before = editor.project.objects.map { $0.layers[0].mesh.revision }
        rig.tap(touch(SIMD3(2.2, 0.9, 0.12), editor))
        #expect(editor.project.activeObjectID == friend && editor.project.objects.map { $0.layers[0].mesh.revision } == before)
    }
}
