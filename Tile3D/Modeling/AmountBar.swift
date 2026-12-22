import GameController
import SwiftUI

/// The numbers of the last drag, right where its label was. They can be typed or changed step by step.
struct AmountBar: View {
    let modeling: ModelingController

    var body: some View {
        ZStack {
            if let transformation = modeling.adjustableTransformation {
                HStack(spacing: 0) {
                    ForEach(Array(transformation.amounts.enumerated()), id: \.offset) { index, amount in
                        if index > 0 { Divider().frame(height: 22).padding(.horizontal, 2) }
                        // A handle that was only tapped is waiting for a number. Real keys go there at once, but the
                        // keyboard on the screen would hide the model, so it waits until someone taps the number.
                        AmountField(amount: amount, startsTyping: index == 0 && !transformation.isApplied && GCKeyboard.coalesced != nil) {
                            modeling.setAmount($0, at: index)
                        }
                    }
                }
                .glassBar()
                .id("\(transformation.handle)")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: modeling.adjustableTransformation == nil)
    }
}

private struct AmountField: View {
    let amount: Transformation.Amount
    let startsTyping: Bool
    let set: (Double) -> Void
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    private var written: String { amount.value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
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
            BarButton(title: "Less", symbol: "minus") { set(amount.value - 1) }
            HStack(alignment: .firstTextBaseline, spacing: amount.unit == .degrees ? 0 : 3) {
                if let axis = amount.axis {
                    Text(["X", "Y", "Z"][axis])
                        .fontWeight(.semibold)
                        .foregroundStyle([Color.red, .green, .blue][axis])
                        .padding(.trailing, 3)
                }
                TextField("Amount", text: $text, selection: $selection)
                    .focused($isFocused)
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
            .onTapGesture { isFocused = true }
            BarButton(title: "More", symbol: "plus") { set(amount.value + 1) }
        }
        .buttonRepeatBehavior(.enabled)
        .onChange(of: amount, initial: true) { if !isFocused || typed != amount.value { text = written } }
        .onChange(of: text) { if isFocused, let typed { set(typed) } }
        .onChange(of: isFocused) {
            // What was there is replaced by the first digit.
            if isFocused { selection = TextSelection(range: text.startIndex..<text.endIndex) } else { text = written }
        }
        .task { if startsTyping { isFocused = true } }
    }
}
