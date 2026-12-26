import SwiftUI

extension View {
    /// An alert that comes by itself, such as one about a project that cannot be saved. It waits until people see this view and nothing is on
    /// top of it. SwiftUI would close a menu or a sheet for it, with everything that somebody has done there, and while a menu is still
    /// opening, neither of them would be left in the end.
    func alertInTurn<Item, Actions: View, Message: View>(
        _ title: Text, isPresented: Binding<Bool>, presenting item: Item?, @ViewBuilder actions: @escaping (Item) -> Actions, @ViewBuilder message: @escaping (Item) -> Message
    ) -> some View {
        modifier(AlertInTurn(title: title, isWanted: isPresented, item: item, actions: actions, message: message))
    }
}

private struct AlertInTurn<Item, Actions: View, Message: View>: ViewModifier {
    let title: Text
    @Binding var isWanted: Bool
    let item: Item?
    let actions: (Item) -> Actions
    let message: (Item) -> Message
    @State private var place = PlaceOnScreen()
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .background { PlaceFinder(place: place) }
            // The next one may be wanted right after somebody has closed the last one.
            .task(id: [isWanted, isShown]) {
                guard isWanted else { return isShown = false }
                while !isShown {
                    if place.isInFront { isShown = true } else { guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return } }
                }
            }
            .alert(title, isPresented: Binding { isShown && isWanted } set: { if !$0 { (isShown, isWanted) = (false, false) } }, presenting: item, actions: actions, message: message)
    }
}

/// Knows whether people see a view right now.
final class PlaceOnScreen {
    fileprivate weak var view: UIView?

    /// Whether the window is in use, and no sheet, alert or other screen lies on top of the view.
    var isInFront: Bool {
        guard let view, view.window?.windowScene?.activationState == .foregroundActive else { return false }
        let controller = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        return controller?.presentedViewController == nil
    }
}

struct PlaceFinder: UIViewRepresentable {
    let place: PlaceOnScreen

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        place.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
