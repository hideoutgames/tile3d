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
    /// A handle that was only tapped is waiting for a number. Digits of a real keyboard go there at once.
    let waitsForKeys: Bool
    /// Hears of every number, and tells what has become of it, because not everything has room.
    let set: (Double) -> Double
    @State private var entry: NumberEntry?
    @FocusState private var isWaiting: Bool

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
            NumberField("Amount", written: Fraction.write(amount.value), allowsFraction: true, allowsMinus: true, entry: $entry, type: type) { number in
                HStack(alignment: .firstTextBaseline, spacing: amount.unit == .degrees ? 0 : 3) {
                    if let axis = amount.axis {
                        Text(["X", "Y", "Z"][axis])
                            .fontWeight(.semibold)
                            .foregroundStyle([Color.red, .green, .blue][axis])
                            .padding(.trailing, 3)
                    }
                    number
                    Text(unit).foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 7)
                .frame(minWidth: 44, minHeight: 40)
            }
            BarButton(title: "More", symbol: "plus") { _ = set(amount.value + step) }
        }
        // A stack offers the same room to everything in it, and longer numbers would lose their unit.
        .fixedSize()
        .buttonRepeatBehavior(.enabled)
        .focusable(waitsForKeys)
        .focused($isWaiting)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { pressed in
            // The keys on the screen need a moment to open. Until then, everything but a number belongs to the rest of the app.
            guard let key = NumberEntry.Key(pressed), key != .done, entry != nil || key.beginsNumber else { return .ignored }
            var next = entry ?? NumberEntry(text: Fraction.write(amount.value))
            next.type(key)
            entry = next
            type(next.text)
            return .handled
        }
        .task { if waitsForKeys { isWaiting = true } }
    }

    private func type(_ text: String) { if let typed = Fraction.read(text) { _ = set(typed) } }
}
