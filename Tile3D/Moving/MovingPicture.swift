import SwiftUI

/// Pictures that take turns. The system plays them by itself, in step with the tiles on the model.
struct MovingPicture: UIViewRepresentable {
    let pictures: [PixelImage]
    let rate: Double
    var swings = false
    /// Shows a tile next to itself, so that people see how it goes on.
    var repeats = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func makeUIView(context: Context) -> MovingPictureView { MovingPictureView() }

    func updateUIView(_ view: MovingPictureView, context: Context) {
        // Whoever has switched moving tiles on for the model wants to see them here too.
        view.show(pictures, rate: rate, swings: swings, repeats: repeats, isStill: reducesMotion && !CanvasSettings.shared.movesTiles)
    }
}

final class MovingPictureView: UIView {
    private struct Content: Equatable {
        var pictures: [Revision]
        var rate: Double
        var swings: Bool
        var repeats: Bool
        var isStill: Bool
        var pixels: Int
    }

    private let picture = CALayer()
    private var pictures: [PixelImage] = []
    private var content = Content(pictures: [], rate: 1, swings: false, repeats: false, isStill: false, pixels: 0)
    private var shown: Content?

    init() {
        super.init(frame: .zero)
        picture.magnificationFilter = .nearest
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.addSublayer(picture)
        layer.masksToBounds = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ pictures: [PixelImage], rate: Double, swings: Bool, repeats: Bool, isStill: Bool) {
        self.pictures = pictures
        content = Content(pictures: pictures.map(\.revision), rate: rate, swings: swings, repeats: repeats, isStill: isStill, pixels: content.pixels)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.pixels = Int((min(bounds.width, bounds.height) * traitCollection.displayScale).rounded())
        guard content != shown, content.pixels > 0, let first = pictures.first else { return }
        shown = content
        // About two tiles fit, or everything with a little room around it. Every pixel is a whole number of pixels on the screen, and what
        // does not fit reaches over the edge.
        let size = max(first.width, first.height), wanted = content.repeats ? (size > 32 ? size : size * 7 / 4) : size + 2
        let scale = max(content.pixels / wanted, 1), count = (content.pixels + scale - 1) / scale
        let side = CGFloat(count * scale) / traitCollection.displayScale
        picture.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let images = pictures.map { $0.centered(on: count, repeats: content.repeats).cgImage }
        picture.removeAllAnimations()
        // Without motion, a moment in the middle says the most.
        picture.contents = content.isStill ? images[images.count / 3] : images[0]
        guard images.count > 1, !content.isStill else { return }
        let steps = MovingTile(width: 1, height: 1, frames: images.map { _ in PixelPoint(x: 0, y: 0) }, swings: content.swings)
        picture.add(.turns(of: "contents", (0..<steps.count).map { images[steps.frame(atStep: $0)] }, rate: content.rate), forKey: "turns")
    }
}

extension CAAnimation {
    /// Jumps from value to value. All of these began when the clock did, so everything with the same rate is at the same place.
    static func turns(of keyPath: String, _ values: [Any], rate: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = (0...values.count).map { NSNumber(value: Double($0) / Double(values.count)) }
        animation.calculationMode = .discrete
        animation.duration = Double(values.count) / rate
        animation.beginTime = (CACurrentMediaTime() / animation.duration).rounded(.down) * animation.duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 60, preferred: 30)
        return animation
    }
}

private nonisolated extension PixelImage {
    /// The middle of a square with this many pixels on every side, with the picture around itself or nothing.
    func centered(on count: Int, repeats: Bool) -> PixelImage {
        let left = (count - width) / 2, top = (count - height) / 2
        var out = [RGBA](repeating: .clear, count: count * count)
        for y in 0..<count {
            for x in 0..<count {
                out[y * count + x] = repeats ? pixels[(y - top).wrapped(height) * width + (x - left).wrapped(width)] : self[x - left, y - top]
            }
        }
        return PixelImage(width: count, height: count, pixels: out)
    }
}
