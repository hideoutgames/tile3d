import SwiftUI

/// Chooses which handles a selection has, and opens the numbers behind them. It stands in the corner across from the compass and always shows all
/// of its buttons. The bar in the middle makes room for it.
struct HandleBar: View {
    @Bindable var modeling: ModelingController
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            // A single point can only be moved, and so can an origin.
            ForEach(TransformGizmo.Mode.allCases, id: \.self, content: button)
                .disabled(!modeling.canChooseHandles)
                .opacity(modeling.canChooseHandles ? 1 : 0.35)
            NumbersButton(modeling: modeling)
        }
        .buttonStyle(.plain)
        .padding(5)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Handles")
    }

    private func button(_ mode: TransformGizmo.Mode) -> some View {
        let isChosen = modeling.handleMode == mode && !modeling.showsWays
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

    nonisolated struct Place: Equatable {
        /// How far it moves up, to stand above the bar in the middle instead of beside it.
        var lift: CGFloat = 0
    }

    /// As high as the bar in the middle.
    nonisolated private static let size = CGSize(width: 210, height: 50)
    /// How much of the window it takes from the bar beside it.
    nonisolated static let room = size.width + SteadyBar.spacing

    /// Where it goes in a window. It stands above the bar in the middle where even the shortest one does not fit beside it. Nil when there is no
    /// room for it below the tools, and it has to be in the bar.
    nonisolated static func place(in size: CGSize, tools: CGFloat, barHeight: CGFloat) -> Place? {
        let height = (size.height - tools) / 2 - SteadyBar.spacing, lift = barHeight + SteadyBar.spacing
        guard size.width >= 600, height >= Self.size.height else { return nil }
        if size.width - room >= BarRoom.least { return Place() }
        return height >= lift + Self.size.height ? Place(lift: lift) : nil
    }
}

/// The same for windows without room in the corner.
struct HandleMenu: View {
    @Bindable var modeling: ModelingController

    var body: some View {
        Menu {
            Picker("Handles", selection: $modeling.handleMode) {
                ForEach(TransformGizmo.Mode.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(!modeling.canChooseHandles)
            Button { modeling.showNumbers() } label: { Label { Text(NumbersButton.title) } icon: { Image(systemName: NumbersButton.symbol) } }
        } label: {
            BarSymbol(symbol: modeling.handleMode.symbol, isOn: modeling.handleMode != .all)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Handles")
        .accessibilityValue(Text(modeling.handleMode.title))
        .showsNumbers(of: modeling)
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
