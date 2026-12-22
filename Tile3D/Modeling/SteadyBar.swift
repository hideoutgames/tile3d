import SwiftUI

/// A row of controls in which one stays in the middle while others come and go beside it, so that it is always where
/// people tapped it last. Without such a control, the whole row is in the middle.
nonisolated struct SteadyBar: Layout {
    static let spacing: CGFloat = 12

    /// Where the row begins. The steady part only gives way as far as it has to.
    static func start(of widths: [CGFloat], steady: Int?, in width: CGFloat) -> CGFloat {
        let total = widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0))
        let wanted = steady.map { index in width / 2 - widths[index] / 2 - widths[..<index].reduce(0) { $0 + $1 + spacing } } ?? (width - total) / 2
        return max(min(wanted, width - total), 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let total = sizes.reduce(0) { $0 + $1.width } + Self.spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: max(proposal.replacingUnspecifiedDimensions(by: CGSize(width: total, height: 0)).width, total), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var x = bounds.minX + Self.start(of: sizes.map(\.width), steady: subviews.firstIndex { $0[IsSteady.self] }, in: bounds.width)
        for (subview, size) in zip(subviews, sizes) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + Self.spacing
        }
    }
}

nonisolated struct IsSteady: LayoutValueKey {
    static let defaultValue = false
}

/// How far a row of controls reaches to the right.
nonisolated struct BarEdge: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
