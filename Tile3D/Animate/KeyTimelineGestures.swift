import UIKit

/// What fingers, a Pencil and a pointer do on the timeline.
extension KeyTimelineView {
    // MARK: Picking

    struct Hit {
        var frame: Int
        var keys: Set<KeyID>
    }

    func key(at point: CGPoint, reach: CGFloat = 22) -> Hit? {
        let layout = layout, rows = animation.rows
        guard point.x >= layout.namesWidth else { return nil }
        switch layout.row(at: point.y, rows: rows.count) {
        case .summary:
            return layout.key(at: point.x, in: animation.shownClip.keyFrames, reach: reach)
                .map { Hit(frame: $0, keys: animation.shownClip.keys(at: $0)) }
        case .track(let index):
            return layout.key(at: point.x, in: rows[index].frames, reach: reach)
                .map { Hit(frame: $0, keys: [KeyID(target: rows[index].target, frame: $0)]) }
        case .ruler, nil:
            return nil
        }
    }

    private func isOnRuler(_ point: CGPoint) -> Bool { point.y < TimelineLayout.rulerHeight && point.x >= layout.namesWidth }

    private func isOnSummary(_ point: CGPoint) -> Bool { abs(point.y - layout.middle(of: .summary)) < TimelineLayout.summaryHeight / 2 + 4 }

    /// The grip beside the selected keys under a finger, as the frame that stays and the one that moves.
    private func grip(at point: CGPoint) -> (anchor: Int, end: Int)? {
        guard let span = animation.selectedSpan, isOnSummary(point) else { return nil }
        let left = layout.x(of: span.lowerBound) - TimelineLayout.gripOffset, right = layout.x(of: span.upperBound) + TimelineLayout.gripOffset
        if abs(point.x - right) < 13 { return (span.lowerBound, span.upperBound) }
        return abs(point.x - left) < 13 ? (span.upperBound, span.lowerBound) : nil
    }

    /// Whether a finger is on the handle at the end of the clip, in the ruler or below it.
    private func isOnEnd(_ point: CGPoint) -> Bool {
        animation.clip != nil && point.y < TimelineLayout.topHeight && abs(point.x - layout.x(of: layout.frameCount) - TimelineLayout.endOffset) < 17
    }

    /// Whether a finger is on the band between both grips.
    private func isOnBand(_ point: CGPoint) -> Bool {
        guard let span = animation.selectedSpan, isOnSummary(point) else { return false }
        return point.x > layout.x(of: span.lowerBound) && point.x < layout.x(of: span.upperBound)
    }

    /// Whether a quick drag from here moves something instead of scrolling.
    func movesSomething(at point: CGPoint) -> Bool { point.y < TimelineLayout.topHeight || key(at: point, reach: 18) != nil }

    // MARK: Gestures

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        (touchDown, isPointer) = (point, touch.type == .indirectPointer)
        switch recognizer {
        case scrub: return isOnRuler(point) && !isOnEnd(point)
        case pan, restedDrag: return (!isOnRuler(point) || isOnEnd(point)) && point.x >= layout.namesWidth
        case tap: return !isOnRuler(point)
        default: return true
        }
    }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        // A pinch may begin while a finger scrubs, and takes over from scrolling.
        (first === pincher || first === scrub) && second !== pan && second !== tap && second !== restedDrag
    }

    @objc func scrub(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            haptics.prepare()
            movePlayhead(to: recognizer.location(in: self).x)
        case .changed: movePlayhead(to: recognizer.location(in: self).x)
        default: break
        }
    }

    /// Moves in whole frames. Keys can be felt on the way.
    private func movePlayhead(to x: CGFloat) {
        let frame = layout.frame(at: x)
        guard Double(frame) != animation.time || animation.isPlaying else { return }
        animation.setTime(Double(frame))
        if animation.shownClip.keyFrames.contains(frame) { haptics.selectionChanged(at: CGPoint(x: x, y: TimelineLayout.rulerHeight)) }
    }

    @objc func tap(_ recognizer: UITapGestureRecognizer) { tap(at: recognizer.location(in: self), adds: Self.adds(recognizer)) }

    /// Shift and Command keep what is selected.
    private static func adds(_ recognizer: UIGestureRecognizer) -> Bool { !recognizer.modifierFlags.isDisjoint(with: [.shift, .command]) }

    func tap(at point: CGPoint, adds: Bool = false) {
        let rows = animation.rows, row = layout.row(at: point.y, rows: rows.count), selected = animation.selectedKeys
        if case .track(let index) = row { animation.select(rows[index].target) }
        if let hit = key(at: point) {
            animation.setTime(Double(hit.frame))
            if adds {
                animation.selectKeys(hit.keys.isSubset(of: selected) ? selected.subtracting(hit.keys) : selected.union(hit.keys))
            } else {
                animation.selectKeys(hit.keys == selected ? [] : hit.keys)
            }
        } else if !adds {
            animation.selectKeys([])
            if row == .summary, point.x >= layout.namesWidth { movePlayhead(to: point.x) }
        }
    }

    @objc func pan(_ recognizer: UIGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            haptics.prepare()
            beginDrag(afterHold: recognizer === restedDrag, adds: Self.adds(recognizer))
            continueDrag(to: point)
        case .changed: continueDrag(to: point)
        case .ended: endDrag()
        default: cancelDrag()
        }
    }

    // MARK: Dragging

    /// What a drag does depends on what is under the finger, and on whether it rested first.
    func beginDrag(afterHold: Bool = false, adds: Bool = false) {
        let selected = animation.selectedKeys, isSelecting = afterHold || isPointer && touchDown.y >= TimelineLayout.topHeight
        if let grip = grip(at: touchDown) {
            animation.beginKeyDrag(selected)
            drag = .stretch(anchor: grip.anchor, end: grip.end)
        } else if isOnEnd(touchDown) {
            animation.beginLengthDrag()
            scale = layout.pointsPerFrame
            drag = .length(distance: layout.time(at: touchDown.x) - Double(layout.frameCount))
        } else if let hit = key(at: touchDown, reach: 18), !afterHold || selected.count > 1 && hit.keys.isSubset(of: selected) {
            animation.beginKeyDrag(hit.keys)
            drag = .keys(anchor: hit.frame, start: layout.time(at: touchDown.x), offset: 0)
        } else if let span = animation.selectedSpan, isOnBand(touchDown) {
            animation.beginKeyDrag(selected)
            drag = .keys(anchor: span.lowerBound, start: layout.time(at: touchDown.x), offset: 0)
        } else if isSelecting {
            var start = layout.place(at: touchDown, rows: animation.rows.count)
            // The key that somebody holds always belongs to it, also when the finger is a little beside it.
            if let hit = key(at: touchDown) { start.time = Double(hit.frame) }
            animation.pause()
            drag = .select(from: start, to: start, kept: selected, adds: adds)
        } else {
            drag = .scrub
        }
    }

    func continueDrag(to point: CGPoint) {
        dragPoint = point
        let layout = layout, before = animation.selectedKeys
        switch drag {
        case .none: return
        case .scrub: return movePlayhead(to: point.x)
        case .select(let start, _, let kept, let adds):
            let rows = animation.rows, end = layout.place(at: point, rows: rows.count, staysInTracks: start.row != nil)
            drag = .select(from: start, to: end, kept: kept, adds: adds)
            let inside = layout.keys(from: start, to: end, rows: rows.map(\.frames))
            let keys = Set(inside.flatMap { index, frames in frames.map { KeyID(target: rows[index].target, frame: $0) } })
            animation.selectKeys(adds ? keys.union(kept) : keys)
        case .keys(let anchor, let start, _):
            animation.dragKeys(by: Int((layout.time(at: point.x) - start).rounded()))
            drag = .keys(anchor: anchor, start: start, offset: animation.keyDragOffset)
        case .stretch(let anchor, let end):
            let side: CGFloat = end > anchor ? -1 : 1
            animation.stretchKeys(from: anchor, end: end, to: Int(layout.time(at: point.x + side * TimelineLayout.gripOffset).rounded()))
            setNeedsDisplay()
        case .length(let distance):
            animation.dragLength(to: Int((layout.time(at: point.x) - distance).rounded()))
            if animation.shownClip.frameCount != layout.frameCount { haptics.selectionChanged(at: point) }
            setNeedsLayout()
            setNeedsDisplay()
        }
        if animation.selectedKeys != before, !isDraggingLength { haptics.selectionChanged(at: point) }
        scrollAtEdges()
    }

    func endDrag() {
        switch drag {
        case .keys, .stretch, .length: animation.endKeyDrag()
        default: break
        }
        stopDrag()
    }

    func cancelDrag() {
        switch drag {
        case .keys, .stretch, .length: animation.cancelKeyDrag()
        case .select(_, _, let kept, _): animation.selectKeys(kept)
        default: break
        }
        stopDrag()
    }

    private func stopDrag() {
        drag = .none
        edgeClock.stop()
        if menu.view == nil { addInteraction(menu) }
        if scale != nil { settle() }
    }

    /// Lets the clip fill the timeline again after its length has changed. A timeline that was zoomed in stays as it is.
    private func settle() {
        guard let start = scale else { return }
        var goal = layout
        goal.scale = nil
        if zoom > 1 {
            zoom = min(max(start / goal.fittedFrame, 1), goal.maximumZoom)
            goal.zoom = zoom
        }
        let end = goal.pointsPerFrame, offset = laneScroller.contentOffset.x, room = max(goal.contentWidth - goal.laneWidth, 0)
        var time = UIAccessibility.isReduceMotionEnabled ? 1.0 : 0
        func step(_ seconds: Double) -> Bool {
            time = min(time + seconds / 0.28, 1)
            let share = 1 - pow(1 - time, 3)
            scale = time < 1 ? start + (end - start) * share : nil
            laneScroller.contentOffset.x = offset + (min(offset, room) - offset) * share
            setNeedsLayout()
            setNeedsDisplay()
            return time < 1
        }
        if step(0) { edgeClock.start(step) }
    }

    // MARK: Edges

    /// How fast the timeline moves below a finger that waits at an edge, in points per second.
    private var edgeSpeed: CGVector {
        func speed(_ place: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let zone: CGFloat = 26
            return (max(place - (high - zone), 0) - max(low + zone - place, 0)).clamped(to: -zone...zone) / zone * 520
        }
        guard case .select(let start, _, _, _) = drag else { return CGVector(dx: speed(dragPoint.x, layout.namesWidth, bounds.width), dy: 0) }
        return CGVector(
            dx: speed(dragPoint.x, layout.namesWidth, bounds.width),
            dy: start.row == nil || openness == 0 ? 0 : speed(dragPoint.y, TimelineLayout.topHeight, bounds.height))
    }

    private func scrollAtEdges() {
        guard !edgeClock.isRunning, edgeSpeed != .zero else { return }
        edgeTime = 0
        edgeClock.start { [weak self] seconds in self?.scrollOn(seconds) ?? false }
    }

    /// Returns false when the finger has left the edge.
    private func scrollOn(_ seconds: Double) -> Bool {
        let speed = edgeSpeed, scroller = laneScroller
        guard speed != .zero else { return false }
        edgeTime += seconds
        // Whoever pulls a clip longer and longer wants to get somewhere.
        let hurry = isDraggingLength ? min(0.5 + edgeTime, 6) : 1
        let farthest = CGPoint(x: max(scroller.contentSize.width - scroller.bounds.width, 0), y: max(scroller.contentSize.height - scroller.bounds.height, 0))
        let next = CGPoint(
            x: (scroller.contentOffset.x + speed.dx * hurry * seconds).clamped(to: 0...farthest.x),
            y: (scroller.contentOffset.y + speed.dy * seconds).clamped(to: 0...farthest.y))
        if next != scroller.contentOffset {
            scroller.contentOffset = next
            continueDrag(to: dragPoint)
        }
        return true
    }

    @objc func pinch(_ recognizer: UIPinchGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            let layout = layout
            pinch = (layout.zoom, layout.time(at: point.x), layout.offset.y, point.y)
            // Let go of the ruler and of scrolling. From here on the pinch does both.
            for other in [scrub, laneScroller.panGestureRecognizer] {
                other.isEnabled = false
                other.isEnabled = true
            }
        case .changed:
            guard let pinch, recognizer.numberOfTouches > 1 else { return }
            var next = layout
            next.setZoom(pinch.zoom * recognizer.scale, keeping: pinch.time, at: point.x)
            zoom = next.zoom
            laneScroller.contentSize.width = next.contentWidth
            let lowest = max(laneScroller.contentSize.height - laneScroller.bounds.height, 0)
            laneScroller.contentOffset = CGPoint(x: next.offset.x, y: min(max(pinch.offsetY + pinch.y - point.y, 0), lowest))
            setNeedsLayout()
            setNeedsDisplay()
        default:
            pinch = nil
        }
    }

    // MARK: Menu

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard grip(at: location) == nil, let hit = key(at: location) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [animation] _ in
            // Only now it is certain that the finger does not want to select.
            if !hit.keys.isSubset(of: animation.selectedKeys) { animation.selectKeys(hit.keys) }
            let count = animation.selectedKeys.count, shared = animation.selectedEasing
            let easings = Easing.allCases.map { easing in
                UIAction(title: String(localized: easing.title), image: easing.picture, state: shared == easing ? .on : .off) { _ in
                    animation.setSelectedEasing(easing)
                }
            }
            let times = [("Half the Time", "hare", 0.5), ("Twice the Time", "tortoise", 2.0)] as [(LocalizedStringResource, String, Double)]
            return UIMenu(title: count > 1 ? String(localized: "\(count) Keys") : "", children: [
                UIMenu(options: .displayInline, children: easings),
                UIMenu(options: .displayInline, children: animation.selectedSpan == nil ? [] : times.map { title, symbol, factor in
                    UIAction(title: String(localized: title), image: UIImage(systemName: symbol)) { _ in animation.retime(by: factor) }
                }),
                UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { _ in
                    animation.duplicateSelectedKeys()
                },
                UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    animation.deleteSelectedKeys()
                }
            ])
        }
    }

    /// Lifts just the key instead of the whole timeline.
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        let location = interaction.location(in: self)
        guard let hit = key(at: location), let row = layout.row(at: location.y, rows: animation.rows.count) else { return nil }
        let size = TimelineLayout.keySize + 8
        let key = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        let shape = CAShapeLayer()
        shape.path = Self.diamond
        shape.position = CGPoint(x: size / 2, y: size / 2)
        shape.fillColor = UIColor.systemOrange.resolvedColor(with: traitCollection).cgColor
        key.layer.addSublayer(shape)
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.shadowPath = UIBezierPath()
        return UITargetedPreview(view: key, parameters: parameters, target: UIPreviewTarget(
            container: self, center: CGPoint(x: layout.x(of: hit.frame), y: layout.middle(of: row))))
    }
}

private nonisolated extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
