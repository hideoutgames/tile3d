import SwiftUI

/// Shows a short note over the canvas, wherever in the editor something happens.
struct Explanation: Equatable {
    weak var editor: Editor?

    func callAsFunction(_ reason: LocalizedStringResource) { editor?.notice = Editor.Notice(text: reason, symbol: "info.circle", seconds: 2) }

    static func == (a: Explanation, b: Explanation) -> Bool { a.editor === b.editor }
}

extension EnvironmentValues {
    @Entry var explain = Explanation()
}

extension View {
    /// Greys out something for as long as there is a reason for it. A tap does nothing then but tell that reason, so nobody has to guess what is
    /// missing. Where that is plain to see, such as at the end of a scale, `disabled` is enough.
    func needs(_ reason: LocalizedStringResource?) -> some View { modifier(Needs(reason: reason)) }
}

extension LocalizedStringResource {
    static var objectIsEmpty: Self { "This object is empty" }
}

extension ModelLayer {
    /// Why tools cannot change its tiles. Nil when they can.
    var editNeeds: LocalizedStringResource? {
        isEditable ? nil : isMade ? "Not available for levels" : isVisible ? "This layer is locked" : "This layer is hidden"
    }
}

extension SceneObject {
    /// Why tools cannot change any of its tiles. Nil when they can.
    var editNeeds: LocalizedStringResource? {
        let layers = layers.filter { !$0.mesh.isEmpty }
        if isEmpty { return .objectIsEmpty }
        if layers.contains(where: \.isEditable) { return nil }
        if layers.allSatisfy(\.isMade) { return "Not available for levels" }
        return layers.contains { $0.isVisible } ? "This object is locked" : "This object is hidden"
    }
}

private struct Needs: ViewModifier {
    let reason: LocalizedStringResource?
    @Environment(\.explain) private var explain

    func body(content: Content) -> some View {
        content
            .disabled(reason != nil)
            .accessibilityHint(reason.map { Text($0) } ?? Text(verbatim: ""))
            .overlay {
                if let reason { Color.clear.contentShape(.rect).onTapGesture { explain(reason) }.accessibilityHidden(true) }
            }
    }
}

/// Something in a menu. When it cannot be used it takes no taps, so the reason stands below its name.
struct MenuItem: View {
    let title: LocalizedStringResource
    let symbol: String
    var needs: LocalizedStringResource?
    let action: () -> Void

    var body: some View {
        Button(action: action) { MenuItemLabel(title: title, symbol: symbol, needs: needs) }.disabled(needs != nil)
    }
}

struct MenuItemLabel: View {
    let title: LocalizedStringResource
    let symbol: String
    let needs: LocalizedStringResource?

    var body: some View {
        Text(title)
        if let needs { Text(needs) }
        Image(systemName: symbol)
    }
}
