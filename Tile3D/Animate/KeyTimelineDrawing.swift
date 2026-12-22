import SwiftUI
import UIKit

/// How the ruler, the names and the keys look.
extension KeyTimelineView {
    func drawContent() {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let layout = layout, clip = animation.shownClip, rows = animation.rows, selected = animation.selectedKeys

        if openness > 0 { drawNames(rows, layout, context) }
        context.saveGState()
        context.clip(to: CGRect(x: layout.namesWidth, y: 0, width: layout.laneWidth, height: bounds.height))
        drawRuler(layout, context)
        if case .select(let start, let end, _, _) = drag, start.row == nil { drawRange(layout.area(from: start, to: end)) }
        drawSummary(clip, selected, layout, context)
        if openness > 0 {
            context.clip(to: CGRect(x: 0, y: TimelineLayout.topHeight, width: bounds.width, height: bounds.height - TimelineLayout.topHeight))
            if case .select(let start, let end, _, _) = drag, start.row != nil { drawRange(layout.area(from: start, to: end)) }
            for (index, row) in rows.enumerated() {
                let y = layout.middle(of: .track(index))
                guard let track = row.track, y > TimelineLayout.topHeight - 20, y < bounds.height + 20 else { continue }
                draw(track, at: y, selected, layout, context)
            }
        }
        context.restoreGState()
        fadeEdges(layout, rows: rows.count, context)
        if openness > 0 { drawSelectedRow(rows, layout, context) }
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
        // Where a dragged key or end is right now.
        switch drag {
        case .keys(let anchor, _, let offset): drawLabel("\(anchor + offset)", at: anchor + offset, layout)
        case .stretch(let anchor, let end):
            guard let label = animation.stretch, let span = animation.selectedSpan else { return }
            drawLabel(label.text, at: end > anchor ? span.upperBound : span.lowerBound, layout)
        case .length: drawLabel(animation.stretch?.text ?? "", at: layout.frameCount, layout)
        default: break
        }
    }

    /// Takes the place of the numbers below it, and stays away from the soft edges of the ruler.
    private func drawLabel(_ text: String, at frame: Int, _ layout: TimelineLayout) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let width = max((text as NSString).size(withAttributes: [.font: font]).width + 14, 32), y = layout.middle(of: .ruler)
        let x = min(max(layout.x(of: frame), layout.namesWidth + width / 2 + 8), bounds.width - width / 2 - 30)
        UIColor.systemOrange.setFill()
        UIBezierPath(roundedRect: CGRect(x: x - width / 2, y: y - 9, width: width, height: 18), cornerRadius: 9).fill()
        draw(text, at: CGPoint(x: x, y: y), .white, weight: .semibold)
    }

    private func drawSummary(_ clip: Clip, _ selected: Set<KeyID>, _ layout: TimelineLayout, _ context: CGContext) {
        let y = layout.middle(of: .summary), height = TimelineLayout.summaryHeight - 6
        let lane = CGRect(x: layout.x(of: 0) - 15, y: y - height / 2, width: layout.x(of: clip.frameCount) - layout.x(of: 0) + 30, height: height)
        UIColor.tertiarySystemFill.setFill()
        UIBezierPath(roundedRect: lane, cornerRadius: height / 2).fill()
        if animation.clip != nil {
            (isDraggingLength ? UIColor.systemOrange : .tertiaryLabel).setFill()
            let x = layout.x(of: clip.frameCount) + TimelineLayout.endOffset
            UIBezierPath(roundedRect: CGRect(x: x - 2.5, y: y - 8, width: 5, height: 16), cornerRadius: 2.5).fill()
        }

        if let span = animation.selectedSpan { drawSpan(span, at: y, height: height, layout, context) }
        let frames = clip.keyFrames
        for (a, b) in zip(frames, frames.dropFirst()) {
            let changes = clip.tracks.contains { track in
                guard let index = track.keys.lastIndex(where: { $0.frame <= a }) else { return false }
                return track.changes(after: index)
            }
            drawLine(from: a, to: b, at: y, changes: changes, layout, context)
        }
        if clip.loops, let last = frames.last, last < clip.frameCount, frames.count > 1 {
            drawLine(from: last, to: clip.frameCount, at: y, changes: true, toEdge: true, layout, context)
        }
        let marked = Set(selected.map(\.frame))
        for frame in frames { drawKey(at: CGPoint(x: layout.x(of: frame), y: y), isSelected: marked.contains(frame), context) }
    }

    /// Selected keys lie on a band with a grip at each end that stretches them.
    private func drawSpan(_ span: ClosedRange<Int>, at y: CGFloat, height: CGFloat, _ layout: TimelineLayout, _ context: CGContext) {
        let left = layout.x(of: span.lowerBound), right = layout.x(of: span.upperBound), offset = TimelineLayout.gripOffset
        let band = CGRect(x: left - offset - 5, y: y - height / 2 + 2, width: right - left + 2 * offset + 10, height: height - 4)
        UIColor.systemOrange.withAlphaComponent(0.22).setFill()
        UIBezierPath(roundedRect: band, cornerRadius: band.height / 2).fill()
        UIColor.systemOrange.setFill()
        for x in [left - offset, right + offset] {
            UIBezierPath(roundedRect: CGRect(x: x - 2.5, y: y - 8, width: 5, height: 16), cornerRadius: 2.5).fill()
        }
    }

    private func draw(_ track: Track, at y: CGFloat, _ selected: Set<KeyID>, _ layout: TimelineLayout, _ context: CGContext) {
        for index in track.keys.indices.dropLast() {
            let key = track.keys[index], next = track.keys[index + 1]
            drawLine(from: key.frame, to: next.frame, at: y, changes: track.changes(after: index), easing: key.easing, layout, context)
        }
        // In a loop the last key leads back to the first one.
        if animation.shownClip.loops, let first = track.keys.first, let last = track.keys.last, last.frame - first.frame < layout.frameCount, track.keys.count > 1 {
            let changes = last.easing != .hold && !last.pose.matches(first.pose)
            // The whole curve only fits in when the first key is right at the edge.
            drawLine(
                from: last.frame, to: layout.frameCount, at: y, changes: changes, easing: first.frame == 0 ? last.easing : nil, toEdge: true, layout, context)
            if first.frame > 0 { drawLine(from: 0, to: first.frame, at: y, changes: changes, fromEdge: true, layout, context) }
        }
        for key in track.keys {
            let isSelected = selected.contains(KeyID(target: track.target, frame: key.frame))
            drawKey(at: CGPoint(x: layout.x(of: key.frame), y: y), isSelected: isSelected, context)
        }
    }

    /// A strong line while something moves, a faint one while the pose holds. With an easing it takes on the shape of the
    /// motion.
    private func drawLine(from a: Int, to b: Int, at y: CGFloat, changes: Bool, easing: Easing? = nil, fromEdge: Bool = false, toEdge: Bool = false,
                          _ layout: TimelineLayout, _ context: CGContext) {
        let gap = TimelineLayout.keySize / 2 + 3
        let start = layout.x(of: a) + (fromEdge ? 0 : gap), end = layout.x(of: b) - (toEdge ? 0 : gap)
        guard end > start, end > 0, start < bounds.width else { return }
        let color = UIColor.label.withAlphaComponent(changes ? 0.45 : 0.16)
        guard changes, let easing, easing != .linear, end - start > 14 else {
            color.setFill()
            let width: CGFloat = changes ? 2 : 1
            return context.fill(CGRect(x: start, y: y - width / 2, width: end - start, height: width))
        }
        let shape = CGRect(x: start, y: y - 5, width: end - start, height: 10)
        context.addPath(EasingCurve(easing: easing).path(in: shape).cgPath)
        context.setStrokeColor(color.resolvedColor(with: traitCollection).cgColor)
        context.setLineWidth(1.8)
        context.setLineCap(.round)
        context.strokePath()
    }

    static let diamond: CGPath = {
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

    /// A soft band behind everything that a finger selects.
    private func drawRange(_ area: CGRect) {
        UIColor.systemOrange.withAlphaComponent(0.18).setFill()
        UIBezierPath(roundedRect: area, cornerRadius: 11).fill()
    }
}

/// A line through all rows with the frame number on top.
final class PlayheadView: UIView {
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
