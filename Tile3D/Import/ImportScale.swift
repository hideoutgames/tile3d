import Foundation

/// How large a model becomes, and how many pixels one unit has then.
nonisolated struct ImportScale: Equatable, Sendable {
    /// What a file says about its own size.
    struct Measure: Sendable {
        /// The longest side, in the unit of the file.
        var longest: Float
        /// How many pixels one unit has. Nil for anything that is no pixel art.
        var density: Float?
        /// The sizes that a whole model can have in this format.
        var sizes: ClosedRange<Float>
    }

    private(set) var factor: Float = 1
    private(set) var pixels = 16
    /// The density that it was made for.
    private var density: Float?

    private static let usual: [Float] = [8, 16, 18, 24, 32, 48, 64]

    /// The best one for a model on its own.
    init(_ measure: Measure) {
        // Meters, centimeters and millimeters are a power of ten apart.
        if !measure.sizes.contains(measure.longest) { factor = pow(10, -log10(max(measure.longest, 1e-9)).rounded(.down)) }
        density = measure.density
        guard let density = measure.density.map({ $0 / factor }) else { return }
        if density > 7.5, density < 64.5 {
            // The size stays exactly what it is, because a wall that is one percent shorter leaves a gap.
            let near = Self.usual.min { abs($0 / density - 1) < abs($1 / density - 1) }!
            pixels = Int((abs(near / density - 1) < 0.06 ? near : density).rounded())
        } else if density > 0.9 && density <= 7.5 || density >= 64.5 && measure.longest * factor * density <= 256 {
            // The size of the pixels says more than the unit of the file.
            factor *= density / 16
        }
    }

    /// One for all models of a kit, or their parts would not fit together: it follows the usual size, and the pixels that most of them have.
    /// Nil when there is nothing to compare.
    init?(kit measures: [Measure]) {
        guard measures.count > 1 else { return nil }
        let densities = measures.compactMap(\.density).sorted()
        func agreeing(_ density: Float) -> Int { densities.count { abs($0 / density - 1) < 0.03 } }
        let common = densities.count * 2 < measures.count ? nil : densities.max { agreeing($0) < agreeing($1) }
        let low = measures.map(\.sizes.lowerBound).min()!, high = measures.map(\.sizes.upperBound).max()!
        self.init(Measure(longest: measures.map(\.longest).sorted()[measures.count / 2], density: common, sizes: low...high))
    }

    /// Whether a model can be a part of the kit that this was made for. Something that was only chosen along with it may come from anywhere: it
    /// would be as large as a mountain, or some other tool counts in pixels.
    func fits(_ measure: Measure) -> Bool {
        func countsPixels(_ density: Float?) -> Bool { density.map { abs($0 - 1) < 0.02 } ?? false }
        return (0.005...measure.sizes.upperBound).contains(measure.longest * factor) && (!countsPixels(measure.density) || countsPixels(density))
    }
}
