/// Finds out how much detail the graphics chip can keep up with while something moves.
nonisolated struct Pace {
    /// The share of the time between two images that the canvas may take. The interface above it needs the rest.
    static let share = 0.4
    static let steps = 3
    /// Single images say little, because the chip changes its speed all the time.
    static let count = 8

    /// 0 is full detail.
    private(set) var step = 0
    private var times: [Double] = []

    /// Learns from an image. Both times are in seconds.
    mutating func add(_ time: Double, between images: Double) {
        times.append(time)
        guard times.count == Self.count else { return }
        let typical = times.sorted()[Self.count / 2], limit = images * Self.share
        times = []
        if typical > limit {
            step = min(step + 1, Self.steps - 1)
        } else if step > 0, typical < limit * 0.3 {
            // Goes back only when there is a lot of room, so that it does not jump to and fro.
            step -= 1
        }
    }
}

/// How much work goes into an image of the canvas.
nonisolated struct ImageDetail: Equatable {
    /// How many of the pixels of the screen are drawn in each direction.
    var pixels: Float = 1
    var shadowSize = 2048
    /// Looks at more places to find out how much light there is. In motion, nobody sees the difference.
    var isFine = true

    static let full = ImageDetail()
}

/// Takes a little detail away while something moves, when the graphics chip cannot keep up otherwise.
///
/// Nobody can tell a few pixels less while everything on screen moves, but everybody sees an image that comes too late.
/// While only the model changes, the rest of the screen stands still. Then the image stays sharp, and only shadows get softer.
nonisolated struct CanvasPace {
    enum Kind { case still, turning, changing }

    /// An image that comes later than this after the one before gets all details.
    static let rest = 0.09

    private var turning = Pace()
    private var changing = Pace()
    private var camera: OrbitCamera?
    private var last = -1.0

    /// Tells what the next image shows, compared to the one before.
    mutating func next(_ camera: OrbitCamera, at time: Double) -> Kind {
        defer { (self.camera, last) = (camera, time) }
        guard last >= 0, time - last < Self.rest else { return .still }
        return camera == self.camera ? .changing : .turning
    }

    func detail(for kind: Kind) -> ImageDetail {
        switch kind {
        case .still: .full
        case .turning: ImageDetail(pixels: [1, 0.75, 0.6][turning.step], shadowSize: turning.step > 0 ? 1024 : 2048, isFine: false)
        case .changing: ImageDetail(shadowSize: changing.step > 0 ? 1024 : 2048, isFine: false)
        }
    }

    mutating func add(_ time: Double, of kind: Kind, between images: Double) {
        switch kind {
        case .still: break
        case .turning: turning.add(time, between: images)
        case .changing: changing.add(time, between: images)
        }
    }
}
