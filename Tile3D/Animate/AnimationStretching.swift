import SwiftUI

/// What the timeline showed before a change. Whoever drags or steps always starts from here, so nothing gets lost on the way.
struct TimelineState {
    var clip: Clip
    var keys: Set<KeyID>
    var time: Double
}

/// The length of something that is being stretched, and how it compares to before.
struct StretchLabel: Equatable {
    var length: Int
    var share: Double
    var limit: Clip.Limit?

    var text: String {
        let parts = [String(localized: "\(length) Frames"), share.formatted(.percent.precision(.fractionLength(0)))]
        return (parts + [limit?.title].compactMap(\.self)).joined(separator: "  ")
    }
}

extension Clip.Limit {
    var title: String { self == .shortest ? String(localized: "Shortest") : String(localized: "Longest") }
}

/// Giving keys more or less time without changing what they do.
extension AnimationController {
    /// Spreads the selected keys out from one of their ends until the other end reaches a frame.
    func stretchKeys(from anchor: Int, end: Int, to frame: Int) {
        guard let keyDrag, end != anchor else { return }
        let result = keyDrag.clip.stretched(keyDrag.keys, from: anchor, end: end, to: frame), keys = result.keys(keyDrag.keys)
        stretch = StretchLabel(length: result.length, share: Double(result.length) / Double(abs(end - anchor)), limit: result.limit)
        guard keys != selectedKeys else { return }
        changeClip { $0.tracks = result.clip.tracks }
        selectedKeys = keys
    }

    /// Takes hold of the end of the clip.
    func beginLengthDrag() {
        guard clip != nil else { return }
        pause()
        keyDrag = state
        editor.beginChange(StepName("Length", "arrow.left.and.right"))
    }

    func dragLength(to frames: Int) {
        guard let keyDrag else { return }
        let result = setLength(frames, from: keyDrag)
        stretch = StretchLabel(length: result.length, share: Double(result.length) / Double(max(keyDrag.clip.frameCount, 1)), limit: result.limit)
    }

    @discardableResult
    func setLength(_ frames: Int, from start: TimelineState) -> Clip.Stretched {
        let result = start.clip.resized(to: frames, keysFollow: keysFollowLength)
        if result.length != shownClip.frameCount { apply(result, from: start) }
        return result
    }

    /// The selection stays on its keys, and the playhead with the pose that it shows.
    private func apply(_ result: Clip.Stretched, from start: TimelineState) {
        changeClip { ($0.frameCount, $0.tracks) = (result.clip.frameCount, result.clip.tracks) }
        selectedKeys = result.keys(start.keys)
        let marks = [(0, 0)] + result.frames.sorted { $0.key < $1.key } + [(start.clip.frameCount, result.clip.frameCount)]
        guard result.clip.frameCount != start.clip.frameCount, !result.frames.isEmpty,
              let next = marks.firstIndex(where: { Double($0.0) >= start.time }), next > 0 else {
            return time = min(start.time, Double(result.clip.frameCount))
        }
        let (from, to) = (marks[next - 1], marks[next]), share = to.0 > from.0 ? (start.time - Double(from.0)) / Double(to.0 - from.0) : 1
        time = (Double(from.1) + share * Double(to.1 - from.1)).rounded()
    }

    /// Whether there is something that can take more or less time.
    var canRetime: Bool { shownClip.hasKeys && (selectedKeys.isEmpty || selectedSpan != nil) }

    /// Gives the selected keys more or less time, or the whole clip when none are selected.
    func retime(by factor: Double) {
        guard clip != nil, canRetime else { return }
        pause()
        let start = state, result = start.clip.retimed(start.keys, by: factor), old = selectedSpan.map { $0.upperBound - $0.lowerBound } ?? start.clip.frameCount
        let label = StretchLabel(length: result.length, share: Double(result.length) / Double(max(old, 1)), limit: result.limit)
        editor.notice = Editor.Notice(text: "\(label.text)", symbol: "timer")
        guard result.length != old else { return }
        apply(result, from: start)
        validate()
    }
}
