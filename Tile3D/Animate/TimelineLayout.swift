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
    /// Room before the first frame.
    static let padding: CGFloat = 24
    /// Room after the last frame, for the handle that makes the clip longer.
    static let endPadding: CGFloat = 46
    /// From the last frame to that handle.
    static let endOffset: CGFloat = 30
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
    /// Points per frame while the length changes, whatever the zoom would make of it. The end stays below the finger.
    var scale: CGFloat?

    var laneWidth: CGFloat { max(size.width - namesWidth, 1) }
    var fittedFrame: CGFloat { max(laneWidth - Self.padding - Self.endPadding, 1) / CGFloat(max(frameCount, 1)) }
    var maximumZoom: CGFloat { max(Self.widestFrame / fittedFrame, 1) }
    var pointsPerFrame: CGFloat { scale ?? fittedFrame * min(max(zoom, 1), maximumZoom) }
    var contentWidth: CGFloat { pointsPerFrame * CGFloat(frameCount) + Self.padding + Self.endPadding }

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

    // MARK: Ranges

    /// A place that stays the same while the timeline scrolls.
    struct Place: Equatable, Sendable {
        /// The number of a track, or nil in the row for all keys.
        var row: Int?
        var time: Double
    }

    /// The place under a finger. A drag that began in the tracks does not leave them.
    func place(at point: CGPoint, rows: Int, staysInTracks: Bool = false) -> Place {
        guard rows > 0, point.y >= Self.topHeight || staysInTracks else { return Place(time: time(at: point.x)) }
        let y = min(max(point.y, Self.topHeight), max(size.height - 1, Self.topHeight))
        return Place(row: min(max(Int((y - Self.topHeight + offset.y) / Self.rowHeight), 0), rows - 1), time: time(at: point.x))
    }

    /// Keys between two places, as row numbers with the frames in each. Rows count as a whole, so nobody has to follow
    /// the line exactly. A range that begins in the row for all keys means every track.
    func keys(from start: Place, to end: Place, rows: [[Int]]) -> [Int: [Int]] {
        let reach = Double(4 / pointsPerFrame), first = min(start.time, end.time) - reach, last = max(start.time, end.time) + reach
        var result: [Int: [Int]] = [:]
        for (index, frames) in rows.enumerated() {
            if let row = start.row, index < min(row, end.row ?? row) || index > max(row, end.row ?? row) { continue }
            let inside = frames.filter { Double($0) >= first && Double($0) <= last }
            if !inside.isEmpty { result[index] = inside }
        }
        return result
    }

    /// The area that a range covers on screen.
    func area(from start: Place, to end: Place) -> CGRect {
        let left = x(of: min(start.time, end.time)) - 11, right = x(of: max(start.time, end.time)) + 11
        guard let row = start.row else { return CGRect(x: left, y: Self.rulerHeight + 2, width: right - left, height: max(size.height - Self.rulerHeight - 4, 0)) }
        let first = min(row, end.row ?? row), last = max(row, end.row ?? row), half = Self.rowHeight / 2 - 2
        let top = middle(of: .track(first)) - half
        return CGRect(x: left, y: top, width: right - left, height: middle(of: .track(last)) + half - top)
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
