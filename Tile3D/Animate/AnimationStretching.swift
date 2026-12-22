import SwiftUI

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
        let result = keyDrag.clip.stretched(keyDrag.keys, from: anchor, end: end, to: frame)
        stretch = StretchLabel(length: result.length, share: Double(result.length) / Double(abs(end - anchor)), limit: result.limit)
        guard result.keys != selectedKeys else { return }
        changeClip { $0.tracks = result.clip.tracks }
        selectedKeys = result.keys
    }

    /// Takes hold of the end of the clip.
    func beginLengthDrag() {
        guard let clip else { return }
        pause()
        keyDrag = (clip, selectedKeys)
        editor.beginChange()
    }

    func dragLength(to frames: Int) {
        guard let keyDrag else { return }
        let result = setLength(frames, of: keyDrag.clip, keeping: keyDrag.keys)
        stretch = StretchLabel(length: result.length, share: Double(result.length) / Double(max(keyDrag.clip.frameCount, 1)), limit: result.limit)
    }

    /// Changes the length. Starting from the clip as it was at first, nothing gets lost by going back and forth.
    @discardableResult
    func setLength(_ frames: Int, of original: Clip, keeping keys: Set<KeyID> = []) -> Clip.Stretched {
        let result = original.resized(to: frames, keysFollow: keysFollowLength), old = shownClip.frameCount
        guard result.length != old else { return result }
        changeClip { ($0.frameCount, $0.tracks) = (result.clip.frameCount, result.clip.tracks) }
        if keysFollowLength {
            let share = Double(result.length) / Double(max(original.frameCount, 1))
            selectedKeys = Set(keys.map { KeyID(target: $0.target, frame: Int((Double($0.frame) * share).rounded())) })
            // The playhead stays with the pose that it shows.
            time = (time * Double(result.length) / Double(max(old, 1))).rounded()
        }
        time = min(time, Double(result.length))
        return result
    }

    /// Whether there is something that can take more or less time.
    var canRetime: Bool { shownClip.hasKeys && (selectedKeys.isEmpty || selectedSpan != nil) }

    /// Gives the selected keys more or less time, or the whole clip when none are selected.
    func retime(by factor: Double) {
        guard let clip, canRetime else { return }
        pause()
        let result = clip.retimed(selectedKeys, by: factor), old = selectedSpan.map { $0.upperBound - $0.lowerBound } ?? clip.frameCount
        let label = StretchLabel(length: result.length, share: Double(result.length) / Double(max(old, 1)), limit: result.limit)
        editor.notice = Editor.Notice(text: "\(label.text)", symbol: "timer")
        guard result.length != old else { return }
        let isWhole = selectedKeys.isEmpty
        changeClip { ($0.frameCount, $0.tracks) = (result.clip.frameCount, result.clip.tracks) }
        if isWhole { time = (time * Double(result.length) / Double(old)).rounded() } else { selectedKeys = result.keys }
        validate()
    }
}
