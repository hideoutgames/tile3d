import SwiftUI

/// A number that opens keys of its own when it is tapped.
///
/// The system has small keys as well, but it does not say when they close. The number would stay in hand then, and the next tap would bring
/// up the whole keyboard, which hides half of the app.
struct NumberField<Label: View>: View {
    let title: LocalizedStringResource
    /// The number as it is written while nobody types.
    let written: String
    let allowsFraction: Bool
    let allowsMinus: Bool
    /// What the button looks like, with the number in it.
    let label: (EnteredNumber) -> Label
    /// Hears when the keys open and close. Everything in between can be one step.
    let typing: ((Bool) -> Void)?
    /// Hears of everything that is typed, also of what is no number yet.
    let type: (String) -> Void
    @State private var own: NumberEntry?
    /// Set when somebody else can begin a number as well, such as a bar that waits for a real keyboard.
    private let shared: Binding<NumberEntry?>?

    init(
        _ title: LocalizedStringResource, written: String, allowsFraction: Bool = false, allowsMinus: Bool = false, entry: Binding<NumberEntry?>? = nil,
        typing: ((Bool) -> Void)? = nil, type: @escaping (String) -> Void, @ViewBuilder label: @escaping (EnteredNumber) -> Label
    ) {
        (self.title, self.written, self.allowsFraction, self.allowsMinus, shared, self.typing, self.type, self.label) = (title, written, allowsFraction, allowsMinus, entry, typing, type, label)
    }

    private var entry: NumberEntry? {
        get { shared?.wrappedValue ?? own }
        nonmutating set { if let shared { shared.wrappedValue = newValue } else { own = newValue } }
    }

    var body: some View {
        Button { entry = NumberEntry(text: written) } label: {
            label(EnteredNumber(written: written, entry: entry)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(title))
        .accessibilityValue(written)
        .popover(isPresented: Binding { entry != nil } set: { if !$0 { entry = nil } }) {
            NumberPad(allowsFraction: allowsFraction, allowsMinus: allowsMinus) { key in
                guard key != .done else { return entry = nil }
                entry?.type(key)
                if let entry { type(entry.text) }
            }
            .padding(14)
            .frame(width: 264)
            .presentationCompactAdaptation(.popover)
        }
        .onChange(of: entry == nil) { _, isClosed in typing?(!isClosed) }
        .onDisappear { if entry != nil { typing?(false) } }
    }
}

/// What most numbers look like: a box, or nothing around them at all.
struct NumberBox: View {
    let number: EnteredNumber
    /// Nil for a number that stands on its own.
    let size: CGSize?

    var body: some View {
        if let size {
            number
                .padding(.horizontal, 10)
                .frame(width: size.width, height: size.height, alignment: .trailing)
                .background(.fill.tertiary, in: .rect(cornerRadius: 10))
        } else {
            number
        }
    }
}

extension NumberField<NumberBox> {
    init(
        _ title: LocalizedStringResource, written: String, allowsFraction: Bool = false, allowsMinus: Bool = false, box: CGSize? = nil, typing: ((Bool) -> Void)? = nil,
        type: @escaping (String) -> Void
    ) {
        self.init(title, written: written, allowsFraction: allowsFraction, allowsMinus: allowsMinus, typing: typing, type: type) { NumberBox(number: $0, size: box) }
    }
}

/// A number as it is written, or as far as somebody has typed it.
struct EnteredNumber: View {
    let written: String
    let entry: NumberEntry?

    var body: some View {
        Text(entry?.text ?? written)
            .monospacedDigit()
            .lineLimit(1)
            // What is marked is replaced by the first key.
            .background { if entry?.isUntouched == true { RoundedRectangle(cornerRadius: 4).fill(.tint.opacity(0.3)).padding(.horizontal, -2) } }
            .foregroundStyle(entry == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
    }
}

/// What somebody has typed so far.
nonisolated struct NumberEntry: Equatable {
    enum Key: Hashable {
        case digit(Int), separator, sign, delete, done

        /// Whether a number can begin with it.
        var beginsNumber: Bool { self != .delete && self != .done }
    }

    static let separator = Locale.current.decimalSeparator ?? "."
    private static let longest = 8

    private(set) var text: String
    /// The number that was there before is still complete, and the first key takes its place.
    private(set) var isUntouched = true
    private var isSigned = false

    init(text: String) { self.text = text }

    mutating func type(_ key: Key) {
        if key == .sign {
            // A word stood there, because there is no number yet.
            if isUntouched, Fraction.read(text) == nil { (text, isUntouched) = ("-", false); return }
            // The number that was there stays marked, and whatever takes its place is below zero as well.
            text = text.hasPrefix("-") ? String(text.dropFirst()) : "-" + text
            isSigned = text.hasPrefix("-")
            return
        }
        if isUntouched, key != .done { (text, isUntouched) = (isSigned && key != .delete ? "-" : "", false) }
        switch key {
        case .digit(let digit): if text.count < Self.longest { text = text == "0" || text == "-0" ? "\(text.dropLast())\(digit)" : text + "\(digit)" }
        case .separator: if !text.contains(Self.separator) { text += text.isEmpty || text == "-" ? "0" + Self.separator : Self.separator }
        case .delete: text = String(text.dropLast())
        case .sign, .done: break
        }
    }
}

extension NumberEntry.Key {
    /// The same on a real keyboard.
    init?(_ pressed: KeyPress) {
        switch pressed.key {
        case .delete, .deleteForward: self = .delete
        case .return, .escape: self = .done
        case ".", ",": self = .separator
        case "-": self = .sign
        default:
            guard let digit = pressed.characters.first?.wholeNumberValue else { return nil }
            self = .digit(digit)
        }
    }
}

/// Whether there are keys for a number on screen. Those of a real keyboard belong to it then, and Delete takes away a digit and not the model.
@Observable
final class NumberKeys {
    static let shared = NumberKeys()

    private var count = 0
    var areOpen: Bool { count > 0 }

    fileprivate func opened() { count += 1 }
    fileprivate func closed() { count = max(count - 1, 0) }
}

/// The keys. Those of a real keyboard work as well.
struct NumberPad: View {
    let allowsFraction: Bool
    let allowsMinus: Bool
    /// Keeps the place of the key for numbers below zero while it is of no use, so that nothing else moves.
    var keepsMinus = false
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
            if allowsMinus || keepsMinus {
                GridRow { key(.sign) { Image(systemName: "plus.forwardslash.minus").font(.title3).accessibilityLabel("Above or Below Zero") }.gridCellColumns(3) }
                    .disabled(!allowsMinus)
                    .opacity(allowsMinus ? 1 : 0.35)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { pressed in
            guard let key = NumberEntry.Key(pressed), key != .separator || allowsFraction, key != .sign || allowsMinus else { return .ignored }
            press(key)
            return .handled
        }
        .onAppear {
            isFocused = true
            NumberKeys.shared.opened()
        }
        .onDisappear { NumberKeys.shared.closed() }
    }

    private func digit(_ number: Int) -> some View { key(.digit(number)) { Text("\(number)") } }

    private func key(_ key: NumberEntry.Key, @ViewBuilder label: () -> some View) -> some View {
        Button { press(key) } label: {
            label()
                .font(.title2)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(.fill.tertiary, in: .rect(cornerRadius: 13))
                .contentShape(.rect(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(key == .delete ? .enabled : .disabled)
        .contentShape(.hoverEffect, .rect(cornerRadius: 13))
        .hoverEffect(.highlight)
    }
}
