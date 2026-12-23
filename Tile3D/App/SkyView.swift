import SwiftUI

/// The sky behind the main menu. Cards scroll in front of it, so nothing in it is ever drawn anew.
struct SkyView: View {
    /// Where the light of the horizon begins.
    let horizon: CGFloat
    /// How far the sun shines in from the corner.
    let glow: CGFloat
    let scroll: SkyScroll
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCovered) private var isCovered
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let colors = Backdrop.colors(scheme)
        ZStack(alignment: .top) {
            colors[0]
            if scheme == .dark { Stars(isMoving: !reduceMotion && !isCovered && phase == .active, scroll: scroll) }
            LinearGradient(colors: [colors[1].opacity(0), colors[1]], startPoint: .top, endPoint: .bottom).padding(.top, horizon)
            if scheme == .light {
                RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)], center: .topLeading, startRadius: 0, endRadius: glow)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How far the cards are scrolled. The sky hears about it directly, because no view has to be made again for that.
final class SkyScroll {
    fileprivate weak var stars: StarsView?
    var offset: CGFloat = 0 {
        didSet { if offset != oldValue { stars?.follow() } }
    }
}

private struct Stars: UIViewRepresentable {
    let isMoving: Bool
    let scroll: SkyScroll

    func makeUIView(context: Context) -> StarsView { StarsView(scroll) }
    func updateUIView(_ view: StarsView, context: Context) { view.isMoving = isMoving }
}

/// Stars that twinkle at night. Both tabs of the main menu have their own, and they look the same in both, because everything only depends
/// on the time.
final class StarsView: UIView {
    private let scroll: SkyScroll
    private let stars = CALayer()
    var isMoving = false {
        didSet {
            guard isMoving != oldValue else { return }
            if isMoving != (Self.start != nil) { (Self.passed, Self.start) = (Self.time, isMoving ? CACurrentMediaTime() : nil) }
            arrange()
        }
    }

    /// Seconds that skies have moved for, up to the last time that they began to. While they rest, so do the seconds, and nothing jumps
    /// afterward.
    private static var passed = 0.0
    private static var start: CFTimeInterval?
    private static var time: Double { passed + (start.map { CACurrentMediaTime() - $0 } ?? 0) }

    init(_ scroll: SkyScroll) {
        self.scroll = scroll
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(stars)
        scroll.stars = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        arrange()
    }

    /// The system forgets what moves when the view leaves the screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        arrange()
    }

    private func arrange() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let time = Self.time, moves = isMoving && window != nil
        for (index, star) in Star.all.enumerated() { show(star, index, time: time, moves: moves) }
        CATransaction.commit()
        follow()
    }

    private func show(_ star: Star, _ index: Int, time: Double, moves: Bool) {
        let layer = stars.sublayers.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? CALayer()
        layer.bounds.size = CGSize(width: star.size, height: star.size)
        layer.cornerRadius = star.size / 2
        layer.backgroundColor = CGColor(gray: 1, alpha: 1)
        layer.position = CGPoint(x: star.x * bounds.width, y: star.y * bounds.height)
        layer.opacity = Float(star.brightness * 0.75)
        if layer.superlayer == nil { stars.addSublayer(layer) }
        layer.removeAnimation(forKey: "twinkle")
        guard moves else { return }
        let twinkle = CABasicAnimation(keyPath: "opacity")
        (twinkle.fromValue, twinkle.toValue) = (star.brightness * 0.5, star.brightness)
        twinkle.duration = star.pause
        twinkle.autoreverses = true
        twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        twinkle.timeOffset = (time + star.phase).truncatingRemainder(dividingBy: star.pause * 2)
        twinkle.repeatCount = .infinity
        // It is slow enough to look smooth with half of the images.
        twinkle.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        layer.add(twinkle, forKey: "twinkle")
    }

    /// They are so far away that they move much less than the cards, and never leave.
    fileprivate func follow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stars.setAffineTransform(CGAffineTransform(translationX: 0, y: -min(scroll.offset, 800) * 0.12))
        CATransaction.commit()
    }

    private struct Star {
        /// A share of the sky.
        var x, y: Double
        var size: CGFloat
        var brightness: Double
        /// The seconds between bright and dim, and where it begins.
        var pause, phase: Double

        static let all: [Star] = {
            var seed: UInt64 = 77
            func random() -> Double {
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                return Double(seed % 10_000) / 10_000
            }
            return (0..<70).map { _ in
                let x = random(), y = random(), strength = random()
                return Star(x: x, y: y, size: 1.2 + 1.6 * strength, brightness: 0.25 + 0.55 * strength, pause: .pi / (0.6 + strength), phase: x * 40)
            }
        }()
    }
}
