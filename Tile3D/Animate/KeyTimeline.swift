import SwiftUI
import UIKit

/// The ruler, the keys and the playhead. Shows one row for all keys, and one per bone or layer when it is taller.
struct KeyTimeline: UIViewRepresentable {
    let animation: AnimationController

    func makeUIView(context: Context) -> KeyTimelineView { KeyTimelineView(animation: animation) }
    func updateUIView(_ view: KeyTimelineView, context: Context) {}
}

/// Draws all keys in one pass. Only the playhead moves while a clip plays.
final class KeyTimelineView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    private let animation: AnimationController
    private let playhead = PlayheadView()
    private let playheadArea = UIView()
    /// These two only provide native scrolling. The content is drawn by this view.
    private let laneScroller = UIScrollView()
    private let nameScroller = UIScrollView()

    private var zoom: CGFloat = 1
    private var drag = Drag.none { didSet { setNeedsDisplay() } }
    private var pinch: (zoom: CGFloat, time: Double, offsetY: CGFloat, y: CGFloat)?
    private var shownSelection: TrackTarget?

    private lazy var scrub = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
    private lazy var pincher = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))

    private enum Drag {
        case none, scrub
        case keys(anchor: Int, start: CGFloat, offset: Int)
        case marquee(from: CGPoint, to: CGPoint, kept: Set<KeyID>)
    }

    init(animation: AnimationController) {
        self.animation = animation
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
        laneScroller.panGestureRecognizer.minimumNumberOfTouches = 2
        laneScroller.isDirectionalLockEnabled = true
        playheadArea.isUserInteractionEnabled = false
        playheadArea.clipsToBounds = true
        playheadArea.addSubview(playhead)
        addSubview(playheadArea)

        scrub.minimumPressDuration = 0
        scrub.allowableMovement = .infinity
        pan.maximumNumberOfTouches = 1
        for recognizer in [scrub, pan, tap, pincher] {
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

    // MARK: Layout

    /// From 0 when only the summary shows to 1 when the names have their full width.
    private var openness: CGFloat { min(max((bounds.height - TimelineLayout.topHeight) / 60, 0), 1) }

    private var layout: TimelineLayout {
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

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let layout = layout, clip = animation.shownClip, rows = animation.rows, selected = animation.selectedKeys

        if openness > 0 { drawNames(rows, layout, context) }
        context.saveGState()
        context.clip(to: CGRect(x: layout.namesWidth, y: 0, width: layout.laneWidth, height: bounds.height))
        drawRuler(layout, context)
        drawSummary(clip, selected, layout, context)
        if openness > 0 {
            context.clip(to: CGRect(x: 0, y: TimelineLayout.topHeight, width: bounds.width, height: bounds.height - TimelineLayout.topHeight))
            for (index, row) in rows.enumerated() {
                let y = layout.middle(of: .track(index))
                guard let track = row.track, y > TimelineLayout.topHeight - 20, y < bounds.height + 20 else { continue }
                draw(track, at: y, selected, layout, context)
            }
        }
        context.restoreGState()
        fadeEdges(layout, rows: rows.count, context)
        if openness > 0 { drawSelectedRow(rows, layout, context) }
        if case .marquee(let from, let to, _) = drag { drawMarquee(from, to, context) }
    }

    /// Softens the edges behind which there is more to scroll to.
    private func fadeEdges(_ layout: TimelineLayout, rows: Int, _ context: CGContext) {
        let top = TimelineLayout.topHeight, left = layout.namesWidth
        let hiddenRight = layout.contentWidth - layout.laneWidth - layout.offset.x
        let hiddenBelow = layout.contentHeight(rows: rows) - bounds.height - layout.offset.y
        func fade(_ area: CGRect, from start: CGPoint, to end: CGPoint, hidden: CGFloat) {
            guard hidden > 0 else { return }
            let colors = [UIColor.black.withAlphaComponent(min(hidden / 12, 1)).cgColor, UIColor.clear.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: nil) else { return }
            context.saveGState()
            context.clip(to: area)
            context.setBlendMode(.destinationOut)
            context.drawLinearGradient(gradient, start: start, end: end, options: [])
            context.restoreGState()
        }
        fade(CGRect(x: left, y: 0, width: 20, height: bounds.height),
             from: CGPoint(x: left, y: 0), to: CGPoint(x: left + 20, y: 0), hidden: layout.offset.x)
        fade(CGRect(x: bounds.width - 28, y: 0, width: 28, height: bounds.height),
             from: CGPoint(x: bounds.width, y: 0), to: CGPoint(x: bounds.width - 28, y: 0), hidden: hiddenRight)
        guard openness > 0 else { return }
        fade(CGRect(x: 0, y: top, width: bounds.width, height: 14),
             from: CGPoint(x: 0, y: top), to: CGPoint(x: 0, y: top + 14), hidden: layout.offset.y)
        fade(CGRect(x: 0, y: bounds.height - 22, width: bounds.width, height: 22),
             from: CGPoint(x: 0, y: bounds.height), to: CGPoint(x: 0, y: bounds.height - 22), hidden: hiddenBelow)
    }

    private func drawRuler(_ layout: TimelineLayout, _ context: CGContext) {
        let step = layout.labelStep, showsTicks = layout.pointsPerFrame >= 5
        let first = max(layout.frame(at: layout.namesWidth) - step, 0), last = layout.frame(at: bounds.width)
        let end = layout.frameCount
        for frame in first...max(last, first) {
            let x = layout.x(of: frame)
            // The last frame always has its number, even when that takes the place of the one before it.
            if frame == end || frame % step == 0 && layout.x(of: end) - x > 24 {
                draw("\(frame)", at: CGPoint(x: x, y: layout.middle(of: .ruler)), .secondaryLabel)
                if openness > 0 {
                    UIColor.label.withAlphaComponent(0.07 * openness).setFill()
                    context.fill(CGRect(x: x - 0.5, y: TimelineLayout.topHeight, width: 1, height: bounds.height))
                }
            } else if showsTicks {
                UIColor.tertiaryLabel.setFill()
                context.fill(CGRect(x: x - 0.5, y: layout.middle(of: .ruler) - 2.5, width: 1, height: 5))
            }
        }
        if case .keys(let anchor, _, let offset) = drag {
            let point = CGPoint(x: layout.x(of: anchor + offset), y: layout.middle(of: .ruler))
            UIColor.systemOrange.setFill()
            UIBezierPath(roundedRect: CGRect(x: point.x - 16, y: point.y - 9, width: 32, height: 18), cornerRadius: 9).fill()
            draw("\(anchor + offset)", at: point, .white, weight: .semibold)
        }
    }

    private func drawSummary(_ clip: Clip, _ selected: Set<KeyID>, _ layout: TimelineLayout, _ context: CGContext) {
        let y = layout.middle(of: .summary), height = TimelineLayout.summaryHeight - 6
        let lane = CGRect(x: layout.x(of: 0) - 15, y: y - height / 2, width: layout.x(of: clip.frameCount) - layout.x(of: 0) + 30, height: height)
        UIColor.tertiarySystemFill.setFill()
        UIBezierPath(roundedRect: lane, cornerRadius: height / 2).fill()

        let frames = clip.keyFrames
        for (a, b) in zip(frames, frames.dropFirst()) {
            let changes = clip.tracks.contains { track in
                guard let index = track.keys.lastIndex(where: { $0.frame <= a }) else { return false }
                return track.changes(after: index)
            }
            drawLine(from: a, to: b, at: y, changes: changes, layout, context)
        }
        let marked = Set(selected.map(\.frame))
        for frame in frames { drawKey(at: CGPoint(x: layout.x(of: frame), y: y), isSelected: marked.contains(frame), context) }
    }

    private func draw(_ track: Track, at y: CGFloat, _ selected: Set<KeyID>, _ layout: TimelineLayout, _ context: CGContext) {
        for index in track.keys.indices.dropLast() {
            drawLine(from: track.keys[index].frame, to: track.keys[index + 1].frame, at: y, changes: track.changes(after: index), layout, context)
        }
        for key in track.keys {
            let isSelected = selected.contains(KeyID(target: track.target, frame: key.frame))
            drawKey(at: CGPoint(x: layout.x(of: key.frame), y: y), isSelected: isSelected, context)
        }
    }

    /// A strong line while something moves, a faint one while the pose holds.
    private func drawLine(from a: Int, to b: Int, at y: CGFloat, changes: Bool, _ layout: TimelineLayout, _ context: CGContext) {
        let gap = TimelineLayout.keySize / 2 + 3
        let start = layout.x(of: a) + gap, end = layout.x(of: b) - gap
        guard end > start else { return }
        UIColor.label.withAlphaComponent(changes ? 0.45 : 0.16).setFill()
        let width: CGFloat = changes ? 2 : 1
        context.fill(CGRect(x: start, y: y - width / 2, width: end - start, height: width))
    }

    private static let diamond: CGPath = {
        let side = TimelineLayout.keySize / 2.squareRoot()
        var turn = CGAffineTransform(rotationAngle: .pi / 4)
        return CGPath(roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), cornerWidth: 2, cornerHeight: 2, transform: &turn)
    }()

    private func drawKey(at point: CGPoint, isSelected: Bool, _ context: CGContext) {
        guard point.x > -20, point.x < bounds.width + 20 else { return }
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.addPath(Self.diamond)
        context.setFillColor((isSelected ? UIColor.systemOrange : .label).resolvedColor(with: traitCollection).cgColor)
        context.fillPath()
        context.restoreGState()
    }

    /// Goes underneath what is already drawn.
    private func drawSelectedRow(_ rows: [TimelineRow], _ layout: TimelineLayout, _ context: CGContext) {
        guard let index = rows.firstIndex(where: { $0.target == animation.selection }) else { return }
        let height = TimelineLayout.rowHeight - 4
        let area = CGRect(x: 8, y: layout.middle(of: .track(index)) - height / 2, width: bounds.width - 16, height: height)
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: TimelineLayout.topHeight, width: bounds.width, height: bounds.height))
        UIColor.systemOrange.withAlphaComponent(0.2 * openness).setFill()
        UIBezierPath(roundedRect: area, cornerRadius: height / 2).fill(with: .destinationOver, alpha: 1)
        context.restoreGState()
    }

    private func drawNames(_ rows: [TimelineRow], _ layout: TimelineLayout, _ context: CGContext) {
        context.saveGState()
        context.setAlpha(openness)
        context.clip(to: CGRect(x: 0, y: 0, width: layout.namesWidth, height: bounds.height))
        drawName(String(localized: "All Keys"), at: layout.middle(of: .summary), .secondaryLabel, layout)
        context.clip(to: CGRect(x: 0, y: TimelineLayout.topHeight, width: layout.namesWidth, height: bounds.height))
        for (index, row) in rows.enumerated() {
            let y = layout.middle(of: .track(index))
            guard y > TimelineLayout.topHeight - 20, y < bounds.height + 20 else { continue }
            let isSelected = row.target == animation.selection
            let color: UIColor = isSelected || row.track != nil ? .label : .secondaryLabel
            drawName(row.name, at: y, color, layout, weight: isSelected ? .semibold : .regular)
        }
        context.restoreGState()
    }

    private func drawName(_ name: String, at y: CGFloat, _ color: UIColor, _ layout: TimelineLayout, weight: UIFont.Weight = .regular) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = UIFont.systemFont(ofSize: 13, weight: weight)
        let height = font.lineHeight
        (name as NSString).draw(
            in: CGRect(x: 18, y: y - height / 2, width: TimelineLayout.namesWidth - 22, height: height),
            withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func draw(_ text: String, at point: CGPoint, _ color: UIColor, weight: UIFont.Weight = .medium) {
        let text = text as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: weight), .foregroundColor: color]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), withAttributes: attributes)
    }

    private func drawMarquee(_ from: CGPoint, _ to: CGPoint, _ context: CGContext) {
        let area = CGRect(from: from, to: to)
        context.setFillColor(tintColor.withAlphaComponent(0.14).cgColor)
        context.fill(area)
        context.setStrokeColor(tintColor.cgColor)
        context.stroke(area, width: 1)
    }

    // MARK: Picking

    private struct Hit {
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

    // MARK: Gestures

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        switch recognizer {
        case scrub: return isOnRuler(point)
        case pan: return !isOnRuler(point) && point.x >= layout.namesWidth
        case tap: return !isOnRuler(point)
        default: return true
        }
    }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        // A pinch may begin while a finger scrubs, and takes over from scrolling.
        (first === pincher || first === scrub) && second !== pan && second !== tap
    }

    @objc private func scrub(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed: movePlayhead(to: recognizer.location(in: self).x)
        default: break
        }
    }

    private func movePlayhead(to x: CGFloat) {
        let frame = Double(layout.frame(at: x))
        if frame != animation.time || animation.isPlaying { animation.setTime(frame) }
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
            if let hit = key(at: start, reach: 18) {
                animation.beginKeyDrag(hit.keys)
                drag = .keys(anchor: hit.frame, start: start.x, offset: 0)
            } else if start.y < TimelineLayout.topHeight {
                drag = .scrub
            } else {
                drag = .marquee(from: start, to: point, kept: animation.selectedKeys)
            }
            continueDrag(to: point)
        case .changed:
            continueDrag(to: point)
        case .ended:
            if case .keys = drag { animation.endKeyDrag() }
            drag = .none
        default:
            switch drag {
            case .keys: animation.cancelKeyDrag()
            case .marquee(_, _, let kept): animation.selectKeys(kept)
            case .scrub, .none: break
            }
            drag = .none
        }
    }

    private func continueDrag(to point: CGPoint) {
        let layout = layout
        switch drag {
        case .none: break
        case .scrub: movePlayhead(to: point.x)
        case .keys(let anchor, let start, _):
            let wanted = Int(((point.x - start) / layout.pointsPerFrame).rounded())
            animation.dragKeys(by: wanted)
            let offset = animation.keyDragOffset
            drag = .keys(anchor: anchor, start: start, offset: offset)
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
        guard let hit = key(at: location) else { return nil }
        if !hit.keys.isSubset(of: animation.selectedKeys) { animation.selectKeys(hit.keys) }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [animation] _ in
            let easings = Easing.allCases.map { easing in
                UIAction(
                    title: String(localized: easing.title), image: UIImage(systemName: easing.symbol),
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

/// A line through all rows with the frame number on top.
private final class PlayheadView: UIView {
    private let line = UIView()
    private let number = UILabel()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 10))
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        number.textColor = .white
        number.textAlignment = .center
        number.layer.cornerCurve = .continuous
        number.layer.cornerRadius = 9
        number.layer.masksToBounds = true
        addSubview(line)
        addSubview(number)
        tintColorDidChange()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        line.backgroundColor = tintColor
        number.backgroundColor = tintColor
    }

    func show(frame: Int, x: CGFloat, height: CGFloat) {
        let text = "\(frame)"
        if number.text != text { number.text = text }
        if bounds.height != height {
            bounds.size.height = height
            number.frame = CGRect(x: 0, y: (TimelineLayout.rulerHeight - 18) / 2, width: 32, height: 18)
            line.frame = CGRect(x: 15, y: number.frame.maxY, width: 2, height: height)
        }
        center = CGPoint(x: x, y: height / 2)
    }
}

private extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}
