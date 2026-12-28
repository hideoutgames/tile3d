import SwiftUI

/// A slider tells its very last value only after it has said that the finger is gone. Whoever makes one step out of the whole way needs to hear it
/// the other way around.
func wholePull(_ isEditing: Bool, _ editing: @escaping (Bool) -> Void) { if isEditing { editing(true) } else { Task { editing(false) } } }

/// A number that can be dragged or typed.
struct AmountSlider: View {
    let title: LocalizedStringResource
    @Binding var value: Int
    let range: ClosedRange<Int>
    /// Numbers that are typed can go beyond the end of the slider. Nil when they can not.
    var most: Int?
    /// How wide the title is, so that several of them line up.
    var titleWidth: CGFloat = 82
    /// Hears when a finger takes the slider and lets it go again, and when the keys open and close. Everything in between can be one step.
    var editing: ((Bool) -> Void)?

    var body: some View {
        let limit = most ?? range.upperBound, shown = min(value, limit)
        HStack(spacing: 12) {
            Text(title).frame(width: titleWidth, alignment: .leading)
            Slider(value: Binding { Double(min(shown, range.upperBound)) } set: { value = Int($0.rounded()) }, in: Double(range.lowerBound)...Double(range.upperBound)) { Text(title) } onEditingChanged: { wholePull($0) { editing?($0) } }
                .sensoryFeedback(.selection, trigger: shown)
            NumberField(title, written: String(shown), box: CGSize(width: 54, height: 34), typing: editing) { if let typed = Int($0) { value = min(max(typed, range.lowerBound), limit) } }
        }
    }
}
