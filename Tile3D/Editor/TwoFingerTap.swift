import UIKit

/// Tells a tap with two fingers from everything else that fingers do.
nonisolated struct FingerCount {
    /// How far a finger may go, and how long all of it may take.
    private static let reach: CGFloat = 24, patience: TimeInterval = 0.8

    private var starts: [Int: CGPoint] = [:]
    private var first: TimeInterval = 0
    private var isTap = true
    /// How many were down at once since there was none the last time. That still counts after they have left, until the next one comes.
    private(set) var most = 0
    /// Where they came down, each of them.
    private(set) var places: [CGPoint] = []

    mutating func down(_ finger: Int, at place: CGPoint, time: TimeInterval) {
        if starts.isEmpty { (first, isTap, most, places) = (time, true, 0, []) }
        starts[finger] = place
        places.append(place)
        most = max(most, starts.count)
    }

    mutating func move(_ finger: Int, to place: CGPoint) {
        if let start = starts[finger], hypot(place.x - start.x, place.y - start.y) > Self.reach { isTap = false }
    }

    /// Tells whether it was a tap with two fingers as soon as the last one has left. Nil while there are others.
    mutating func up(_ finger: Int, time: TimeInterval, isCancelled: Bool = false) -> Bool? {
        starts[finger] = nil
        if isCancelled { isTap = false }
        return starts.isEmpty ? isTap && most == 2 && places.count == 2 && time - first < Self.patience : nil
    }

    /// The system has taken the fingers away.
    mutating func end() { starts = [:] }
}

/// A tap with two fingers. On a real screen they never leave at quite the same time, so the first one looks like a tap of its own, and that would end
/// the recognizer of the system. This one goes on whatever others make of the fingers.
final class TwoFingerTap: UIGestureRecognizer {
    private var fingers = FingerCount()
    private var numbers: [UITouch: Int] = [:]
    private var next = 0
    private var lastTime: TimeInterval = 0

    /// Whether several fingers are down or have just left, so that none of them is a tap of its own. Others hear of that a moment later.
    var hasSeveral: Bool { fingers.most > 1 && (!numbers.isEmpty || ProcessInfo.processInfo.systemUptime - lastTime < 0.4) }
    /// Where the last finger came down.
    var lastPlace: CGPoint { fingers.places.last ?? .zero }
    /// Between both fingers.
    var middle: CGPoint {
        let sum = fingers.places.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }, count = CGFloat(max(fingers.places.count, 1))
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        (cancelsTouchesInView, delaysTouchesEnded) = (false, false)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            // A hand that rests while the pencil taps is no second finger.
            if touch.type != .direct { (fingers, numbers) = (FingerCount(), [:]) } else if numbers.keys.contains(where: { $0.type != .direct }) { continue }
            next += 1
            numbers[touch] = next
            fingers.down(next, at: touch.location(in: view), time: event.timestamp)
        }
    }

    override func reset() {
        super.reset()
        numbers = [:]
        fingers.end()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { if let number = numbers[touch] { fingers.move(number, to: touch.location(in: view)) } }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches, event, isCancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches, event, isCancelled: true) }

    private func leave(_ touches: Set<UITouch>, _ event: UIEvent, isCancelled: Bool) {
        lastTime = event.timestamp
        for touch in touches {
            guard let number = numbers.removeValue(forKey: touch), let isTap = fingers.up(number, time: event.timestamp, isCancelled: isCancelled) else { continue }
            state = isTap ? .recognized : .failed
        }
    }
}
