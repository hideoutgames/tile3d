import SwiftUI

/// A card with a picture, and everything that fingers do to it.
struct CardView: UIViewRepresentable {
    let references: ReferenceController
    let card: Reference
    let picture: ReferencePicture?
    let isSelected: Bool

    func makeUIView(context: Context) -> CardCanvasView { CardCanvasView(references, card) }
    func updateUIView(_ view: CardCanvasView, context: Context) { view.show(card, picture, isSelected: isSelected) }
}

/// Draws the picture and follows the fingers on it: one moves the card, two also make it larger or smaller, and a tap shows its
/// controls. In Pixel mode, a finger that rests picks a color.
final class CardCanvasView: UIView {
    private let references: ReferenceController
    private var card: Reference
    private var picture: ReferencePicture?
    /// Holds the picture with its shadow. The marks around it do not fade with it.
    private let surface = CALayer()
    private let content = CALayer()
    private let outline = CAShapeLayer()
    private let knobs = CAShapeLayer()
    private var isSelected = false
    private var grip = Grip()

    private struct Grip {
        /// `size` changes the size with one finger at a corner.
        enum Action { case idle, waiting, move, size, pick }

        var action = Action.idle
        var active: [UITouch] = []
        var mostFingers = 0
        var start = CGPoint.zero
        /// The middle of all fingers and how far they are apart, in the window.
        var last = CGPoint.zero
        var spread: CGFloat = 0
        var lastTime: TimeInterval = 0
        var velocity = CGVector.zero
        /// Where the card is while it is being moved.
        var frame = CGRect.zero
        /// The corner that stays where it is while the opposite one is dragged.
        var anchor = CGPoint.zero
        var holdTimer: Task<Void, Never>?
    }

    /// Room around the card for the handles, which reach over its edge.
    static let margin: CGFloat = 20
    private var area: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    private static let moveThreshold: CGFloat = 6
    private static let holdDelay = Duration.milliseconds(380)
    private static let cornerReach: CGFloat = 24
    private static let shadowRadius: CGFloat = 14

    init(_ references: ReferenceController, _ card: Reference) {
        (self.references, self.card) = (references, card)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        layer.addSublayer(surface)
        surface.addSublayer(content)
        for mark in [outline, knobs] {
            mark.lineWidth = 2
            mark.isHidden = true
            layer.addSublayer(mark)
        }
        outline.fillColor = nil
        knobs.fillColor = UIColor.white.cgColor
        (knobs.shadowOpacity, knobs.shadowRadius, knobs.shadowOffset) = (0.4, 1.5, .zero)
        (surface.shadowOpacity, surface.shadowRadius, surface.shadowOffset) = (0.24, Self.shadowRadius, CGSize(width: 0, height: 5))
        content.minificationFilter = .trilinear
        content.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Picture")
        accessibilityTraits = [.image, .button]
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        pinch.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(pinch)
        addInteraction(UIDropInteraction(delegate: references.drop))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Showing

    func show(_ card: Reference, _ picture: ReferencePicture?, isSelected: Bool) {
        self.card = card
        withoutAnimation {
            surface.opacity = Float(card.opacity)
            if picture !== self.picture {
                self.picture = picture
                content.contents = picture?.image
                content.magnificationFilter = picture?.hasHardPixels == true ? .nearest : .linear
                if window != nil, !UIAccessibility.isReduceMotionEnabled { content.add(CATransition(), forKey: "appear") }
            }
            // Until it is there, a quiet surface keeps its place.
            content.backgroundColor = picture == nil ? UIColor.systemFill.resolvedColor(with: traitCollection).cgColor : nil
        }
        if isSelected != self.isSelected {
            self.isSelected = isSelected
            for mark in [outline, knobs] { mark.isHidden = !isSelected }
        }
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity"), growth = CABasicAnimation(keyPath: "transform.scale"), both = CAAnimationGroup()
        (fade.fromValue, growth.fromValue) = (0, UIAccessibility.isReduceMotionEnabled ? 1 : 0.9)
        both.animations = [fade, growth]
        (both.duration, both.timingFunction) = (0.25, CAMediaTimingFunction(name: .easeOut))
        layer.add(both, forKey: "arrive")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        withoutAnimation {
            // A picture that was cut out has no corners of its own to round, and throws a shadow in its own shape.
            let area = area, isCutOut = picture?.hasHoles == true, radius = isCutOut ? 0 : min(16, min(area.width, area.height) * 0.12)
            (surface.frame, content.frame) = (area, CGRect(origin: .zero, size: area.size))
            (content.cornerRadius, content.masksToBounds) = (radius, !isCutOut)
            surface.shadowPath = isCutOut ? nil : UIBezierPath(roundedRect: content.frame, cornerRadius: radius).cgPath
            let place = area.insetBy(dx: -1, dy: -1)
            outline.path = UIBezierPath(roundedRect: place, cornerRadius: radius + 1).cgPath
            // In the middle of each round corner.
            knobs.path = CGPath.knobs(at: Self.corners(of: place.insetBy(dx: (radius + 1) * 0.29, dy: (radius + 1) * 0.29)))
            for mark in [outline, knobs] { mark.strokeColor = tintColor.cgColor }
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func corners(of area: CGRect) -> [CGPoint] {
        [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY), CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.minX, y: area.maxY)]
    }

    // MARK: Touches

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { area.contains(point) || corner(at: point) != nil }

    private func corner(at point: CGPoint) -> Int? {
        guard isSelected else { return nil }
        let gaps = Self.corners(of: area).map { hypot($0.x - point.x, $0.y - point.y) }, closest = gaps.indices.min { gaps[$0] < gaps[$1] }!
        return gaps[closest] < Self.cornerReach ? closest : nil
    }

    private var pixels: PixelController? { references.editor.mode == .pixel && !references.editor.hidesTools ? references.editor.pixels : nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        grip.mostFingers = max(grip.mostFingers, grip.active.count + touches.count)
        // A third finger, or a palm beside the Pencil, changes nothing.
        guard grip.active.count < 2, !grip.active.contains(where: { $0.type == .pencil }) else { return }
        grip.active += Array(touches.prefix(2 - grip.active.count))
        if grip.action == .idle, let first = grip.active.first { begin(first) }
        if grip.active.count > 1 { grip.holdTimer?.cancel() }
        measure()
    }

    private func begin(_ touch: UITouch) {
        let frame = references.frame(of: card)
        grip.action = .waiting
        (grip.start, grip.lastTime, grip.frame) = (touch.location(in: nil), touch.timestamp, frame)
        if pixels?.isPicking == true {
            grip.action = .pick
            pick(at: grip.start)
        } else if let corner = corner(at: touch.location(in: self)) {
            grip.anchor = Self.corners(of: frame)[(corner + 2) % 4]
            // Follows the corner itself, wherever the finger has taken the handle.
            grip.start = CGPoint(x: grip.start.x - Self.corners(of: frame)[corner].x, y: grip.start.y - Self.corners(of: frame)[corner].y)
            grip.action = .size
        } else if pixels != nil {
            startHoldTimer()
        }
    }

    /// Notes where the fingers are, so that nothing jumps when one of them comes or goes.
    private func measure() {
        let places = grip.active.map { $0.location(in: nil) }, count = CGFloat(max(places.count, 1))
        grip.last = CGPoint(x: places.reduce(0) { $0 + $1.x } / count, y: places.reduce(0) { $0 + $1.y } / count)
        grip.spread = places.count == 2 ? hypot(places[0].x - places[1].x, places[0].y - places[1].y) : 0
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let first = grip.active.first else { return }
        let last = grip.last, spread = grip.spread, place = first.location(in: nil)
        switch grip.action {
        case .idle: return
        case .pick: return pick(at: place)
        case .size:
            return resize(to: CGPoint(x: place.x - grip.start.x, y: place.y - grip.start.y))
        case .waiting:
            measure()
            let isMoving = hypot(grip.last.x - last.x, grip.last.y - last.y) > Self.moveThreshold || abs(grip.spread - spread) > Self.moveThreshold
            guard isMoving else { return (grip.last, grip.spread) = (last, spread) }
            grip.holdTimer?.cancel()
            grip.action = .move
        case .move:
            measure()
        }
        let time = max(first.timestamp - grip.lastTime, 0.001), way = CGVector(dx: grip.last.x - last.x, dy: grip.last.y - last.y)
        grip.velocity = CGVector(dx: grip.velocity.dx * 0.6 + way.dx / time * 0.4, dy: grip.velocity.dy * 0.6 + way.dy / time * 0.4)
        grip.lastTime = first.timestamp
        zoom(by: spread > 1 && grip.spread > 1 ? grip.spread / spread : 1, from: last, to: grip.last)
        references.hold(card.id, at: grip.frame)
    }

    /// Whatever was below the middle of the fingers stays there.
    private func zoom(by factor: CGFloat, from start: CGPoint, to end: CGPoint) {
        let old = grip.frame, size = references.layout.size(max(old.width, old.height) * factor, for: card), real = size.width / max(old.width, 1)
        grip.frame = CGRect(x: end.x + (old.minX - start.x) * real, y: end.y + (old.minY - start.y) * real, width: size.width, height: size.height)
    }

    private func resize(to corner: CGPoint) {
        let anchor = grip.anchor, old = grip.frame, way = CGPoint(x: corner.x - anchor.x, y: corner.y - anchor.y)
        let isLeft = anchor.x > old.midX, isUpper = anchor.y > old.midY
        // The part of the way that goes along the diagonal.
        let along = (way.x * (isLeft ? -old.width : old.width) + way.y * (isUpper ? -old.height : old.height)) / max(old.width * old.width + old.height * old.height, 1)
        let size = references.layout.size(max(old.width, old.height) * max(along, 0.01), for: card)
        grip.frame = CGRect(x: isLeft ? anchor.x - size.width : anchor.x, y: isUpper ? anchor.y - size.height : anchor.y, width: size.width, height: size.height)
        references.hold(card.id, at: grip.frame)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let first = grip.active.first
        grip.active.removeAll { touches.contains($0) }
        guard grip.active.isEmpty, let first else { return measure() }
        grip.holdTimer?.cancel()
        switch grip.action {
        case .waiting:
            // Two and three fingers mean the same everywhere.
            switch grip.mostFingers {
            case 1: references.tapCard(card.id)
            case 2: references.editor.undo()
            default: references.editor.redo()
            }
        case .move: references.letGo(velocity: first.timestamp - grip.lastTime < 0.05 ? grip.velocity : .zero)
        case .size: references.letGo()
        case .pick: pixels?.endPicking(keeping: true)
        case .idle: break
        }
        grip = Grip()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        grip.holdTimer?.cancel()
        if grip.action == .pick { pixels?.endPicking(keeping: false) }
        references.letGo()
        grip = Grip()
    }

    // MARK: Picking colors

    private func startHoldTimer() {
        grip.holdTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, grip.action == .waiting else { return }
            grip.action = .pick
            pixels?.isPicking = true
            pick(at: grip.last)
        }
    }

    private func pick(at place: CGPoint) { pixels?.loupe = references.loupe(on: card, at: place) }

    // MARK: Trackpad and accessibility

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        let place = recognizer.location(in: nil)
        switch recognizer.state {
        case .began: grip.frame = references.frame(of: card)
        case .changed:
            zoom(by: recognizer.scale, from: place, to: place)
            references.hold(card.id, at: grip.frame)
        default: references.letGo()
        }
        recognizer.scale = 1
    }

    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(area, in: self) }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        references.tapCard(card.id)
        return true
    }
}

private extension CGPath {
    /// White dots that can be taken hold of, like those around a selection on the flat sheet.
    static func knobs(at places: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        for place in places { path.addEllipse(in: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12)) }
        return path
    }
}
