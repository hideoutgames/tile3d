import QuartzCore

extension AnimationController {
    /// The whole frame under the playhead.
    var frame: Int { isPlaying ? Int(time) : Int(time.rounded()) }

    func setTime(_ frame: Double) {
        pause()
        loose = [:]
        time = min(max(frame, 0), Double(shownClip.frameCount))
    }

    func step(by frames: Int) { setTime(Double(frame + frames)) }

    func goToPreviousKey() { setTime(Double(shownClip.keyFrame(before: time) ?? 0)) }
    func goToNextKey() { setTime(Double(shownClip.keyFrame(after: time) ?? shownClip.frameCount)) }

    func togglePlayback() { isPlaying ? pause() : play() }

    func play() {
        guard let clip, clip.hasKeys else { return }
        cancelStroke()
        loose = [:]
        if time >= Double(clip.frameCount) { time = 0 }
        isPlaying = true
        clock.start { [weak self] seconds in
            self?.advance(by: seconds)
            return self?.isPlaying ?? false
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        clock.stop()
        time = time.rounded(.down)
    }

    private func advance(by seconds: Double) {
        guard let clip else { return pause() }
        let end = Double(clip.frameCount), next = time + seconds * Double(clip.framesPerSecond)
        if next < end {
            time = next
        } else if clip.loops {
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
