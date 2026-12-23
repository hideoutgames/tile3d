import SwiftUI

/// A cloud behind the main menu, in points from the top left.
nonisolated struct SkyCloud: Equatable {
    /// There are pictures of a few, with a look for the day and one for the night.
    enum Picture: String, CaseIterable {
        case wide = "Cloud Wide", round = "Cloud Round", small = "Cloud Small"
    }

    var picture: Picture
    /// The middle, at the time when the app starts.
    var start: CGPoint
    var width: CGFloat
    /// Points per second.
    var speed: CGFloat
    /// How far it moves along with the cards in front. Clouds that are farther away move less.
    var pull: CGFloat

    fileprivate var still: SkyCloud {
        var cloud = self
        cloud.speed = 0
        return cloud
    }
}

/// The sky behind the main menu. Cards scroll in front of it, so nothing in it is ever drawn anew: the system moves a few pictures.
struct SkyView: View {
    let clouds: [SkyCloud]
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
            SkyLayers(clouds: reduceMotion ? clouds.map(\.still) : clouds, isDark: scheme == .dark, isMoving: !reduceMotion && !isCovered && phase == .active, scroll: scroll)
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
    fileprivate weak var layers: SkyLayersView?
    var offset: CGFloat = 0 {
        didSet { if offset != oldValue { layers?.follow() } }
    }
}

private struct SkyLayers: UIViewRepresentable {
    let clouds: [SkyCloud]
    let isDark: Bool
    let isMoving: Bool
    let scroll: SkyScroll

    func makeUIView(context: Context) -> SkyLayersView { SkyLayersView(scroll) }
    func updateUIView(_ view: SkyLayersView, context: Context) { view.show(clouds, isDark: isDark, isMoving: isMoving) }
}

/// Clouds that drift and stars that twinkle. Both tabs of the main menu have their own, and everything is in the same place in both,
/// because it only depends on the time.
final class SkyLayersView: UIView {
    private let scroll: SkyScroll
    private let stars = CALayer()
    private var clouds: [(cloud: SkyCloud, layer: CALayer)] = []
    private var isDark = false
    private var isMoving = false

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
        scroll.layers = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ next: [SkyCloud], isDark: Bool, isMoving: Bool) {
        guard next != clouds.map(\.cloud) || isDark != self.isDark || isMoving != self.isMoving else { return }
        (self.isDark, self.isMoving) = (isDark, isMoving)
        if isMoving != (Self.start != nil) { (Self.passed, Self.start) = (Self.time, isMoving ? CACurrentMediaTime() : nil) }
        for (_, layer) in clouds.dropFirst(next.count) { layer.removeFromSuperlayer() }
        clouds = next.enumerated().map { index, cloud in (cloud, clouds.indices.contains(index) ? clouds[index].layer : CALayer()) }
        for (_, cloud) in clouds where cloud.superlayer == nil { layer.addSublayer(cloud) }
        arrange()
    }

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
        for (cloud, layer) in clouds {
            let picture = UIImage(named: cloud.picture.rawValue, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
            layer.contents = picture?.cgImage
            layer.bounds.size = CGSize(width: cloud.width, height: cloud.width * (picture.map { $0.size.height / $0.size.width } ?? 0))
            drift(cloud, layer, time: time, moves: moves)
        }
        stars.isHidden = !isDark
        if isDark { for (index, star) in Star.all.enumerated() { show(star, index, time: time, moves: moves) } }
        CATransaction.commit()
        follow()
    }

    /// Lets a cloud cross the sky. The ones that leave on one side come back on the other.
    private func drift(_ cloud: SkyCloud, _ layer: CALayer, time: Double, moves: Bool) {
        let way = bounds.width + cloud.width * 1.2, first = -cloud.width * 0.6
        let passed = (cloud.start.x - first + cloud.speed * time).truncatingRemainder(dividingBy: way)
        layer.position = CGPoint(x: first + passed, y: cloud.start.y)
        layer.removeAnimation(forKey: "drift")
        guard moves, cloud.speed > 0 else { return }
        let drift = CABasicAnimation(keyPath: "position.x")
        (drift.fromValue, drift.toValue) = (first, first + way)
        (drift.duration, drift.timeOffset) = (way / cloud.speed, passed / cloud.speed)
        layer.add(repeating(drift), forKey: "drift")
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
        layer.add(repeating(twinkle), forKey: "twinkle")
    }

    /// Everything is slow enough to look smooth with half of the images.
    private func repeating(_ animation: CABasicAnimation) -> CABasicAnimation {
        animation.repeatCount = .infinity
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return animation
    }

    fileprivate func follow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (cloud, layer) in clouds { layer.setAffineTransform(CGAffineTransform(translationX: 0, y: -scroll.offset * cloud.pull)) }
        // They are so far away that they never leave.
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
