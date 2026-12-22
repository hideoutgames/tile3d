import SwiftUI
import simd

/// What a finger holds while the rig is tried out.
struct TestGrab {
    var bone: Int
    var place: SIMD3<Float>
    /// From the joint that turns to the place that was grabbed. Nil when a whole limb reaches for the finger.
    var lever: SIMD3<Float>?
}

/// Pulling at the model to see how it follows its bones. Everything springs back afterward.
extension RigController {
    /// The bone under a finger, or the bone that moves the tile there.
    func testGrab(_ touch: CanvasTouch) -> TestGrab? {
        var found: (bone: Bone, place: SIMD3<Float>)?
        if let bone = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size).flatMap({ skeleton.bone($0.bone) }) {
            guard let distance = touch.ray.distance(toPlaneAt: (bone.head + bone.tail) / 2, normal: touch.camera.back) else { return nil }
            found = (bone, touch.ray.point(at: distance))
        } else if let bone = bones(under: touch).first, let hit = volume(touch) {
            found = (bone, hit.near)
        }
        guard let (bone, place) = found else { return nil }
        // The end of an arm or leg takes the rest of it along.
        if skeleton.children(of: bone.id).isEmpty, skeleton.limb(endingAt: bone.id).count > 1 { return TestGrab(bone: bone.id, place: place) }
        // Close to the joint a small movement would turn the bone wildly, so the whole bone is the lever there.
        let lever = place - bone.head
        return TestGrab(bone: bone.id, place: place, lever: length(lever) > bone.length * 0.35 ? lever : bone.tail - bone.head)
    }

    func beginTest(_ touch: CanvasTouch) {
        guard let grab = testGrab(touch) else { return }
        stopTest()
        selection = BoneSelection(bone: grab.bone)
        stroke = .test(grab)
    }

    func continueTest(_ grab: TestGrab, _ touch: CanvasTouch) {
        guard let distance = touch.ray.distance(toPlaneAt: grab.place, normal: touch.camera.back) else { return }
        let offset = touch.ray.point(at: distance) - grab.place
        guard let lever = grab.lever else {
            guard let bone = skeleton.bone(grab.bone) else { return }
            testPose = skeleton.reach(bone.id, to: bone.tail + offset) { _ in .rest }
            return
        }
        guard length(lever + offset) > 1e-4 else { return }
        testPose = [grab.bone: Pose(rotation: simd_quatf(turning: lever, to: lever + offset))]
    }

    func stopTest() {
        springTask?.cancel()
        springTask = nil
        testPose = [:]
    }

    /// Lets everything swing back to rest.
    func releaseTest() {
        guard !testPose.isEmpty, !UIAccessibility.isReduceMotionEnabled else { return stopTest() }
        let start = testPose.mapValues(\.rotation.turnVector)
        springTask = Task { [weak self] in
            let began = ContinuousClock.now
            while true {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled, let self else { return }
                let t = Float((ContinuousClock.now - began) / .seconds(1))
                guard t < 0.7 else { return stopTest() }
                testPose = start.mapValues { Pose(rotation: simd_quatf(turnVector: $0 * exp(-8 * t) * cos(13 * t))) }
            }
        }
    }
}
