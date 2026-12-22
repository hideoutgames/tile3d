import SwiftUI

/// One line of the timeline.
struct TimelineRow {
    var target: TrackTarget
    var name: String
    var track: Track?

    var frames: [Int] { track?.keys.map(\.frame) ?? [] }
}

/// Selecting, moving and changing keys.
extension AnimationController {
    /// Parts with keys come first, then the rest of what can be posed.
    var rows: [TimelineRow] {
        let clip = shownClip, project = editor.project
        let all = project.animatedParts.map { TimelineRow(target: $0.target, name: $0.name, track: clip.track($0.target)) }
        return all.filter { $0.track != nil } + all.filter { row in
            guard row.track == nil else { return false }
            if case .layer = row.target { return !project.hasRig || row.target == selection }
            return true
        }
    }

    func selectKeys(_ keys: Set<KeyID>) { selectedKeys = keys }

    /// The first and last frame of the selected keys, when there is a stretch of time between them.
    var selectedSpan: ClosedRange<Int>? {
        let frames = selectedKeys.map(\.frame)
        guard let first = frames.min(), let last = frames.max(), first < last else { return nil }
        return first...last
    }

    /// Starts moving keys. Grabbing one that is not selected selects it.
    func beginKeyDrag(_ keys: Set<KeyID>) {
        guard let clip else { return }
        pause()
        if !keys.isSubset(of: selectedKeys) { selectedKeys = keys }
        keyDrag = (clip, selectedKeys)
        editor.beginChange()
    }

    func dragKeys(by offset: Int) {
        guard let keyDrag else { return }
        var moved = keyDrag.clip
        let keys = moved.moveKeys(keyDrag.keys, by: offset)
        guard keys != selectedKeys else { return }
        changeClip { $0.tracks = moved.tracks }
        selectedKeys = keys
    }

    /// Spreads the selected keys out from one of their ends until the other end reaches a frame.
    func stretchKeys(from anchor: Int, end: Int, to frame: Int) {
        guard let keyDrag, end != anchor else { return }
        var moved = keyDrag.clip
        let factor = Double(frame - anchor) / Double(end - anchor)
        guard factor > 0, let keys = moved.stretchKeys(keyDrag.keys, from: anchor, by: factor), keys != selectedKeys else { return }
        changeClip { $0.tracks = moved.tracks }
        selectedKeys = keys
    }

    /// How far the dragged keys have really moved.
    var keyDragOffset: Int {
        guard let before = keyDrag?.keys.map(\.frame).min(), let now = selectedKeys.map(\.frame).min() else { return 0 }
        return now - before
    }

    func endKeyDrag() {
        guard let keyDrag else { return }
        self.keyDrag = nil
        if selectedKeys == keyDrag.keys { editor.cancelChange() } else { editor.endChange() }
    }

    func cancelKeyDrag() {
        guard let keyDrag else { return }
        self.keyDrag = nil
        selectedKeys = keyDrag.keys
        editor.cancelChange()
    }

    func deleteSelectedKeys() {
        guard !selectedKeys.isEmpty else { return }
        let keys = selectedKeys
        changeClip { $0.removeKeys(keys) }
        validate()
    }

    func duplicateSelectedKeys() {
        guard var next = clip, let copies = next.duplicateKeys(selectedKeys) else { return }
        changeClip { $0 = next }
        selectedKeys = copies
        if let frame = copies.map(\.frame).min() { newestKeys = (frame, newestKeys.count + 1) }
    }

    var selectedEasing: Easing? { clip?.easing(of: selectedKeys) }

    func setSelectedEasing(_ easing: Easing) {
        let keys = selectedKeys
        changeClip { $0.setEasing(easing, of: keys) }
    }
}
