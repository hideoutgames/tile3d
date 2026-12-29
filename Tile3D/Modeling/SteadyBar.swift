import SwiftUI

/// A row of controls in which one stays in the middle while others come and go beside it, so that it is always where
/// people tapped it last. Without such a control, the whole row is in the middle. Small windows get several rows.
nonisolated struct SteadyBar: Layout {
    static let spacing: CGFloat = 12

    /// What stays free at the beginning, because something else stands there.
    var leading: CGFloat = 0
    /// How long the controls before the steady one ever get, so that it stands still when some of them come and go.
    var before: CGFloat = 0

    /// Which controls stand in which row, from the bottom up. The steady one is always at the bottom.
    static func rows(of widths: [CGFloat], steady: Int?, in width: CGFloat) -> [[Int]] {
        func total(_ row: [Int]) -> CGFloat { row.reduce(0) { $0 + widths[$1] } + spacing * CGFloat(max(row.count - 1, 0)) }
        let all = Array(widths.indices)
        guard total(all) > width else { return [all] }
        var rows: [[Int]] = []
        for index in steady.map({ Array($0..<widths.count) + Array(0..<$0) }) ?? all {
            if let last = rows.last, total(last + [index]) <= width { rows[rows.count - 1].append(index) } else { rows.append([index]) }
        }
        return rows.map { $0.sorted() }
    }

    /// Where the steady part begins: in the middle, or as close to it as what comes before it allows.
    static func place(of steady: CGFloat, in width: CGFloat, leading: CGFloat = 0, before: CGFloat = 0) -> CGFloat {
        max(width / 2 - steady / 2, before > 0 ? leading + before + spacing : 0)
    }

    /// Where the row begins. The steady part only gives way as far as it has to.
    static func start(of widths: [CGFloat], steady: Int?, in width: CGFloat, leading: CGFloat = 0, before: CGFloat = 0) -> CGFloat {
        let total = widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0))
        let wanted = steady.map { index in place(of: widths[index], in: width, leading: leading, before: before) - widths[..<index].reduce(0) { $0 + $1 + spacing } } ?? (width - total) / 2
        return max(min(wanted, width - total), leading)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? sizes.reduce(0) { $0 + $1.width } + Self.spacing * CGFloat(max(sizes.count - 1, 0))
        let heights = rows(subviews, sizes, in: width).map { row in row.map { sizes[$0].height }.max() ?? 0 }
        return CGSize(width: width, height: heights.reduce(0, +) + Self.spacing * CGFloat(max(heights.count - 1, 0)))
    }

    private func rows(_ subviews: Subviews, _ sizes: [CGSize], in width: CGFloat) -> [[Int]] {
        Self.rows(of: sizes.map(\.width), steady: subviews.firstIndex { $0[IsSteady.self] }, in: width - leading)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = rows(subviews, sizes, in: bounds.width)
        var bottom = bounds.maxY
        for row in rows {
            let height = row.map { sizes[$0].height }.max() ?? 0
            var x = bounds.minX + Self.start(of: row.map { sizes[$0].width }, steady: row.firstIndex { subviews[$0][IsSteady.self] }, in: bounds.width, leading: leading, before: rows.count > 1 ? 0 : before)
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: bottom - height / 2), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + Self.spacing
            }
            bottom -= height + Self.spacing
        }
    }
}

nonisolated struct IsSteady: LayoutValueKey {
    static let defaultValue = false
}

/// How far a row of controls reaches from left to right.
nonisolated struct BarReach: PreferenceKey {
    static let defaultValue: ClosedRange<CGFloat>? = nil

    static func reduce(value: inout ClosedRange<CGFloat>?, nextValue: () -> ClosedRange<CGFloat>?) {
        guard let next = nextValue() else { return }
        value = value.map { min($0.lowerBound, next.lowerBound)...max($0.upperBound, next.upperBound) } ?? next
    }
}
