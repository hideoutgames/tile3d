import Foundation
import simd
@testable import Tile3D

/// A small adventurer with a rig and three animations. Looks along positive z.
enum Hero {
    static func project() -> Project {
        var body = Sculptor(), sword = Sculptor(), shield = Sculptor()
        var skeleton = Skeleton()
        func bone(_ name: String, _ parent: Int?, _ head: SIMD3<Float>, _ tail: SIMD3<Float>) -> Int {
            skeleton.add(name: name, parent: parent, head: head / 16, tail: tail / 16)
        }
        let hips = bone("Hips", nil, SIMD3(0, 10, 0), SIMD3(0, 14, 0))
        let chest = bone("Chest", hips, SIMD3(0, 14, 0), SIMD3(0, 23, 0))
        let head = bone("Head", chest, SIMD3(0, 23, 0), SIMD3(0, 38, 0))
        let leftArm = bone("Left Arm", chest, SIMD3(8, 22, 0), SIMD3(8, 12, 0))
        let rightArm = bone("Right Arm", chest, SIMD3(-8, 22, 0), SIMD3(-8, 12, 0))
        let leftLeg = bone("Left Leg", hips, SIMD3(3, 10, 0), SIMD3(3, 0, 0))
        let rightLeg = bone("Right Leg", hips, SIMD3(-3, 10, 0), SIMD3(-3, 0, 0))

        /// Every block follows one bone, so its tiles never bend.
        func part(_ bone: Int, of target: inout Sculptor, _ build: (inout Sculptor) -> Void) {
            var piece = Sculptor()
            build(&piece)
            piece.mesh.updateVertices(piece.mesh.vertices.indices) { _, vertex in vertex.setWeight(1, of: bone) }
            target.mesh.append(piece.mesh)
        }

        for (bone, x) in [(leftLeg, Float(1)), (rightLeg, -6)] {
            part(bone, of: &body) { $0.box(SIMD3(x, 0, -3), SIMD3(5, 10, 6)) { side in side == .bottom ? Skin(5, 2, 5, 0) : side == .top ? nil : Skin(7, 14, 0, 6) } }
        }
        part(chest, of: &body) {
            $0.box(SIMD3(-6, 10, -4), SIMD3(12, 13, 8)) { side in
                switch side {
                case .front: Skin(4, 14, 2, 0)
                case .back: Skin(5, 14, 2, 0)
                case .left, .right: Skin(5, 14, 4, 0)
                case .top: Skin(5, 14, 1, 3)
                case .bottom: Skin(5, 14, 1, 7)
                }
            }
        }
        for (bone, x) in [(leftArm, Float(6)), (rightArm, -10)] {
            part(bone, of: &body) {
                $0.box(SIMD3(x, 12, -2), SIMD3(4, 11, 4)) { side in side == .top ? Skin(6, 14, 0, 0) : side == .bottom ? Skin(6, 14, 0, 10) : Skin(6, 14, 0, 2) }
            }
        }
        part(head, of: &body) {
            let low = SIMD3<Float>(-8, 23, -7), size = SIMD3<Float>(16, 15, 14)
            $0.box(low, size) { side in
                switch side {
                case .front: Skin(0, 14)
                case .back: Skin(2, 14)
                case .right: Skin(1, 14)
                case .top: Skin(3, 14)
                case .bottom: Skin(6, 14, 0, 9)
                case .left: nil
                }
            }
            // The other side of the face is the same picture, looking the other way.
            $0.quad([SIMD3(-8, 23, -7), SIMD3(-8, 23, 7), SIMD3(-8, 38, 7), SIMD3(-8, 38, -7)], x: 16, y: 224, width: 14, height: 15, isMirrored: true)
        }

        // The sword points forward and up from the right hand.
        part(rightArm, of: &sword) {
            $0.box(SIMD3(-9, 12, -4), SIMD3(2, 2, 5)) { side in side == .front ? nil : Skin(5, 1, 1, 0) }
            $0.box(SIMD3(-11, 12, 1), SIMD3(6, 2, 2)) { _ in Skin(4, 9, 3, 3) }
            $0.box(SIMD3(-9, 12, 3), SIMD3(2, 2, 13)) { side in side == .back || side == .front ? nil : Skin(3, 9, 0, 0) }
            $0.map([SIMD3(-9, 12, 16), SIMD3(-7, 12, 16), SIMD3(-8, 14, 19)]) { SIMD2(49 + ($0.x + 8), 146 + ($0.y - 12)) }
            $0.map([SIMD3(-9, 14, 16), SIMD3(-9, 12, 16), SIMD3(-8, 14, 19)]) { SIMD2(49 + ($0.y - 12) / 2, 146 + ($0.z - 16)) }
            $0.map([SIMD3(-7, 12, 16), SIMD3(-7, 14, 16), SIMD3(-8, 14, 19)]) { SIMD2(49 + ($0.y - 12) / 2, 146 + ($0.z - 16)) }
            $0.map([SIMD3(-7, 14, 16), SIMD3(-9, 14, 16), SIMD3(-8, 14, 19)]) { SIMD2(49 + ($0.x + 8) / 2, 146 + ($0.z - 16)) }
        }
        // A round shield on the left arm.
        part(leftArm, of: &shield) {
            let corners = [SIMD2<Float>(-3, -7), SIMD2(3, -7), SIMD2(7, -3), SIMD2(7, 3), SIMD2(3, 7), SIMD2(-3, 7), SIMD2(-7, 3), SIMD2(-7, -3)]
            func ring(_ x: Float) -> [SIMD3<Float>] { corners.map { SIMD3(x, 15 - $0.y, -$0.x) } }
            let inner = ring(10), outer = ring(12)
            for index in 0..<8 {
                let next = (index + 1) % 8
                $0.quad([outer[next], outer[index], inner[index], inner[next]], x: 48, y: 144, width: 6, height: 2)
            }
            for order in [[7, 2, 1, 0], [6, 3, 2, 7], [5, 4, 3, 6]] {
                $0.map(order.map { outer[$0] }) { SIMD2(120 - $0.z, 8 - ($0.y - 15)) }
                $0.map(order.reversed().map { inner[$0] }) { SIMD2(120 + $0.z, 40 - ($0.y - 15)) }
            }
        }

        var project = Scene.project("hero", [Thing("Hero", [.init("Body", body), .init("Sword", sword), .init("Shield", shield)])])
        project.skeleton = skeleton
        project.clips = [walk(hips: hips, chest: chest, head: head, arms: (leftArm, rightArm), legs: (leftLeg, rightLeg)),
                         idle(hips: hips, chest: chest, head: head, arms: (leftArm, rightArm)),
                         strike(hips: hips, chest: chest, head: head, arms: (leftArm, rightArm), legs: (leftLeg, rightLeg))]
        for clip in project.clips.indices { project.clips[clip].id = UUID(named: "hero \(project.clips[clip].name)") }
        return project
    }

    // MARK: Animations

    /// Degrees around each axis. Positive x swings a hanging limb backward.
    private static func turn(_ x: Float, _ y: Float = 0, _ z: Float = 0, lift: Float = 0, forward: Float = 0) -> Pose {
        let rotation = simd_quatf(angle: y * .pi / 180, axis: .up) * simd_quatf(angle: x * .pi / 180, axis: .right) * simd_quatf(angle: z * .pi / 180, axis: .forward)
        return Pose(translation: SIMD3(0, lift, forward) / 16, rotation: rotation)
    }

    private static func key(_ clip: inout Clip, _ bone: Int, _ poses: [(Int, Pose)]) {
        clip.updateTrack(.bone(bone)) { track in for (frame, pose) in poses { track.setKey(Keyframe(frame: frame, pose: pose)) } }
    }

    private static func walk(hips: Int, chest: Int, head: Int, arms: (Int, Int), legs: (Int, Int)) -> Clip {
        var clip = Clip(name: "Walk", frameCount: 16, framesPerSecond: 20)
        key(&clip, legs.0, [(0, turn(-34)), (4, turn(0)), (8, turn(34)), (12, turn(0)), (16, turn(-34))])
        key(&clip, legs.1, [(0, turn(34)), (4, turn(0)), (8, turn(-34)), (12, turn(0)), (16, turn(34))])
        key(&clip, arms.0, [(0, turn(24, 0, 4)), (8, turn(-24, 0, 4)), (16, turn(24, 0, 4))])
        key(&clip, arms.1, [(0, turn(-30, 0, -4)), (8, turn(20, 0, -4)), (16, turn(-30, 0, -4))])
        key(&clip, hips, [(0, turn(0, 0, 0, lift: -1)), (4, turn(0, 0, 2, lift: 1)), (8, turn(0, 0, 0, lift: -1)), (12, turn(0, 0, -2, lift: 1)), (16, turn(0, 0, 0, lift: -1))])
        key(&clip, chest, [(0, turn(4, 7)), (8, turn(4, -7)), (16, turn(4, 7))])
        key(&clip, head, [(0, turn(-3, -6)), (4, turn(-1, 0, -2)), (8, turn(-3, 6)), (12, turn(-1, 0, 2)), (16, turn(-3, -6))])
        return clip
    }

    private static func idle(hips: Int, chest: Int, head: Int, arms: (Int, Int)) -> Clip {
        var clip = Clip(name: "Idle", frameCount: 48, framesPerSecond: 24)
        key(&clip, chest, [(0, turn(0)), (24, turn(2, 0, 0, lift: 0.5)), (48, turn(0))])
        key(&clip, head, [(0, turn(0)), (12, turn(1, 5)), (26, turn(-2, 0, 2)), (38, turn(0, -5)), (48, turn(0))])
        key(&clip, arms.0, [(0, turn(0, 0, 4)), (24, turn(-3, 0, 8)), (48, turn(0, 0, 4))])
        key(&clip, arms.1, [(0, turn(-10, 0, -4)), (24, turn(-14, 0, -8)), (48, turn(-10, 0, -4))])
        return clip
    }

    private static func strike(hips: Int, chest: Int, head: Int, arms: (Int, Int), legs: (Int, Int)) -> Clip {
        var clip = Clip(name: "Strike", frameCount: 24, framesPerSecond: 24, loops: false)
        key(&clip, arms.1, [(0, turn(-10)), (7, turn(-165, 0, -12)), (9, turn(-170, 0, -12)), (12, turn(-35, 20)), (15, turn(-28, 24)), (24, turn(-10))])
        key(&clip, arms.0, [(0, turn(0, 0, 4)), (8, turn(-35, 0, 10)), (13, turn(30, 0, 14)), (24, turn(0, 0, 4))])
        key(&clip, chest, [(0, turn(0)), (8, turn(-8, -24)), (12, turn(14, 26)), (15, turn(12, 24)), (24, turn(0))])
        key(&clip, head, [(0, turn(0)), (8, turn(4, 18)), (13, turn(-6, -18)), (24, turn(0))])
        key(&clip, hips, [(0, turn(0)), (8, turn(0, 0, 0, forward: -1)), (12, turn(0, 0, 0, lift: -1, forward: 3)), (24, turn(0))])
        key(&clip, legs.0, [(0, turn(0)), (8, turn(-10)), (12, turn(-28)), (24, turn(0))])
        key(&clip, legs.1, [(0, turn(0)), (8, turn(12)), (12, turn(26)), (24, turn(0))])
        return clip
    }
}
