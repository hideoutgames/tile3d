import CoreGraphics

/// Where frames and keys are on the timeline. Drawing, picking and dragging all share it.
nonisolated struct TimelineLayout: Equatable, Sendable {
    static let rulerHeight: CGFloat = 24
    static let summaryHeight: CGFloat = 36
    static let rowHeight: CGFloat = 30
    /// The ruler and the summary row, which stay in place while the rows scroll.
    static let topHeight = rulerHeight + summaryHeight
    static let namesWidth: CGFloat = 136
    static let keySize: CGFloat = 14
    /// From the outermost selected key to the grip that stretches the selection.
    static let gripOffset: CGFloat = 17
    /// Room before the first frame and after the last one.
    static let padding: CGFloat = 24
    static let widestFrame: CGFloat = 72

    enum Row: Hashable, Sendable {
        case ruler, summary
        case track(Int)
    }

    var size: CGSize
    var namesWidth: CGFloat = 0
    var frameCount: Int
    /// 1 fits the whole clip.
    var zoom: CGFloat = 1
    var offset = CGPoint.zero

    var laneWidth: CGFloat { max(size.width - namesWidth, 1) }
    private var fittedFrame: CGFloat { max(laneWidth - 2 * Self.padding, 1) / CGFloat(max(frameCount, 1)) }
    var maximumZoom: CGFloat { max(Self.widestFrame / fittedFrame, 1) }
    var pointsPerFrame: CGFloat { fittedFrame * min(max(zoom, 1), maximumZoom) }
    var contentWidth: CGFloat { pointsPerFrame * CGFloat(frameCount) + 2 * Self.padding }

    func contentHeight(rows: Int) -> CGFloat { Self.topHeight + CGFloat(rows) * Self.rowHeight }

    // MARK: Time

    func x(of frame: Double) -> CGFloat { namesWidth + Self.padding + CGFloat(frame) * pointsPerFrame - offset.x }
    func x(of frame: Int) -> CGFloat { x(of: Double(frame)) }

    /// The place in time under a point, which may be outside the clip.
    func time(at x: CGFloat) -> Double { Double((x + offset.x - namesWidth - Self.padding) / pointsPerFrame) }

    func frame(at x: CGFloat) -> Int { min(max(Int(time(at: x).rounded()), 0), frameCount) }

    /// Frames between two numbers on the ruler.
    var labelStep: Int { [1, 2, 4, 6, 12, 24, 48, 120].first { CGFloat($0) * pointsPerFrame >= 56 } ?? 240 }

    // MARK: Rows

    func row(at y: CGFloat, rows: Int) -> Row? {
        if y < Self.rulerHeight { return .ruler }
        if y < Self.topHeight { return .summary }
        let index = Int((y - Self.topHeight + offset.y) / Self.rowHeight)
        return index < rows ? .track(index) : nil
    }

    func middle(of row: Row) -> CGFloat {
        switch row {
        case .ruler: Self.rulerHeight / 2
        case .summary: Self.rulerHeight + Self.summaryHeight / 2
        case .track(let index): Self.topHeight + (CGFloat(index) + 0.5) * Self.rowHeight - offset.y
        }
    }

    /// The key closest to a horizontal position, within reach of a finger.
    func key(at x: CGFloat, in frames: [Int], reach: CGFloat = 22) -> Int? {
        frames.map { (frame: $0, gap: abs(self.x(of: $0) - x)) }
            .filter { $0.gap <= reach }
            .min { $0.gap < $1.gap }?.frame
    }

    /// Keys inside a rectangle, as row numbers with the frames in each.
    func keys(in area: CGRect, rows: [[Int]]) -> [Int: [Int]] {
        var result: [Int: [Int]] = [:]
        for (index, frames) in rows.enumerated() {
            let y = middle(of: .track(index))
            guard y >= area.minY, y <= area.maxY else { continue }
            let inside = frames.filter { x(of: $0) >= area.minX && x(of: $0) <= area.maxX }
            if !inside.isEmpty { result[index] = inside }
        }
        return result
    }

    // MARK: Scrolling

    /// Changes the zoom while the given time stays under the given point.
    mutating func setZoom(_ value: CGFloat, keeping time: Double, at x: CGFloat) {
        zoom = min(max(value, 1), maximumZoom)
        offset.x = namesWidth + Self.padding + CGFloat(time) * pointsPerFrame - x
        limitOffset()
    }

    mutating func limitOffset() { offset.x = min(max(offset.x, 0), max(contentWidth - laneWidth, 0)) }
}
