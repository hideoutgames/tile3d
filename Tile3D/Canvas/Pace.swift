/// Finds out how much detail the graphics chip can keep up with while something moves.
///
/// How long an image takes says little on its own. The chip slows down on purpose as long as it gets everything done in time, to save
/// power. So the only thing that counts is whether images reach the screen late.
nonisolated struct Pace {
    static let steps = 3
    /// Single images may be late for many reasons.
    static let count = 8

    /// 0 is full detail.
    private(set) var step = 0
    private var images = 0
    private var late = 0
    private var busy = 0
    /// Rounds without a late image, and how many of them it takes to try more detail again. That takes longer every time it fails.
    private var calm = 0
    private var patience = 8

    /// Learns from an image. `isBusy` tells whether the chip had enough to do to be the reason for a delay.
    mutating func add(isLate: Bool, isBusy: Bool) {
        images += 1
        if isLate { late += 1 }
        if isBusy { busy += 1 }
        guard images == Self.count else { return }
        if late * 3 >= images, busy * 2 >= images {
            if step < Self.steps - 1 { step += 1 }
            (calm, patience) = (0, min(patience * 2, 64))
        } else if step > 0 {
            calm = late == 0 ? calm + 1 : 0
            if calm >= patience { (step, calm) = (step - 1, 0) }
        }
        (images, late, busy) = (0, 0, 0)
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
/// Nobody can tell a few pixels less while everything on screen moves, but everybody sees an image that comes too late, and one that
/// keeps changing between sharp and soft. While only the model changes, the rest of the screen stands still. Then the image stays sharp,
/// and only shadows get softer.
nonisolated struct CanvasPace {
    enum Kind { case still, turning, changing }

    /// An image that comes later than this after the one before gets all details.
    static let rest = 0.09
    /// A finger that stays on the canvas will probably go on moving, even when it stops for a moment.
    static let hold = 0.4
    /// The time between two images. Displays that could show more of them still get all details.
    static let image = 1 / 60.0

    private var turning = Pace()
    private var changing = Pace()
    private var camera: OrbitCamera?
    private var last = -1.0

    static func pause(isHeld: Bool) -> Double { isHeld ? hold : rest }

    /// Tells what the next image shows, compared to the one before.
    mutating func next(_ camera: OrbitCamera, at time: Double, isHeld: Bool = false) -> Kind {
        defer { (self.camera, last) = (camera, time) }
        guard last >= 0, time - last < Self.pause(isHeld: isHeld) else { return .still }
        return camera == self.camera ? .changing : .turning
    }

    func detail(for kind: Kind) -> ImageDetail {
        switch kind {
        case .still: .full
        case .turning: ImageDetail(pixels: [1, 0.75, 0.6][turning.step], shadowSize: turning.step > 0 ? 1024 : 2048, isFine: false)
        case .changing: ImageDetail(shadowSize: changing.step > 0 ? 1024 : 2048, isFine: false)
        }
    }

    /// Learns from an image. `delay` is the time from its beginning until it was on the screen, `duration` what the chip needed for it.
    mutating func add(delay: Double, duration: Double, of kind: Kind) {
        // In time, it is there after two images at most. A chip that cannot keep up lets them pile up.
        let isLate = delay > Self.image * 2.5, isBusy = duration > Self.image * 0.3
        switch kind {
        case .still: break
        case .turning: turning.add(isLate: isLate, isBusy: isBusy)
        case .changing: changing.add(isLate: isLate, isBusy: isBusy)
        }
    }
}
