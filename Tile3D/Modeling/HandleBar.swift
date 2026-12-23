import SwiftUI

/// Chooses which handles a selection has. It stands in the corner across from the compass, as a line where there is room for all of them,
/// and as a single button like those of the tools where there is not.
struct HandleBar: View {
    @Bindable var modeling: ModelingController
    let isFolded: Bool
    @Namespace private var namespace

    var body: some View {
        Group {
            if isFolded {
                Menu { HandleChoices(modeling: modeling) } label: {
                    symbol(modeling.handleMode).overlay(alignment: .bottomTrailing) {
                        CornerMark().fill(.tertiary).frame(width: 5, height: 5).padding(8)
                    }
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Handles")
                .accessibilityValue(Text(modeling.handleMode.title))
            } else {
                HStack(spacing: 2) { ForEach(TransformGizmo.Mode.allCases, id: \.self, content: button) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Handles")
            }
        }
        .buttonStyle(.plain)
        .padding(5)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func button(_ mode: TransformGizmo.Mode) -> some View {
        let isChosen = modeling.handleMode == mode
        return Button {
            withAnimation(.snappy(duration: 0.22)) { modeling.handleMode = mode }
        } label: {
            symbol(mode)
                .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .background {
                    if isChosen { Circle().fill(.primary.opacity(0.09)).matchedGeometryEffect(id: "chosen", in: namespace) }
                }
        }
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(mode.title))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func symbol(_ mode: TransformGizmo.Mode) -> some View {
        Image(systemName: mode.symbol)
            .font(.system(size: 17, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 40)
            .contentShape(.circle)
    }

    // MARK: Room

    struct Place: Equatable {
        var isFolded = false
        /// How far it moves up, to stand above the bar in the middle instead of beside it.
        var lift: CGFloat = 0
    }

    /// As high as the bar in the middle.
    nonisolated private static let line = CGSize(width: 176, height: 50), button: CGFloat = 50

    /// Where it goes in a window. Nil when there is no room for it below the tools, and it has to be in the bar.
    nonisolated static func place(in size: CGSize, tools: CGFloat, bar: ClosedRange<CGFloat>, barHeight: CGFloat) -> Place? {
        let room = bar.lowerBound - SteadyBar.spacing, height = (size.height - tools) / 2 - SteadyBar.spacing, lift = barHeight + SteadyBar.spacing
        guard size.width >= 600, height >= line.height else { return nil }
        if room >= button { return Place(isFolded: room < line.width) }
        return height >= lift + line.height ? Place(lift: lift) : nil
    }
}

/// The same choice for windows without room in the corner.
struct HandleMenu: View {
    let modeling: ModelingController

    var body: some View {
        Menu { HandleChoices(modeling: modeling) } label: { BarSymbol(symbol: modeling.handleMode.symbol, isOn: modeling.handleMode != .all) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Handles")
            .accessibilityValue(Text(modeling.handleMode.title))
    }
}

private struct HandleChoices: View {
    @Bindable var modeling: ModelingController

    var body: some View {
        Picker("Handles", selection: $modeling.handleMode) {
            ForEach(TransformGizmo.Mode.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

private extension TransformGizmo.Mode {
    var title: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .move: "Move"
        case .rotate: "Rotate"
        case .scale: "Scale"
        }
    }

    var symbol: String {
        switch self {
        case .all: "gyroscope"
        case .move: "move.3d"
        case .rotate: "rotate.3d"
        case .scale: "scale.3d"
        }
    }
}
