import SwiftUI

/// Opens the numbers of the selection.
struct NumbersButton: View {
    let modeling: ModelingController

    static let title: LocalizedStringResource = "Location, Rotation, Scale", symbol = "textformat.123"

    var body: some View {
        BarButton(title: Self.title, symbol: Self.symbol) { modeling.showsNumbers = true }.showsNumbers(of: modeling)
    }
}

extension View {
    /// Opens the panel with the numbers here when somebody asks for it. There is only one such place at a time.
    func showsNumbers(of modeling: ModelingController, isHere: Bool = true) -> some View {
        popover(isPresented: Binding { isHere && modeling.showsNumbers && modeling.numbers != nil } set: { if isHere { modeling.showsNumbers = $0 } }) {
            NumbersPanel(modeling: modeling).presentationCompactAdaptation(.popover)
        }
    }
}

/// Where the selection is, how far it is turned and how large it is. One number is always in hand, and the keys below change it, so going on to
/// the next one takes a single tap.
struct NumbersPanel: View {
    typealias Field = SelectionNumbers.Field

    let modeling: ModelingController
    @Bindable private var settings = CanvasSettings.shared
    @State private var field: Field
    @State private var entry: NumberEntry
    @Environment(\.dismiss) private var dismiss

    init(modeling: ModelingController) {
        self.modeling = modeling
        // It begins with what the handles are for.
        let row: SelectionNumbers.Row = switch modeling.handleMode {
        case .rotate: .rotation
        case .scale: .scale
        case .all, .move: .location
        }
        let field = Field(row: modeling.canType(row) ? row : .location, axis: 0)
        _field = State(initialValue: field)
        _entry = State(initialValue: NumberEntry(text: Self.written(field, modeling)))
    }

    private static func written(_ field: Field, _ modeling: ModelingController) -> String { Fraction.write(modeling.number(field) ?? 0) }

    var body: some View {
        VStack(spacing: 16) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(0..<3) { axis in
                        Text(Self.axes[axis].name).font(.footnote.weight(.semibold)).foregroundStyle(Self.axes[axis].color).accessibilityHidden(true)
                    }
                }
                ForEach(SelectionNumbers.Row.allCases, id: \.self) { row in
                    let isOff = !modeling.canType(row)
                    GridRow {
                        title(row)
                        ForEach(0..<3) { number(Field(row: row, axis: $0)) }
                    }
                    .disabled(isOff)
                    .opacity(isOff ? 0.35 : 1)
                }
            }
            NumberPad(allowsFraction: true, allowsMinus: field.row != .scale, keepsMinus: true, press: press)
        }
        .padding(16)
        .frame(width: 356)
        .onKeyPress(.tab, phases: .down) { pressed in
            choose(next(isBack: pressed.modifiers.contains(.shift)))
            return .handled
        }
        .onAppear { modeling.beginNumber() }
        .onDisappear {
            modeling.typedNumbers = nil
            modeling.showsNumbers = false
        }
    }

    private static let axes: [(name: String, color: Color)] = [("X", .red), ("Y", .green), ("Z", .blue)]

    @ViewBuilder private func title(_ row: SelectionNumbers.Row) -> some View {
        HStack(spacing: 0) {
            Text(row.title).font(.callout).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            if row == .scale { linkButton }
        }
        .frame(width: 68)
    }

    /// Whether the other sides follow when one of them gets larger or smaller.
    private var linkButton: some View {
        Toggle("Keep Proportions", systemImage: "link", isOn: $settings.linksScale)
            .labelStyle(.iconOnly)
            .toggleStyle(LinkStyle())
            .sensoryFeedback(.selection, trigger: settings.linksScale)
    }

    private func number(_ field: Field) -> some View {
        let isChosen = field == self.field, written = Self.written(field, modeling)
        return Button { choose(field) } label: {
            HStack(alignment: .firstTextBaseline, spacing: field.row == .rotation ? 0 : 2) {
                EnteredNumber(written: written, entry: isChosen ? entry : nil)
                Text(field.row.unit).foregroundStyle(.secondary)
            }
            .font(.callout)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(isChosen ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 11))
            .overlay { if isChosen { RoundedRectangle(cornerRadius: 11).strokeBorder(.tint, lineWidth: 1.5) } }
            .contentShape(.rect(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 11))
        .hoverEffect(.highlight)
        .accessibilityLabel("\(Text(field.row.title)) \(Self.axes[field.axis].name)")
        .accessibilityValue("\(written) \(field.row.unit)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: Typing

    /// What is typed next is a step of its own.
    private func choose(_ next: Field) {
        modeling.beginNumber()
        field = next
        entry = NumberEntry(text: Self.written(next, modeling))
    }

    private func press(_ key: NumberEntry.Key) {
        guard key != .done else { return dismiss() }
        entry.type(key)
        if let value = Fraction.read(entry.text) { modeling.setNumber(value, field) }
    }

    /// The next number that can be typed. After the last one it begins again.
    private func next(isBack: Bool) -> Field {
        let fields = SelectionNumbers.Row.allCases.filter(modeling.canType).flatMap { row in (0..<3).map { Field(row: row, axis: $0) } }
        guard let index = fields.firstIndex(of: field) else { return field }
        return fields[(index + (isBack ? fields.count - 1 : 1)) % fields.count]
    }
}

/// A small symbol that lights up.
private struct LinkStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() } } label: {
            configuration.label
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 28, height: 28)
                .background(isOn ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear), in: .circle)
                .frame(width: 30, height: 38)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

private extension SelectionNumbers.Row {
    var title: LocalizedStringResource {
        switch self {
        case .location: "Location"
        case .rotation: "Rotation"
        case .scale: "Scale"
        }
    }

    var unit: String {
        switch self {
        case .location: "px"
        case .rotation: "°"
        case .scale: "%"
        }
    }
}
