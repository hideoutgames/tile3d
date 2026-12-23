import SwiftUI

/// Lets people type a new title right in the bar at the top, the way the system does it.
final class TitleField {
    fileprivate weak var view: UIView?

    func open() {
        let responders = sequence(first: view as UIResponder?) { $0?.next }
        guard let bar = responders.lazy.compactMap({ $0 as? UINavigationController }).first else { return }
        bar.rename(nil)
    }

    /// Goes behind a view with a title, to find out which bar it belongs to.
    struct Finder: UIViewRepresentable {
        let field: TitleField

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            field.view = view
            return view
        }

        func updateUIView(_ view: UIView, context: Context) { field.view = view }
    }
}
