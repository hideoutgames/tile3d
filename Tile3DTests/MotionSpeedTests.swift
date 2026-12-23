import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// How long rigging and playback take. Set TILE3D_SPEED to measure.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil), .serialized)
struct MotionSpeedTests {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    /// Half of all runs are faster than this, in milliseconds.
    @discardableResult
    private func measure<Result>(_ what: String, runs: Int = 9, _ work: () throws -> Result) rethrows -> Result {
        var times: [Double] = [], result: Result!
        for _ in 0..<runs {
            let start = ContinuousClock.now
            result = try work()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        print("SPEED | \(what): \(times.sorted()[runs / 2].formatted(.number.precision(.fractionLength(2)))) ms")
        return result
    }

    private func animated(_ project: Project, _ style: WeightStyle, _ name: String) -> Project {
        var project = project
        let meshes = project.layers.map(\.mesh)
        project.skeleton = measure("\(name), fitting a skeleton", runs: 3) { Skeleton.fitted(.person, to: meshes, pixel: Figure.pixel)! }
        project.skeleton.weightStyle = style
        measure("\(name), \(style) weights", runs: 1) { project.addMissingWeights() }
        project.clips = [measure("\(name), ready made walk", runs: 3) { Motion.walk.clip(named: "Walk", skeleton: project.skeleton, meshes: meshes)! }]
        return project
    }

    private func play(_ project: Project, _ name: String) throws {
        let editor = Editor(document: ProjectDocument(project: project)), size = CGSize(width: 1210, height: 834)
        Self.editors.append(editor)
        editor.mode = .animate
        editor.frameModel()
        let animation = editor.animation!
        animation.isPlaying = true
        defer { animation.isPlaying = false }
        func encode(_ shift: Double) throws -> (frame: Double, all: Double, graphics: Double) {
            (animation.time, animation.sceneTime) = (shift, shift / 24)
            let start = ContinuousClock.now
            let frame = editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: size, isPreview: false)
            let half = ContinuousClock.now
            let commands = try Look.encode(frame, width: Int(size.width), height: Int(size.height), scale: 2).commands
            let end = ContinuousClock.now
            commands.commit()
            commands.waitUntilCompleted()
            return ((half - start) / .milliseconds(1), (end - start) / .milliseconds(1), (commands.gpuEndTime - commands.gpuStartTime) * 1000)
        }
        let first = try encode(0), steps = try (1..<60).map { try encode(Double($0) * 0.4) }
        func middle(_ values: [Double]) -> String { values.sorted()[values.count / 2].formatted(.number.precision(.fractionLength(2))) }
        print("SPEED | \(name), playing: main thread \(middle(steps.map(\.all))) ms, of that \(middle(steps.map(\.frame))) ms for the pose, graphics \(middle(steps.map(\.graphics))) ms, first image \(middle([first.all])) ms")
    }

    @Test(arguments: [WeightStyle.rigid, .smooth]) func aModelWithManyTiles(style: WeightStyle) throws {
        // Six parts with six sides each.
        let project = animated(Body.dense(tilesAlongSide: 24), style, "\(style)")
        print("SPEED | \(project.layers[0].mesh.faces.count) tiles")
        let layer = project.layers[0]
        measure("\(style), taking apart") { layer.mesh.takenApart() }
        try play(project, "\(style)")
    }

    @Test func aCrowd() throws {
        var project = animated(Body.dense(tilesAlongSide: 10), .rigid, "crowd")
        let one = project.activeObject
        for index in 1..<6 {
            var friend = one.copied(named: "Friend \(index)")
            friend.transform(by: simd_float4x4(translation: SIMD3(Float(index) * 1.5, 0, 0), rotation: simd_quatf(angle: Float(index), axis: .up)))
            project.objects.append(friend)
        }
        print("SPEED | \(project.allLayers.reduce(0) { $0 + $1.mesh.faces.count }) tiles in 6 characters")
        try play(project, "crowd")
    }

    /// What the gallery has to know before it can show anything.
    @Test func readyMadeMotion() throws {
        for (name, kind, body) in [("many tiles", SkeletonKind.person, Body.dense(tilesAlongSide: 24)), ("dog", .animal, Body.dog()), ("bird", .bird, Body.bird)] {
            var project = body
            project.skeleton = Skeleton.fitted(kind, to: project.layers.map(\.mesh), pixel: Figure.pixel)!
            project.addMissingWeights()
            let meshes = project.layers.map(\.mesh), skeleton = project.skeleton
            let puppet = measure("\(name), puppet", runs: 5) { Puppet(skeleton: skeleton, meshes: meshes) }
            for motion in Motion.all(for: skeleton) { measure("\(name), \(motion)", runs: 5) { motion.clip(named: "", for: puppet) } }
            // The gallery draws every one of them on the main thread, with a break in between.
            let walk = try #require(Motion.walk.clip(named: "", for: puppet)), size = MotionGrid.picture
            var frame = SceneFrame(project: project, camera: OrbitCamera(), plane: WorkPlane(), colors: Look.colors()), time = 0.0
            measure("\(name), one picture") {
                time += 1.7
                frame.apply { walk.pose(of: $0, at: time) }
                return Renderer.pictures?.picture(of: frame, width: Int(size.width * 2), height: Int(size.height * 2))
            }
            // Every touch on a bone makes another skeleton.
            var shift: Float = 0
            measure("\(name), roles while a bone is dragged") {
                var dragged = Skeleton(), ids: [Int: Int] = [:]
                shift += 1e-3
                for bone in skeleton.bones { ids[bone.id] = dragged.add(name: "Bone", parent: bone.parent.flatMap { ids[$0] }, head: bone.head + shift, tail: bone.tail) }
                return dragged.withRoles
            }
            measure("\(name), roles of the same skeleton") { skeleton.withRoles }
        }
    }
}
