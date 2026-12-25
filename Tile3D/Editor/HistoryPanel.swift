import SwiftUI

/// All steps of the project, the oldest first. A tap goes to any of them and back again. Those that were taken back stay below, in a lighter
/// color. Where somebody went back and did something else, a small button leads from one branch to the next.
///
/// The last 44 points of the header belong to the button that closes the panel around it.
struct HistoryPanel: View {
    let editor: Editor
    /// Counts up when steps of older versions have got a name.
    @State private var namesFound = 0

    static let rowHeight: CGFloat = 38
    private static let sliderHeight: CGFloat = 46

    /// How tall the panel would like to be.
    static func height(for editor: Editor) -> CGFloat {
        // Asking for the count tells the view to look again after every step.
        _ = editor.changeCount
        let count = editor.document.history.stateCount
        return 46 + CGFloat(count) * rowHeight + (count > 1 ? sliderHeight : 8)
    }

    var body: some View {
        _ = (editor.changeCount, namesFound)
        let history = editor.document.history, states = history.states, position = history.position
        return PanelContent(title: "History") {} content: {
            VStack(spacing: 0) {
                HistoryList(editor: editor, states: states, position: position)
                if states.count > 1 { slider(position, of: states.count - 1) }
            }
        }
        // Steps of older versions have no names. The first look into them takes a moment, and after the next save they are known.
        .task(id: states.contains { $0.name == nil && $0.id > 0 }) {
            guard states.contains(where: { $0.name == nil && $0.id > 0 }) else { return }
            let found = AsyncStream<Void> { news in
                let search = Task.detached(priority: .utility) {
                    history.findNames { news.yield() }
                    news.finish()
                }
                news.onTermination = { _ in search.cancel() }
            }
            for await _ in found { namesFound += 1 }
        }
    }

    /// Goes through all steps like through a film.
    private func slider(_ position: Int, of last: Int) -> some View {
        Slider(value: Binding { Double(position) } set: { editor.go(toState: Int($0.rounded())) }, in: 0...Double(last)) { Text("Step") }
            .padding(.horizontal, 18)
            .frame(height: Self.sliderHeight)
            .accessibilityValue("\(position) of \(last)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: editor.redo()
                case .decrement: editor.undo()
                @unknown default: break
                }
            }
    }
}

private struct HistoryList: View {
    let editor: Editor
    let states: [ProjectHistory.State]
    let position: Int
    @State private var isAtTop = true
    @State private var isAtEnd = true

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(states) { state in
                        HistoryRow(state: state, isPresent: state.id == position, isAhead: state.id > position) {
                            editor.go(toState: state.id)
                        } switchBranch: {
                            editor.switchBranch(atState: state.id)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: [Bool].self) { [$0.contentOffset.y <= 1, $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 1] } action: { _, edges in
                (isAtTop, isAtEnd) = (edges[0], edges[1])
            }
            .mask {
                // Rows fade out where there is more to scroll to.
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(isAtTop ? 1 : 0), .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                }
            }
            .onAppear { scroller.scrollTo(position, anchor: .center) }
            // Only as far as it takes to see the present step. Other panels can also leave less room for it, and a new step may only get its row
            // after the number of the present one has changed.
            .onChange(of: position) { withAnimation(.snappy(duration: 0.25)) { scroller.scrollTo(position) } }
            .onScrollGeometryChange(for: [CGFloat].self) { [$0.containerSize.height, $0.contentSize.height] } action: { _, _ in scroller.scrollTo(position) }
        }
    }
}

private struct HistoryRow: View {
    let state: ProjectHistory.State
    let isPresent: Bool
    /// Whether the step has been taken back.
    let isAhead: Bool
    let go: () -> Void
    let switchBranch: () -> Void

    private var title: LocalizedStringResource { state.id == 0 ? "Beginning" : state.name?.title ?? "Step" }
    private var symbol: String { state.id == 0 ? "flag" : state.name?.symbol ?? "circle.dotted" }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: go) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isPresent ? AnyShapeStyle(.tint) : isAhead ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.secondary))
                        .frame(width: 24)
                    Text(title)
                        .font(.callout)
                        .fontWeight(isPresent ? .semibold : .regular)
                        .foregroundStyle(isAhead ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 12)
                .frame(height: HistoryPanel.rowHeight)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPresent ? .isSelected : [])
            if state.branchCount > 0 { branchButton }
        }
        .background {
            RoundedRectangle(cornerRadius: 13)
                .fill(isPresent ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear))
                .padding(.vertical, 1)
        }
        .padding(.horizontal, 6)
    }

    /// Shows how many ways lead on from here, like the button of linked copies in the scene.
    private var branchButton: some View {
        Button(action: switchBranch) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.trianglehead.branch").font(.system(size: 10, weight: .bold))
                Text(state.branchCount + 1, format: .number).font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(.tint.opacity(0.16), in: .capsule)
            .padding(.horizontal, 6)
            .frame(height: HistoryPanel.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Next Branch")
        .accessibilityValue(Text(state.branchCount + 1, format: .number))
    }
}
