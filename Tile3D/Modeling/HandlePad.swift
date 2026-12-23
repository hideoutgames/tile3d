import SwiftUI

/// Chooses which handles a selection has. It sits in the corner across from the compass.
struct HandlePad: View {
    @Bindable var modeling: ModelingController
    /// Its width and its height.
    nonisolated static let size: CGFloat = 102
    @Namespace private var namespace

    var body: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            GridRow {
                button(.all)
                button(.move)
            }
            GridRow {
                button(.rotate)
                button(.scale)
            }
        }
        .padding(5)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 27))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Handles")
    }

    private func button(_ mode: TransformGizmo.Mode) -> some View {
        let isChosen = modeling.handleMode == mode
        return Button {
            withAnimation(.snappy(duration: 0.22)) { modeling.handleMode = mode }
        } label: {
            Image(systemName: mode.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(width: 45, height: 45)
                .background {
                    if isChosen { RoundedRectangle(cornerRadius: 22).fill(.primary.opacity(0.09)).matchedGeometryEffect(id: "chosen", in: namespace) }
                }
                .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(mode.title))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// How far it has to move up in a window, or nil when there is no room for it below the tools.
    nonisolated static func lift(in size: CGSize, tools: CGFloat, bar: ClosedRange<CGFloat>, barHeight: CGFloat) -> CGFloat? {
        let lift = bar.lowerBound < Self.size + SteadyBar.spacing ? barHeight + SteadyBar.spacing : 0
        return size.width >= 600 && (size.height - tools) / 2 >= lift + Self.size + SteadyBar.spacing ? lift : nil
    }
}

/// The same choice for windows without room in the corner.
struct HandleMenu: View {
    @Bindable var modeling: ModelingController

    var body: some View {
        Menu {
            Picker("Handles", selection: $modeling.handleMode) {
                ForEach(TransformGizmo.Mode.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
        } label: {
            BarSymbol(symbol: modeling.handleMode.symbol, isOn: modeling.handleMode != .all)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Handles")
        .accessibilityValue(Text(modeling.handleMode.title))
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
