import SwiftUI

/// A number that opens keys of its own when it is tapped.
///
/// The system has small keys as well, but it does not say when they close. The number would stay in hand then, and the next tap would bring
/// up the whole keyboard, which hides half of the app.
struct NumberField: View {
    let title: LocalizedStringResource
    /// The number as it is written while nobody types.
    let written: String
    let allowsFraction: Bool
    /// The size of the box around it. Nil for a number that stands on its own.
    let box: CGSize?
    /// Hears of everything that is typed, also of what is no number yet.
    let type: (String) -> Void
    @State private var entry: NumberEntry?

    init(_ title: LocalizedStringResource, written: String, allowsFraction: Bool = false, box: CGSize? = nil, type: @escaping (String) -> Void) {
        (self.title, self.written, self.allowsFraction, self.box, self.type) = (title, written, allowsFraction, box, type)
    }

    private var number: some View {
        Text(entry?.text ?? written)
            .monospacedDigit()
            .lineLimit(1)
            // What is marked is replaced by the first key.
            .background { if entry?.isUntouched == true { RoundedRectangle(cornerRadius: 4).fill(.tint.opacity(0.3)).padding(.horizontal, -2) } }
            .foregroundStyle(entry == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
    }

    var body: some View {
        Button { entry = NumberEntry(text: written) } label: {
            Group {
                if let box {
                    number
                        .padding(.horizontal, 10)
                        .frame(width: box.width, height: box.height, alignment: .trailing)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 10))
                } else {
                    number
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(title))
        .accessibilityValue(written)
        .popover(isPresented: Binding { entry != nil } set: { if !$0 { entry = nil } }) {
            NumberPad(allowsFraction: allowsFraction) { key in
                guard key != .done else { return entry = nil }
                entry?.type(key)
                if let entry { type(entry.text) }
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// What somebody has typed so far.
nonisolated struct NumberEntry: Equatable {
    enum Key: Hashable { case digit(Int), separator, delete, done }

    static let separator = Locale.current.decimalSeparator ?? "."
    private static let longest = 8

    private(set) var text: String
    /// The number that was there before is still complete, and the first key takes its place.
    private(set) var isUntouched = true

    init(text: String) { self.text = text }

    mutating func type(_ key: Key) {
        if isUntouched, key != .done { (text, isUntouched) = ("", false) }
        switch key {
        case .digit(let digit): if text.count < Self.longest { text = text == "0" ? "\(digit)" : text + "\(digit)" }
        case .separator: if !text.contains(Self.separator) { text += text.isEmpty ? "0" + Self.separator : Self.separator }
        case .delete: text = String(text.dropLast())
        case .done: break
        }
    }
}

/// The keys. Those of a real keyboard work as well.
private struct NumberPad: View {
    let allowsFraction: Bool
    let press: (NumberEntry.Key) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        Grid(horizontalSpacing: 7, verticalSpacing: 7) {
            ForEach(0..<3) { row in
                GridRow { ForEach(1..<4) { column in digit(row * 3 + column) } }
            }
            GridRow {
                if allowsFraction { key(.separator) { Text(NumberEntry.separator) } } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                digit(0)
                key(.delete) { Image(systemName: "delete.backward").font(.title3).accessibilityLabel("Delete") }
            }
        }
        .padding(14)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { pressed in
            guard let key = key(for: pressed) else { return .ignored }
            press(key)
            return .handled
        }
        .onAppear { isFocused = true }
    }

    private func key(for pressed: KeyPress) -> NumberEntry.Key? {
        switch pressed.key {
        case .delete, .deleteForward: .delete
        case .return, .escape: .done
        case ".", ",": allowsFraction ? .separator : nil
        default: pressed.characters.first?.wholeNumberValue.map(NumberEntry.Key.digit)
        }
    }

    private func digit(_ number: Int) -> some View { key(.digit(number)) { Text("\(number)") } }

    private func key(_ key: NumberEntry.Key, @ViewBuilder label: () -> some View) -> some View {
        Button { press(key) } label: {
            label()
                .font(.title2)
                .frame(width: 74, height: 48)
                .background(.fill.tertiary, in: .rect(cornerRadius: 13))
                .contentShape(.rect(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(key == .delete ? .enabled : .disabled)
        .contentShape(.hoverEffect, .rect(cornerRadius: 13))
        .hoverEffect(.highlight)
    }
}
