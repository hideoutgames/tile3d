import SwiftUI

/// Sizes shared by everything that floats over the canvas.
enum Metrics {
    static let margin: CGFloat = 16
    static let panelWidth: CGFloat = 244
    static let panelRadius: CGFloat = 28
    static let toolSize: CGFloat = 44
}

/// One tool in a floating palette.
struct ToolItem<Value: Hashable>: Identifiable {
    var value: Value
    var title: LocalizedStringResource
    var symbol: String

    var id: Value { value }
}

/// A floating column of tools, one of which is active.
struct ToolPalette<Value: Hashable>: View {
    let items: [ToolItem<Value>]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        VStack(spacing: 4) {
            ForEach(items) { item in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = item.value }
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 19, weight: .medium))
                        .symbolVariant(selection == item.value ? .fill : .none)
                        .foregroundStyle(selection == item.value ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .frame(width: Metrics.toolSize, height: Metrics.toolSize)
                        .background {
                            if selection == item.value {
                                Circle().fill(.tint).matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(Text(item.title))
                .accessibilityAddTraits(selection == item.value ? .isSelected : [])
            }
        }
        .padding(5)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// A plain symbol button for use inside a glass bar or panel.
struct BarButton: View {
    let title: LocalizedStringResource
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { BarSymbol(symbol: symbol, isOn: isOn) }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The look of a symbol in a glass bar, also used as a menu label.
struct BarSymbol: View {
    let symbol: String
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.35)
            .frame(width: 40, height: 40)
            .contentShape(.rect(cornerRadius: 12))
    }
}

/// The content of a popover: a title, one optional action and whatever belongs below.
///
/// A navigation stack inside a document window would bring the document's own back button along.
struct PopoverPanel<Action: View, Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let action: Action
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                action.labelStyle(.iconOnly).font(.title3)
            }
            .padding(.horizontal, 20)
            .frame(height: 56)
            content
        }
    }
}

extension View {
    /// A floating panel with content, such as the tile sheet.
    func glassPanel() -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: Metrics.panelRadius))
    }

    /// A floating bar with controls.
    func glassBar() -> some View {
        padding(.horizontal, 6)
            .frame(height: 50)
            .glassEffect(.regular, in: .capsule)
    }
}
