import CoreGraphics

/// Finds the place of a card in a window of any shape.
nonisolated struct CardLayout: Equatable {
    /// The size of the whole window.
    var window = CGSize.zero
    /// The part of it that cards stay in.
    var area = CGRect.zero
    /// Everything that lies on top of the cards and stays where it is, such as panels.
    var covers: [CGRect] = []

    static let gap: CGFloat = 12
    private static let smallest: CGFloat = 80
    /// A finger has to find even the narrowest card.
    private static let narrowest: CGFloat = 40

    private var unit: CGFloat { max(min(window.width, window.height), 1) }

    /// The size of a card whose longer side has a length, or as much of it as fits into the window.
    func size(_ length: CGFloat, for card: Reference) -> CGSize {
        let long = CGFloat(max(card.width, card.height, 1)), shape = CGSize(width: CGFloat(max(card.width, 1)) / long, height: CGFloat(max(card.height, 1)) / long)
        let length = min(max(length, Self.smallest, Self.narrowest / min(shape.width, shape.height)), area.width / shape.width, area.height / shape.height)
        return CGSize(width: shape.width * length, height: shape.height * length)
    }

    /// Where a card shows. It moves aside for as long as something covers its place.
    func frame(of card: Reference) -> CGRect {
        let size = size(CGFloat(card.size) * unit, for: card)
        return free(CGRect(
            x: area.minX + (area.width - size.width) * CGFloat(card.place.x), y: area.minY + (area.height - size.height) * CGFloat(card.place.y),
            width: size.width, height: size.height))
    }

    /// Notes where a card is now, and how large.
    func put(_ card: inout Reference, at frame: CGRect) {
        func share(_ start: CGFloat, of room: CGFloat) -> Double { room > 1 ? Double(min(max(start / room, 0), 1)) : 0.5 }
        card.size = Double(max(frame.width, frame.height) / unit)
        card.place = SIMD2(share(frame.minX - area.minX, of: area.width - frame.width), share(frame.minY - area.minY, of: area.height - frame.height))
    }

    /// The place closest to a wanted one that is inside of the window and not covered. When there is none, as little as possible gets covered.
    func free(_ wanted: CGRect, around others: [CGRect] = []) -> CGRect {
        let taken = (covers + others).map { $0.insetBy(dx: -Self.gap, dy: -Self.gap) }
        func inside(_ start: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(min(start, high - length), low) }
        let xs = ([wanted.minX] + taken.flatMap { [$0.minX - wanted.width, $0.maxX] }).map { inside($0, wanted.width, area.minX, area.maxX) }
        let ys = ([wanted.minY] + taken.flatMap { [$0.minY - wanted.height, $0.maxY] }).map { inside($0, wanted.height, area.minY, area.maxY) }
        var best = (frame: wanted, hidden: CGFloat.infinity, way: CGFloat.infinity)
        for x in xs {
            for y in ys {
                let frame = CGRect(x: x, y: y, width: wanted.width, height: wanted.height), way = hypot(x - wanted.minX, y - wanted.minY)
                let hidden = taken.reduce(0) { $0 + $1.shared(with: frame) }.rounded()
                if (hidden, way) < (best.hidden, best.way) { best = (frame, hidden, way) }
            }
        }
        return best.frame
    }

    /// A place for a card that is new: at the top of the leading edge, or as close to it as others allow.
    func first(for card: Reference, around others: [CGRect]) -> CGRect {
        let place = free(CGRect(origin: area.origin, size: size(CGFloat(card.size) * unit, for: card)), around: others)
        guard let last = others.last, others.contains(where: { $0.shared(with: place) > 1 }) else { return place }
        // With a full window, it lies on the last one like the next card of a deck.
        return free(CGRect(origin: CGPoint(x: last.minX + 28, y: last.minY + 28), size: place.size))
    }

    /// Where a bar with the controls of a card goes: above it, below it, or on its lower end when nothing else is free.
    func bar(_ size: CGSize, for card: CGRect) -> CGRect {
        func place(at y: CGFloat) -> CGRect { CGRect(x: card.midX - size.width / 2, y: y, width: size.width, height: size.height) }
        // The lowest row belongs to the bars of the tools, however long they are.
        let others = [CGRect(x: area.minX, y: area.maxY - size.height, width: area.width, height: size.height)]
        for wanted in [place(at: card.minY - Self.gap - size.height), place(at: card.maxY + Self.gap)] {
            let place = free(wanted, around: others + [card]), isBeside = place.minX < card.maxX && place.maxX > card.minX
            // It may slide to the side, but not away from the edge of the card.
            if abs(place.minY - wanted.minY) < 1, isBeside, (covers + others + [card]).allSatisfy({ $0.shared(with: place) < 1 }) { return place }
        }
        return free(place(at: min(card.maxY, area.maxY) - Self.gap - size.height), around: others)
    }

    /// The place of the bars at the bottom, above panels that are there already.
    func bottomBar(_ size: CGSize) -> CGRect { free(CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height, width: size.width, height: size.height)) }
}

private nonisolated extension CGRect {
    /// How much of two areas is the same.
    func shared(with other: CGRect) -> CGFloat {
        max(min(maxX, other.maxX) - max(minX, other.minX), 0) * max(min(maxY, other.maxY) - max(minY, other.minY), 0)
    }
}
