import SwiftUI

/// Sizes shared by everything that floats over the canvas.
enum Metrics {
    static let margin: CGFloat = 16
    static let panelWidth: CGFloat = 272
    static let panelRadius: CGFloat = 28
    static let toolSize: CGFloat = 44

    /// How wide a palette of tools is, and how tall it is with some of them.
    static let paletteWidth = toolSize + 10
    static func paletteHeight(_ tools: Int) -> CGFloat { CGFloat(tools) * (toolSize + 4) + 6 }
}

/// One tool in a floating palette.
struct ToolItem<Value: Hashable>: Identifiable {
    var value: Value
    var title: LocalizedStringResource
    var symbol: String

    var id: Value { value }
}

/// A floating column of tools, one of which is active.
///
/// Related tools share one place. Tapping it brings back the one used last, and tapping it again or holding it shows the others.
struct ToolPalette<Value: Hashable>: View {
    let groups: [[ToolItem<Value>]]
    @Binding var selection: Value
    /// The tools that were used last, newest first. The first one of each group stands for the group.
    @Binding var latest: [Value]
    @Namespace private var namespace

    init(groups: [[ToolItem<Value>]], selection: Binding<Value>, latest: Binding<[Value]>) {
        self.groups = groups
        (_selection, _latest) = (selection, latest)
    }

    /// Without groups there is nothing to remember.
    init(items: [ToolItem<Value>], selection: Binding<Value>) {
        self.init(groups: items.map { [$0] }, selection: selection, latest: .constant([]))
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(groups, id: \.first?.value) { group in
                if let first = group.first {
                    ToolButton(group: group, item: shown(in: group) ?? first, selection: $selection, namespace: namespace)
                }
            }
        }
        .padding(5)
        .glassEffect(.regular.interactive(), in: .capsule)
        .coversCanvas()
        .preference(key: QuickTools.self, value: QuickTools.Value(tools: groups.compactMap { group in
            (shown(in: group) ?? group.first).map { item in
                QuickTool(id: item.value, title: item.title, symbol: item.symbol, isSelected: item.value == selection) { selection = item.value }
            }
        }))
        .onChange(of: selection, initial: true) {
            guard latest.first != selection, groups.contains(where: { $0.count > 1 && $0.contains { $0.value == selection } }) else { return }
            latest = [selection] + latest.filter { $0 != selection }
        }
    }

    private func shown(in group: [ToolItem<Value>]) -> ToolItem<Value>? {
        group.first { $0.value == selection } ?? latest.lazy.compactMap { tool in group.first { $0.value == tool } }.first
    }
}

private struct ToolButton<Value: Hashable>: View {
    let group: [ToolItem<Value>]
    let item: ToolItem<Value>
    @Binding var selection: Value
    let namespace: Namespace.ID

    private var isSelected: Bool { selection == item.value }

    var body: some View {
        Group {
            if group.count == 1 {
                Button(action: select) { symbol }
            } else if isSelected {
                Menu { variants } label: { symbol }
            } else {
                Menu { variants } label: { symbol } primaryAction: { select() }
            }
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var variants: some View {
        Picker("Tool", selection: Binding { selection } set: { value in withAnimation(.snappy(duration: 0.22)) { selection = value } }) {
            ForEach(group) { item in
                Label { Text(item.title) } icon: { Image(systemName: item.symbol) }.tag(item.value)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    private var symbol: some View {
        Image(systemName: item.symbol)
            .font(.system(size: 19, weight: .medium))
            .symbolVariant(isSelected ? .fill : .none)
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: Metrics.toolSize, height: Metrics.toolSize)
            .overlay(alignment: .bottomTrailing) {
                if group.count > 1 {
                    // A small corner, as a sign that there is more.
                    CornerMark()
                        .fill(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
                        .frame(width: 5, height: 5)
                        .padding(9)
                }
            }
            .background {
                if isSelected { Circle().fill(.tint).matchedGeometryEffect(id: "selection", in: namespace) }
            }
            .contentShape(.circle)
    }

    private func select() { withAnimation(.snappy(duration: 0.22)) { selection = item.value } }
}

/// The sign that a button has others behind it.
nonisolated struct CornerMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
    }
}

/// The panel at the top trailing corner. It folds away to a small swatch, in every mode at once.
///
/// The first 46 points of the content are its header. Keep the trailing end of it free for the button that folds it.
struct FoldingPanel<Content: View, Swatch: View>: View {
    let title: LocalizedStringResource
    var width = Metrics.panelWidth
    @ViewBuilder let content: Content
    @ViewBuilder let swatch: Swatch
    private let settings = CanvasSettings.shared
    @Namespace private var namespace

    init(_ title: LocalizedStringResource, width: CGFloat = Metrics.panelWidth,
         @ViewBuilder content: () -> Content, @ViewBuilder swatch: () -> Swatch) {
        self.title = title
        self.width = width
        self.content = content()
        self.swatch = swatch()
    }

    var body: some View {
        GlassEffectContainer {
            if settings.foldsPanels {
                Button { fold(false) } label: {
                    swatch
                        .frame(width: 38, height: 38)
                        .clipShape(.rect(cornerRadius: 12))
                        .padding(7)
                        .contentShape(.rect(cornerRadius: 19))
                }
                .buttonStyle(.plain)
                .hoverEffect(.lift)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 19))
                .coversCanvas()
                .glassEffectID("panel", in: namespace)
                .accessibilityLabel(Text(title))
                .accessibilityHint("Shows the panel")
            } else {
                VStack(spacing: 0) { content }
                    .frame(width: width)
                    .overlay(alignment: .topTrailing) {
                        Button { fold(true) } label: {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 46)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 4)
                        .accessibilityLabel("Fold Panel")
                    }
                    .glassPanel()
                    .glassEffectID("panel", in: namespace)
            }
        }
        .background {
            GeometryReader { Color.clear.preference(key: ModePanelFrame.self, value: $0.frame(in: .global)) }
        }
    }

    private func fold(_ folds: Bool) { withAnimation(.snappy(duration: 0.3)) { settings.foldsPanels = folds } }
}

/// As tall as its content wants to be, but never taller than the room there is. A scroll view in it only scrolls when it has to.
struct FittingHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let wanted = CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
        return CGSize(width: wanted.width, height: min(wanted.height, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// A choice between a few things, drawn as one piece of glass.
///
/// A segmented control has a container of its own, which looks doubled inside glass.
struct GlassPicker<Value: Hashable>: View {
    let title: LocalizedStringResource
    let items: [ToolItem<Value>]
    @Binding var selection: Value
    /// Shows the symbols instead of the titles.
    var usesSymbols = false
    var height: CGFloat = 50
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = item.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = item.value }
                } label: {
                    label(item)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .padding(.horizontal, usesSymbols ? 12 : 15)
                        .frame(height: height - 10)
                        .background {
                            if isSelected { Capsule().fill(.primary.opacity(0.09)).matchedGeometryEffect(id: "selection", in: namespace) }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(Text(item.title))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(5)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder private func label(_ item: ToolItem<Value>) -> some View {
        if usesSymbols {
            Image(systemName: item.symbol).font(.system(size: 17, weight: .medium))
        } else {
            Text(item.title).font(.callout.weight(.medium)).lineLimit(1).fixedSize()
        }
    }
}

/// A switch in a glass bar: a tinted symbol on the same soft background as the choice in a `GlassPicker`.
struct BarToggleStyle: ToggleStyle {
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button {
            withAnimation(.snappy(duration: 0.22)) { configuration.isOn.toggle() }
        } label: {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .medium))
                .symbolVariant(isOn ? .fill : .none)
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                // The whole height of the bar reacts to a finger.
                .frame(width: 46, height: height)
                .background { Capsule().fill(.primary.opacity(isOn ? 0.09 : 0)).padding(.vertical, 5) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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

/// A switch in a glass bar with a word next to its symbol, for what a symbol alone does not explain.
struct WordSwitch: View {
    let title: LocalizedStringResource
    let symbol: String
    let isOn: Bool
    var hidesWord = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).symbolVariant(isOn ? .fill : .none)
                if !hidesWord { Text(title) }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background { Capsule().fill(.primary.opacity(isOn ? 0.09 : 0)) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A color that opens the picker of the system.
struct ColorWell: View {
    let title: LocalizedStringKey
    @Binding var color: RGBA

    init(_ title: LocalizedStringKey, color: Binding<RGBA>) {
        self.title = title
        _color = color
    }

    var body: some View {
        ColorPicker(title, selection: Binding { color.cgColor } set: { color = RGBA($0) }, supportsOpacity: false).labelsHidden()
    }
}

/// A large switch with a symbol, like the ones in Control Center.
struct SwitchTile: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(.snappy(duration: 0.2)) { isOn.toggle() } } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .symbolVariant(isOn ? .fill : .none)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(isOn ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .rect(cornerRadius: 16))
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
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
            .symbolVariant(isOn ? .fill : .none)
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.35)
            .frame(width: 40, height: 40)
            .contentShape(.rect(cornerRadius: 12))
    }
}

/// The content of a side panel: a title, one optional action and whatever belongs below. The end of the header stays free for closing.
struct PanelContent<Action: View, Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let action: Action
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                action.labelStyle(.iconOnly).font(.body.weight(.medium))
            }
            .padding(.leading, 18)
            .padding(.trailing, 58)
            .frame(height: 46)
            content
        }
    }
}

extension View {
    /// A floating panel with content, such as the tile sheet.
    func glassPanel() -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: Metrics.panelRadius)).coversCanvas()
    }

    /// A floating bar with controls.
    func glassBar() -> some View {
        padding(.horizontal, 6)
            .frame(height: 50)
            .glassEffect(.regular, in: .capsule)
            .coversCanvas(isBar: true)
    }
}
