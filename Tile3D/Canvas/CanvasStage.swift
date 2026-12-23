import MetalKit
import SwiftUI

/// Two canvases that share the window: one fills it, and the other one sits in the corner until it is tapped.
///
/// Both are as large as the window at all times. The one in the corner only looks smaller, so nothing has to be arranged again while they
/// trade places. Every mode with two canvases has a stage of its own, which says what they are.
class CanvasStageView: UIView {
    let editor: Editor
    private let firstPane: StagePane
    private let secondPane: StagePane
    private let panel = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private(set) var isSecondInFront: Bool
    private var hidesCorner = false

    private var link: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private static let duration: CFTimeInterval = 0.46

    init(editor: Editor, first: MTKView, second: MTKView, isSecondInFront: Bool) {
        (self.editor, self.isSecondInFront) = (editor, isSecondInFront)
        (firstPane, secondPane) = (StagePane(first), StagePane(second))
        super.init(frame: .zero)
        panel.cornerConfiguration = .corners(radius: .fixed(Double(Metrics.panelRadius)))
        for view in [firstPane, secondPane, panel] { addSubview(view) }
        for pane in [firstPane, secondPane] { pane.tap.addTarget(self, action: #selector(tapCorner)) }
        panel.contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapCorner)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var bigPane: StagePane { isSecondInFront ? secondPane : firstPane }
    private var smallPane: StagePane { isSecondInFront ? firstPane : secondPane }

    // MARK: What a mode decides

    /// Whether the second canvas has to be in front.
    var wantsSecond: Bool { isSecondInFront }
    /// On its way out, a stage leaves the touches to the canvas of the next mode.
    var isCurrent: Bool { true }

    /// Brings the other canvas forward.
    func bringForward(second: Bool) {}

    /// Tells both canvases which role they have, and how much smaller the one in the corner is.
    func prepareCanvases(cornerScale: CGFloat) {}

    // MARK: Updating

    override func updateProperties() {
        super.updateProperties()
        // Both canvases have this background too, so their edges do not show while they move.
        let color = CanvasColors(dayTraits).at(night: editor.isInTheDark ? 1 : 0).background
        backgroundColor = UIColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1)
        if wantsSecond != isSecondInFront {
            isSecondInFront.toggle()
            trade()
        }
        if editor.hidesTools != hidesCorner {
            hidesCorner.toggle()
            UIView.animate(withDuration: 0.25) { [self] in arrange(link == nil ? 1 : progress) }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        prepareCanvases()
        arrange(link == nil ? 1 : progress)
        sharpenCanvases()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    private func prepareCanvases() {
        prepareCanvases(cornerScale: PixelStage.cornerScale(for: bounds.size))
        for pane in [bigPane, smallPane] { pane.tap.isEnabled = pane === smallPane }
    }

    /// Draws no more pixels than can be seen. On its way to the corner, a canvas stays sharp until it has arrived.
    ///
    /// Comes after the canvases got their new shape, because a Metal view works out its scale from both.
    private func sharpenCanvases() {
        let sharp = traitCollection.displayScale
        bigPane.canvas.setSharpness(sharp)
        smallPane.canvas.setSharpness(link == nil ? sharp * PixelStage.cornerScale(for: bounds.size) : sharp)
    }

    // MARK: Trading places

    @objc private func tapCorner() {
        guard link == nil else { return }
        bringForward(second: !isSecondInFront)
    }

    private func trade() {
        stop()
        guard window != nil, bounds.width > 0 else { return setNeedsLayout() }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.25, options: .transitionCrossDissolve) { [self] in
                setNeedsLayout()
                layoutIfNeeded()
            }
            return
        }
        startTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
        setNeedsLayout()
    }

    /// Whoever starts to draw does not have to wait until both sides have arrived. A second tap on the corner does nothing.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isCurrent else { return nil }
        if link != nil, event?.type == .touches {
            if corner.contains(point) { return self }
            stop()
            layoutIfNeeded()
        }
        return super.hitTest(point, with: event)
    }

    private var progress: CGFloat {
        let time = min(max((CACurrentMediaTime() - startTime) / Self.duration, 0), 1)
        return CGFloat(1 - pow(1 - time, 3))
    }

    @objc private func step() {
        if CACurrentMediaTime() - startTime >= Self.duration { stop() } else { setNeedsLayout() }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        setNeedsLayout()
    }

    /// The card in the corner, in line with the controls that float over the canvas.
    private var corner: CGRect {
        let free = bounds.inset(by: safeAreaInsets).insetBy(dx: Metrics.margin, dy: Metrics.margin), size = PixelStage.cornerSize
        let lift = PixelStage.isNarrow(bounds.width) ? PixelStage.barHeight : 0
        return CGRect(x: free.maxX - size.width, y: free.maxY - size.height - lift, width: size.width, height: size.height)
    }

    /// Places both sides somewhere between trading places. At 1 they have arrived.
    ///
    /// Half way they cover exactly the same area. That is where the one that shrinks comes back on top, faded in.
    private func arrange(_ progress: CGFloat) {
        let corner = corner
        let picture = CGRect(origin: CGPoint(x: corner.minX + PixelStage.cornerPadding, y: corner.minY + PixelStage.titleHeight), size: PixelStage.pictureSize)
        bigPane.place(picture.mixed(with: bounds, progress), content: bounds.size, rounding: 1 - progress)
        smallPane.place(bounds.mixed(with: picture, progress), content: bounds.size, rounding: progress)
        panel.frame = corner

        let isPastHalf = progress >= 0.5
        let order = isPastHalf ? [bigPane, panel, smallPane] : [smallPane, panel, bigPane]
        if subviews != order { for view in order { bringSubviewToFront(view) } }
        let fade = hidesCorner ? 0 : isPastHalf ? min((progress - 0.5) / 0.3, 1) : 1
        bigPane.alpha = 1
        smallPane.alpha = fade
        panel.alpha = fade
    }
}

/// Shows a canvas through an opening of any size. The canvas fills the opening and keeps its middle in the middle.
private final class StagePane: UIView {
    let canvas: MTKView
    let tap = UITapGestureRecognizer()

    init(_ canvas: MTKView) {
        self.canvas = canvas
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(canvas)
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The corners are fully round in the corner of the window, and square while the canvas fills it.
    func place(_ frame: CGRect, content: CGSize, rounding: CGFloat) {
        guard content.width > 0, content.height > 0 else { return }
        self.frame = frame
        let bottom = Double((Metrics.panelRadius - PixelStage.cornerPadding) * rounding)
        cornerConfiguration = .uniformEdges(topRadius: .fixed(bottom * 0.5), bottomRadius: .fixed(bottom))
        let scale = max(frame.width / content.width, frame.height / content.height)
        canvas.transform = .identity
        canvas.bounds = CGRect(origin: .zero, size: content)
        canvas.center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}

private extension MTKView {
    /// Metal views only follow changes of their size on their own, not changes of their resolution.
    func setSharpness(_ scale: CGFloat) {
        let wanted = CGSize(width: max((bounds.width * scale).rounded(), 1), height: max((bounds.height * scale).rounded(), 1))
        // Whole pixels make the real scale differ a little from the wanted one.
        guard abs(contentScaleFactor - scale) > 0.01 || drawableSize != wanted else { return }
        autoResizeDrawable = false
        contentScaleFactor = scale
        drawableSize = wanted
        setNeedsDisplay()
    }
}

private extension CGRect {
    func mixed(with other: CGRect, _ t: CGFloat) -> CGRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return CGRect(x: mix(minX, other.minX), y: mix(minY, other.minY), width: mix(width, other.width), height: mix(height, other.height))
    }
}
