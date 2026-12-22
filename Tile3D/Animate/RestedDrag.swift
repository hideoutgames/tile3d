import UIKit

/// Begins when a finger moves after it has rested for a moment.
///
/// Until then it only watches, because the same finger may also open the menu of the system by staying where it is.
final class RestedDragRecognizer: UIGestureRecognizer {
    private static let restTime = 0.2
    /// How far a finger may roll while it rests.
    private static let slack: CGFloat = 5

    /// Called when the finger has rested for long enough.
    var onRest: () -> Void = {}
    /// Called right before the drag begins.
    var onBegin: () -> Void = {}
    /// Where the finger came down.
    private(set) var start = CGPoint.zero
    private var hasRested = false
    private var timer: Timer?

    /// The menu pushes everything else aside as soon as it gets ready, which is long before it opens. When it does open, the
    /// system takes the finger away.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer || other is UIPinchGestureRecognizer }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard numberOfTouches == touches.count, touches.count == 1, let touch = touches.first else { return state = state == .possible ? .failed : .cancelled }
        start = touch.location(in: view)
        let timer = Timer(timeInterval: Self.restTime, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.rest() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func rest() {
        guard state == .possible else { return }
        hasRested = true
        onRest()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return state = .changed }
        let point = location(in: view), isMoving = hypot(point.x - start.x, point.y - start.y) > Self.slack
        guard isMoving else { return }
        // Whoever moves right away wants something else.
        guard hasRested else { return state = .failed }
        onBegin()
        state = .began
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .ended }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .cancelled }

    override func reset() {
        super.reset()
        timer?.invalidate()
        (timer, hasRested) = (nil, false)
    }
}
