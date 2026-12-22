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
/// One finger scrubs on the ruler and moves keys. Everywhere else it scrolls. After a short rest it selects every key that
/// it passes, and if it goes on resting on a key, the menu opens. Two fingers zoom.
final class KeyTimelineView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    let animation: AnimationController
    /// Keeps the document alive for as long as something here can ask for it.
    private let editor: Editor
    private let playhead = PlayheadView()
    private let playheadArea = UIView()
    /// These two only provide native scrolling. The content is drawn by this view.
    let laneScroller = LaneScroller()
    let nameScroller = UIScrollView()

    var zoom: CGFloat = 1
    /// Points per frame while the length of the clip changes.
    var scale: CGFloat? { didSet { setNeedsLayout() } }
    var drag = Drag.none { didSet { setNeedsDisplay() } }
    var pinch: (zoom: CGFloat, time: Double, offsetY: CGFloat, y: CGFloat)?
    private var shownSelection: TrackTarget?
    private var shownKeys = 0
    /// Where the last finger came down. A recognizer only knows the place where it began to see a movement.
    var touchDown = CGPoint.zero
    /// Whether that was not a finger but a pointer.
    var isPointer = false
    /// Where the finger is right now, for when the timeline moves below it.
    var dragPoint = CGPoint.zero
    let edgeClock = PlaybackClock()
    /// How long the finger has been at an edge.
    var edgeTime = 0.0
    lazy var haptics = UISelectionFeedbackGenerator(view: self)
    lazy var holdHaptics = UIImpactFeedbackGenerator(style: .light, view: self)

    lazy var scrub = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
    lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
    lazy var restedDrag = RestedDragRecognizer(target: self, action: #selector(pan(_:)))
    lazy var pincher = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
    lazy var menu = UIContextMenuInteraction(delegate: self)

    enum Drag {
        case none, scrub
        case select(from: TimelineLayout.Place, to: TimelineLayout.Place, kept: Set<KeyID>, adds: Bool)
        case keys(anchor: Int, start: Double, offset: Int)
        /// Pulls one end of the selected keys while the other one stays.
        case stretch(anchor: Int, end: Int)
        /// Pulls the end of the clip. The finger keeps its distance to it, in frames.
        case length(distance: Double)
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
        laneScroller.allowsOneFinger = { [weak self] in self.map { !$0.movesSomething(at: $0.touchDown) } ?? false }
        playheadArea.isUserInteractionEnabled = false
        playheadArea.clipsToBounds = true
        playheadArea.addSubview(playhead)
        addSubview(playheadArea)

        scrub.minimumPressDuration = 0
        scrub.allowableMovement = .infinity
        pan.maximumNumberOfTouches = 1
        restedDrag.onRest = { [weak self] in self.map { $0.holdHaptics.impactOccurred(at: $0.touchDown) } }
        // From here on, the finger does not mean the menu anymore.
        restedDrag.onBegin = { [weak self] in self.map { $0.removeInteraction($0.menu) } }
        for recognizer in [scrub, pan, tap, restedDrag, pincher] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        addInteraction(menu)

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
            zoom: zoom, offset: laneScroller.contentOffset, scale: scale)
    }

    /// Whether the end of the clip is on its way.
    var isDraggingLength: Bool { if case .length = drag { true } else { false } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = animation.rows
        var layout = layout
        let height = layout.contentHeight(rows: rows.count)
        let lanes = CGRect(x: layout.namesWidth, y: 0, width: layout.laneWidth, height: bounds.height)
        let names = CGRect(x: 0, y: TimelineLayout.topHeight, width: layout.namesWidth, height: max(bounds.height - TimelineLayout.topHeight, 0))
        // A clip that is being pulled longer needs a place to go.
        let room = isDraggingLength ? layout.laneWidth : 0
        set(laneScroller, frame: lanes, content: CGSize(width: layout.contentWidth + room, height: openness > 0 ? height : bounds.height))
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

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer !== pan || isPointer || movesSomething(at: touchDown)
    }

    // MARK: Accessibility

    override func accessibilityIncrement() { animation.step(by: 1) }
    override func accessibilityDecrement() { animation.step(by: -1) }
}

/// Scrolls with one finger, except where a finger moves something else.
final class LaneScroller: UIScrollView {
    var allowsOneFinger: () -> Bool = { false }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === panGestureRecognizer, panGestureRecognizer.numberOfTouches < 2, !allowsOneFinger() { return false }
        return super.gestureRecognizerShouldBegin(recognizer)
    }
}
