import QuartzCore

extension AnimationController {
    /// The whole frame under the playhead.
    var frame: Int { isPlaying ? Int(time) : Int(time.rounded()) }

    func setTime(_ frame: Double) {
        pause()
        loose = [:]
        time = min(max(frame, 0), Double(shownClip.frameCount))
        synchronize()
    }

    /// Brings all other objects to the moment that the playhead shows.
    private func synchronize() {
        sceneTime = time / shownClip.rate
        starts = [:]
    }

    /// The frame that an object other than the active one shows of its clip.
    func frame(of object: SceneObject) -> Double { clip(of: object)?.frame(after: sceneTime - starts[object.id, default: 0]) ?? 0 }

    /// Everything between these two is one step to undo.
    func beginSpeedDrag() {
        speedBefore = shownClip.speed
        editor.beginChange(.speed)
    }

    func endSpeedDrag() {
        if shownClip.speed == speedBefore { editor.cancelChange() } else { editor.endChange() }
    }

    /// Plays faster or slower from here on. No key moves, and nobody jumps.
    func setSpeed(_ speed: Double) {
        guard speed != shownClip.speed else { return }
        changeClip(.speed) { $0.speed = speed }
        if isPlaying { keepRound() } else { synchronize() }
    }

    /// Without a loop, the clip plays once and stops at its end. A round that is on its way goes on either way.
    func setLoops(_ loops: Bool) {
        guard clip != nil else { return }
        changeClip(StepName("Loop", "repeat")) { $0.loops = loops }
        if isPlaying { keepRound() }
    }

    /// Remembers when the round began that the clip in hand is in, so that it stays where it is among the others.
    func keepRound() { starts[editor.project.activeObjectID] = sceneTime - time / shownClip.rate }

    func step(by frames: Int) { setTime(Double(frame + frames)) }

    func goToPreviousKey() { setTime(Double(shownClip.keyFrame(before: time) ?? 0)) }
    func goToNextKey() { setTime(Double(shownClip.keyFrame(after: time) ?? shownClip.frameCount)) }

    func togglePlayback() { isPlaying ? pause() : play() }

    /// Whether anything in the scene moves.
    var canPlay: Bool { shownClip.hasKeys || !otherClips.isEmpty }

    /// What the other objects do meanwhile. Everyone plays along, each in the clip that it showed last.
    private var otherClips: [UUID: Clip] {
        let project = editor.project
        return Dictionary(uniqueKeysWithValues: project.objects.compactMap { object in
            guard object.id != project.activeObjectID, object.isVisible, let clip = clip(of: object), clip.hasKeys else { return nil }
            return (object.id, clip)
        })
    }

    /// How the other objects stand right now.
    var otherPoses: [UUID: (TrackTarget) -> Pose] {
        Dictionary(uniqueKeysWithValues: otherClips.map { object, clip in
            let frame = clip.frame(after: sceneTime - starts[object, default: 0]), time = isPlaying && isStepped ? frame.rounded(.down) : frame
            return (object, { clip.pose(of: $0, at: time) })
        })
    }

    func play() {
        guard canPlay else { return }
        cancelStroke()
        loose = [:]
        if time >= Double(shownClip.frameCount) { setTime(0) }
        isPlaying = true
        // A view that is on its way out can keep this controller alive for longer than its project.
        clock.start { [weak editor] seconds in
            guard let animation = editor?.animation else { return false }
            animation.advance(by: seconds)
            return animation.isPlaying
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        clock.stop()
        time = time.rounded(.down)
    }

    private func advance(by seconds: Double) {
        let clip = shownClip, end = Double(clip.frameCount), next = time + seconds * clip.rate
        sceneTime += seconds
        if next < end {
            time = next
        } else if clip.loops || !clip.hasKeys {
            time = next.truncatingRemainder(dividingBy: end)
        } else {
            pause()
            time = end
        }
    }
}

/// Reports the time that passes between images on the screen.
final class PlaybackClock: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var tick: ((Double) -> Bool)?

    var isRunning: Bool { link != nil }

    /// Calls `tick` with seconds until it returns false or `stop` is called.
    func start(_ tick: @escaping (Double) -> Bool) {
        stop()
        self.tick = tick
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        // After a hiccup the motion goes on instead of jumping ahead.
        let seconds = min(max(link.targetTimestamp - last, 0), 0.1)
        last = link.targetTimestamp
        if tick?(seconds) != true { stop() }
    }
}
