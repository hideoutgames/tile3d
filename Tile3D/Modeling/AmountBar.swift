import SwiftUI

/// The numbers of the last drag, right where its label was, or how far overlapping points were apart. They can be typed or changed step by step.
struct AmountBar: View {
    let modeling: ModelingController

    var body: some View {
        ZStack {
            if let transformation = modeling.adjustableTransformation {
                HStack(spacing: 0) {
                    ForEach(Array(transformation.amounts.enumerated()), id: \.offset) { index, amount in
                        if index > 0 { Divider().frame(height: 22).padding(.horizontal, 2) }
                        AmountField(amount: amount, waitsForKeys: index == 0 && !transformation.isApplied) { modeling.setAmount($0, at: index) }
                    }
                }
                .glassBar()
                .id("\(transformation.handle)")
                .transition(.opacity)
            } else if let merge = modeling.adjustableMerge {
                HStack(spacing: 0) {
                    Text("Distance").font(.callout).foregroundStyle(.secondary).padding(.leading, 12)
                    AmountField(amount: merge.amount, step: 0.5, waitsForKeys: false) { modeling.setMergeDistance($0) }
                }
                .glassBar()
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: modeling.showsAmounts)
    }
}

extension ModelingController {
    /// Whether the last thing that was done has numbers that can be changed.
    var showsAmounts: Bool { adjustableTransformation != nil || adjustableMerge != nil }
}

private struct AmountField: View {
    let amount: Transformation.Amount
    /// How far one tap goes.
    var step = 1.0
    /// A handle that was only tapped is waiting for a number. Digits of a real keyboard go there at once. The keyboard on
    /// the screen would hide the model, so that one only comes when someone taps the number.
    let waitsForKeys: Bool
    /// Hears of every number, and tells what has become of it, because not everything has room.
    let set: (Double) -> Double
    @State private var text = ""
    @State private var selection: TextSelection?
    /// Whether real keys began this number. The next ones go on with it instead of replacing it.
    @State private var isTypedAhead = false
    @FocusState private var focus: Focus?

    private enum Focus { case keys, text }

    private var isFocused: Bool { focus == .text }

    private var written: String { written(amount.value) }
    private func written(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
    private var typed: Double? { Double(text.replacing(",", with: ".").replacing("\u{2212}", with: "-")) }

    private var unit: String {
        switch amount.unit {
        case .pixels: "px"
        case .degrees: "°"
        case .percent: "%"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            BarButton(title: "Less", symbol: "minus") { _ = set(amount.value - step) }
            HStack(alignment: .firstTextBaseline, spacing: amount.unit == .degrees ? 0 : 3) {
                if let axis = amount.axis {
                    Text(["X", "Y", "Z"][axis])
                        .fontWeight(.semibold)
                        .foregroundStyle([Color.red, .green, .blue][axis])
                        .padding(.trailing, 3)
                }
                TextField("Amount", text: $text, selection: $selection)
                    .focused($focus, equals: .text)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: CGFloat(max(text.count, 1)) * 10 + 6)
                Text(unit).foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 4)
            .contentShape(.rect)
            .onTapGesture { focus = .text }
            BarButton(title: "More", symbol: "plus") { _ = set(amount.value + step) }
        }
        // A stack offers the same room to everything in it, and longer numbers would lose their unit.
        .fixedSize()
        .buttonRepeatBehavior(.enabled)
        .onChange(of: amount, initial: true) { if !isFocused || typed != amount.value { text = written } }
        .onChange(of: text) { if isFocused, let typed, case let result = set(typed), result != typed { text = written(result) } }
        .onChange(of: focus) {
            if isFocused {
                // What was there is replaced by the first digit.
                selection = TextSelection(range: (isTypedAhead ? text.endIndex : text.startIndex)..<text.endIndex)
            } else if !isTypedAhead {
                text = written
            }
            if isFocused { isTypedAhead = false }
        }
        .focusable(waitsForKeys)
        .focused($focus, equals: .keys)
        .focusEffectDisabled()
        .onKeyPress(characters: CharacterSet(charactersIn: "0123456789-")) { press in
            guard !isFocused else { return .ignored }
            text = isTypedAhead ? text + press.characters : press.characters
            isTypedAhead = true
            if let typed { _ = set(typed) }
            focus = .text
            return .handled
        }
        .task { if waitsForKeys { focus = .keys } }
    }
}
