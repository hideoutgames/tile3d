import MetalKit
import SwiftUI

/// The two sides of Pixel mode: one fills the window, and the other one sits in the corner until it is tapped.
struct PixelStage: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> PixelStageView { PixelStageView(editor: editor) }
    func updateUIView(_ view: PixelStageView, context: Context) {}

    /// The card in the corner: a row with a title, and the picture below it.
    static let cornerSize = CGSize(width: Metrics.panelWidth, height: 214)
    static let cornerPadding: CGFloat = 6
    static let titleHeight: CGFloat = 38
    static let pictureSize = CGSize(width: cornerSize.width - 2 * cornerPadding, height: cornerSize.height - titleHeight - cornerPadding)
    /// Room for the bar with tool options that runs along the bottom of a narrow window.
    static let barHeight: CGFloat = 62

    static func isNarrow(_ width: CGFloat) -> Bool { width < 1000 }

    /// How much smaller than the window its content looks in the corner.
    static func cornerScale(for size: CGSize) -> CGFloat {
        max(pictureSize.width / max(size.width, 1), pictureSize.height / max(size.height, 1))
    }
}

/// Keeps both canvases as large as the window at all times. The one in the corner only looks smaller,
/// so nothing has to be arranged again while they trade places.
final class PixelStageView: UIView {
    private let editor: Editor
    private let sheet: PixelCanvasView
    private let model: SceneCanvasView
    private let sheetPane: StagePane
    private let modelPane: StagePane
    private let panel = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private var isOnModel: Bool
    private var hidesCorner = false

    private var link: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private static let duration: CFTimeInterval = 0.46

    init(editor: Editor) {
        self.editor = editor
        sheet = PixelCanvasView(editor: editor)
        model = SceneCanvasView(editor: editor, isOnStage: true)
        sheetPane = StagePane(sheet)
        modelPane = StagePane(model)
        isOnModel = editor.pixels.paintsOnModel
        super.init(frame: .zero)
        // Both canvases have this background too, so their edges do not show while they move.
        backgroundColor = UIColor { traits in
            let color = MainActor.assumeIsolated { CanvasColors(traits).background }
            return UIColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1)
        }
        panel.cornerConfiguration = .corners(radius: .fixed(Double(Metrics.panelRadius)))
        for view in [sheetPane, modelPane, panel] { addSubview(view) }
        for pane in [sheetPane, modelPane] { pane.tap.addTarget(self, action: #selector(tapCorner)) }
        panel.contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapCorner)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var bigPane: StagePane { isOnModel ? modelPane : sheetPane }
    private var smallPane: StagePane { isOnModel ? sheetPane : modelPane }

    // MARK: Updating

    override func updateProperties() {
        super.updateProperties()
        if editor.pixels.paintsOnModel != isOnModel {
            isOnModel.toggle()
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

    /// Tells both canvases which role they have.
    private func prepareCanvases() {
        let scale = PixelStage.cornerScale(for: bounds.size)
        sheet.cornerScale = isOnModel ? scale : nil
        model.previewScale = isOnModel ? nil : scale
        sheet.barInsets = safeAreaInsets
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
        editor.pixels.paint(onModel: !isOnModel)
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
        // On its way out, it leaves the touches to the canvas of the next mode.
        guard editor.mode == .pixel else { return nil }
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
