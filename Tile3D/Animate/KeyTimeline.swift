import SwiftUI
import UIKit

/// The ruler, the keys and the playhead. Shows one row for all keys, and one per bone or layer when it is taller.
struct KeyTimeline: UIViewRepresentable {
    let animation: AnimationController

    func makeUIView(context: Context) -> KeyTimelineView { KeyTimelineView(animation: animation) }
    func updateUIView(_ view: KeyTimelineView, context: Context) {}
}

/// Draws all keys in one pass. Only the playhead moves while a clip plays.
///
/// One finger scrubs on the ruler and moves keys. Everywhere else it scrolls, and after a short press it selects keys in
/// an area. Two fingers zoom.
final class KeyTimelineView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    let animation: AnimationController
    /// Keeps the document alive for as long as something here can ask for it.
    private let editor: Editor
    private let playhead = PlayheadView()
    private let playheadArea = UIView()
    /// These two only provide native scrolling. The content is drawn by this view.
    private let laneScroller = LaneScroller()
    private let nameScroller = UIScrollView()

    private var zoom: CGFloat = 1
    var drag = Drag.none { didSet { setNeedsDisplay() } }
    private var pinch: (zoom: CGFloat, time: Double, offsetY: CGFloat, y: CGFloat)?
    private var shownSelection: TrackTarget?
    private var shownKeys = 0
    private lazy var haptics = UISelectionFeedbackGenerator(view: self)

    private lazy var scrub = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
    private lazy var press = UILongPressGestureRecognizer(target: self, action: #selector(press(_:)))
    private lazy var pincher = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))

    enum Drag {
        case none, scrub
        case keys(anchor: Int, start: CGFloat, offset: Int)
        /// Pulls one end of the selected keys while the other one stays.
        case stretch(anchor: Int, end: Int)
        case marquee(from: CGPoint, to: CGPoint, kept: Set<KeyID>)
    }

    init(animation: AnimationController) {
        self.animation = animation
        editor = animation.editor
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw

        for scroller in [laneScroller, nameScroller] {
            scroller.delegate = self
            scroller.showsHorizontalScrollIndicator = false
            scroller.showsVerticalScrollIndicator = false
            scroller.contentInsetAdjustmentBehavior = .never
            scroller.scrollsToTop = false
            addSubview(scroller)
        }
        laneScroller.isDirectionalLockEnabled = true
        laneScroller.allowsOneFinger = { [weak self] point in self.map { !$0.movesSomething(at: $0.convert(point, from: $0.laneScroller.superview)) } ?? false }
        playheadArea.isUserInteractionEnabled = false
        playheadArea.clipsToBounds = true
        playheadArea.addSubview(playhead)
        addSubview(playheadArea)

        scrub.minimumPressDuration = 0
        scrub.allowableMovement = .infinity
        pan.maximumNumberOfTouches = 1
        press.minimumPressDuration = 0.25
        for recognizer in [scrub, pan, tap, press, pincher] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        addInteraction(UIContextMenuInteraction(delegate: self))

        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Timeline")
        accessibilityIdentifier = "timeline"
        accessibilityTraits = .adjustable
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyTimelineView, _) in view.setNeedsDisplay() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Closing a project while a clip plays must not leave the clock running.
    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil { animation.pause() }
    }

    // MARK: Layout

    /// From 0 when only the summary shows to 1 when the names have their full width.
    var openness: CGFloat { min(max((bounds.height - TimelineLayout.topHeight) / 60, 0), 1) }

    var layout: TimelineLayout {
        TimelineLayout(
            size: bounds.size, namesWidth: (TimelineLayout.namesWidth * openness).rounded(), frameCount: animation.shownClip.frameCount,
            zoom: zoom, offset: laneScroller.contentOffset)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = animation.rows
        var layout = layout
        let height = layout.contentHeight(rows: rows.count)
        let lanes = CGRect(x: layout.namesWidth, y: 0, width: layout.laneWidth, height: bounds.height)
        let names = CGRect(x: 0, y: TimelineLayout.topHeight, width: layout.namesWidth, height: max(bounds.height - TimelineLayout.topHeight, 0))
        set(laneScroller, frame: lanes, content: CGSize(width: layout.contentWidth, height: openness > 0 ? height : bounds.height))
        set(nameScroller, frame: names, content: CGSize(width: names.width, height: max(height - TimelineLayout.topHeight, 0)))
        playheadArea.frame = lanes

        if animation.selection != shownSelection {
            shownSelection = animation.selection
            if let index = rows.firstIndex(where: { $0.target == shownSelection }) { reveal(row: index) }
        }
        layout = self.layout
        if animation.isPlaying { follow(animation.time, layout) }
        layout = self.layout
        playhead.show(frame: animation.frame, x: layout.x(of: animation.time) - layout.namesWidth, height: bounds.height)
        accessibilityValue = String(localized: "Frame \(animation.frame) of \(layout.frameCount)")
        let newest = animation.newestKeys
        if newest.count != shownKeys {
            shownKeys = newest.count
            pointOut(keysAt: newest.frame, rows, layout)
        }
    }

    override func draw(_ rect: CGRect) { drawContent() }

    /// Lets new keys land with a ring that spreads out, so that nobody misses that a pose was kept.
    private func pointOut(keysAt frame: Int, _ rows: [TimelineRow], _ layout: TimelineLayout) {
        let tracks = openness > 0 ? rows.indices.filter { rows[$0].frames.contains(frame) }.map { TimelineLayout.Row.track($0) } : []
        for row in [.summary] + tracks {
            let place = CGPoint(x: layout.x(of: frame), y: layout.middle(of: row))
            guard place.x > layout.namesWidth, place.y < bounds.height, row == .summary || place.y > TimelineLayout.topHeight else { continue }
            let ring = CAShapeLayer()
            ring.path = Self.diamond
            ring.position = place
            ring.fillColor = nil
            ring.strokeColor = tintColor.cgColor
            ring.lineWidth = 2
            ring.opacity = 0
            layer.addSublayer(ring)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            (grow.fromValue, grow.toValue) = (0.8, UIAccessibility.isReduceMotionEnabled ? 1.2 : 2.6)
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue) = (1, 0)
            let both = CAAnimationGroup()
            (both.animations, both.duration, both.timingFunction) = ([grow, fade], 0.5, CAMediaTimingFunction(name: .easeOut))
            CATransaction.begin()
            CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
            ring.add(both, forKey: nil)
            CATransaction.commit()
        }
    }

    private func set(_ scroller: UIScrollView, frame: CGRect, content: CGSize) {
        if scroller.frame != frame { scroller.frame = frame }
        if scroller.contentSize != content { scroller.contentSize = content }
    }

    /// Scrolls just enough to show a row.
    private func reveal(row: Int) {
        guard openness > 0 else { return }
        let top = CGFloat(row) * TimelineLayout.rowHeight, room = nameScroller.bounds.height
        let current = laneScroller.contentOffset.y
        let next = min(max(current, top + TimelineLayout.rowHeight - room), top)
        if next != current { laneScroller.setContentOffset(CGPoint(x: laneScroller.contentOffset.x, y: next), animated: window != nil) }
    }

    /// Turns the page when the playhead leaves the visible part.
    private func follow(_ time: Double, _ layout: TimelineLayout) {
        let x = layout.x(of: time)
        guard !laneScroller.isTracking, pinch == nil, x < layout.namesWidth || x > bounds.width - 12 else { return }
        var next = layout
        next.offset.x += x - layout.namesWidth - TimelineLayout.padding
        next.limitOffset()
        laneScroller.contentOffset.x = next.offset.x
    }

    func scrollViewDidScroll(_ scroller: UIScrollView) {
        let other = scroller === laneScroller ? nameScroller : laneScroller
        if other.contentOffset.y != scroller.contentOffset.y, !other.isDecelerating { other.contentOffset.y = scroller.contentOffset.y }
        setNeedsLayout()
        setNeedsDisplay()
    }

    // MARK: Picking

    struct Hit {
        var frame: Int
        var keys: Set<KeyID>
    }

    private func key(at point: CGPoint, reach: CGFloat = 22) -> Hit? {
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

    /// The grip beside the selected keys under a finger, as the frame that stays and the one that moves.
    private func grip(at point: CGPoint) -> (anchor: Int, end: Int)? {
        guard let span = animation.selectedSpan, abs(point.y - layout.middle(of: .summary)) < TimelineLayout.summaryHeight / 2 + 4 else { return nil }
        let left = layout.x(of: span.lowerBound) - TimelineLayout.gripOffset, right = layout.x(of: span.upperBound) + TimelineLayout.gripOffset
        if abs(point.x - right) < 13 { return (span.lowerBound, span.upperBound) }
        return abs(point.x - left) < 13 ? (span.upperBound, span.lowerBound) : nil
    }

    /// Whether a drag from here moves keys or the playhead instead of scrolling.
    private func movesSomething(at point: CGPoint) -> Bool {
        point.y < TimelineLayout.topHeight || key(at: point, reach: 18) != nil
    }

    // MARK: Gestures

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        switch recognizer {
        case scrub: return isOnRuler(point)
        case pan: return !isOnRuler(point) && point.x >= layout.namesWidth
        case tap: return !isOnRuler(point)
        case press: return point.x >= layout.namesWidth && !movesSomething(at: point)
        default: return true
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === pan else { return true }
        let point = pan.location(in: self), moved = pan.translation(in: self)
        return movesSomething(at: CGPoint(x: point.x - moved.x, y: point.y - moved.y))
    }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        // A pinch may begin while a finger scrubs, and takes over from scrolling.
        (first === pincher || first === scrub) && second !== pan && second !== tap && second !== press
    }

    @objc private func scrub(_ recognizer: UILongPressGestureRecognizer) {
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

    @objc private func tap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self), rows = animation.rows
        let row = layout.row(at: point.y, rows: rows.count)
        if case .track(let index) = row { animation.select(rows[index].target) }
        if let hit = key(at: point) {
            let isSelected = hit.keys.isSubset(of: animation.selectedKeys)
            animation.setTime(Double(hit.frame))
            animation.selectKeys(isSelected ? [] : hit.keys)
        } else {
            animation.selectKeys([])
            if row == .summary, point.x >= layout.namesWidth { movePlayhead(to: point.x) }
        }
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            let translation = recognizer.translation(in: self)
            let start = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
            haptics.prepare()
            if let grip = grip(at: start) {
                animation.beginKeyDrag(animation.selectedKeys)
                drag = .stretch(anchor: grip.anchor, end: grip.end)
            } else if let hit = key(at: start, reach: 18) {
                animation.beginKeyDrag(hit.keys)
                drag = .keys(anchor: hit.frame, start: start.x, offset: 0)
            } else {
                drag = .scrub
            }
            continueDrag(to: point)
        case .changed: continueDrag(to: point)
        case .ended:
            switch drag {
            case .keys, .stretch: animation.endKeyDrag()
            default: break
            }
            drag = .none
        default:
            switch drag {
            case .keys, .stretch: animation.cancelKeyDrag()
            default: break
            }
            drag = .none
        }
    }

    /// Selects all keys in an area that starts where the finger rested.
    @objc private func press(_ recognizer: UILongPressGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            haptics.selectionChanged(at: point)
            drag = .marquee(from: point, to: point, kept: animation.selectedKeys)
        case .changed: continueDrag(to: point)
        case .ended: drag = .none
        default:
            if case .marquee(_, _, let kept) = drag { animation.selectKeys(kept) }
            drag = .none
        }
    }

    private func continueDrag(to point: CGPoint) {
        let layout = layout, before = animation.selectedKeys
        switch drag {
        case .none: break
        case .scrub: movePlayhead(to: point.x)
        case .keys(let anchor, let start, _):
            animation.dragKeys(by: Int(((point.x - start) / layout.pointsPerFrame).rounded()))
            drag = .keys(anchor: anchor, start: start, offset: animation.keyDragOffset)
            if animation.selectedKeys != before { haptics.selectionChanged(at: point) }
        case .stretch(let anchor, let end):
            let side: CGFloat = end > anchor ? -1 : 1
            animation.stretchKeys(from: anchor, end: end, to: layout.frame(at: point.x + side * TimelineLayout.gripOffset))
            if animation.selectedKeys != before { haptics.selectionChanged(at: point) }
            setNeedsDisplay()
        case .marquee(let from, _, let kept):
            drag = .marquee(from: from, to: point, kept: kept)
            let rows = animation.rows
            let inside = layout.keys(in: CGRect(from: from, to: point), rows: rows.map(\.frames))
            animation.selectKeys(Set(inside.flatMap { index, frames in frames.map { KeyID(target: rows[index].target, frame: $0) } }))
        }
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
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
        if !hit.keys.isSubset(of: animation.selectedKeys) { animation.selectKeys(hit.keys) }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [animation] _ in
            let easings = Easing.allCases.map { easing in
                UIAction(
                    title: String(localized: easing.title), image: easing.picture,
                    state: animation.selectedEasing == easing ? .on : .off) { _ in animation.setSelectedEasing(easing) }
            }
            return UIMenu(children: [
                UIMenu(options: [.displayInline, .singleSelection], children: easings),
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

    // MARK: Accessibility

    override func accessibilityIncrement() { animation.step(by: 1) }
    override func accessibilityDecrement() { animation.step(by: -1) }
}

/// Scrolls with one finger, except where a finger moves something else.
private final class LaneScroller: UIScrollView {
    /// Takes a place in the coordinates of the view around this one.
    var allowsOneFinger: (CGPoint) -> Bool = { _ in false }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === panGestureRecognizer, panGestureRecognizer.numberOfTouches < 2 {
            let point = panGestureRecognizer.location(in: superview), moved = panGestureRecognizer.translation(in: superview)
            guard allowsOneFinger(CGPoint(x: point.x - moved.x, y: point.y - moved.y)) else { return false }
        }
        return super.gestureRecognizerShouldBegin(recognizer)
    }
}
