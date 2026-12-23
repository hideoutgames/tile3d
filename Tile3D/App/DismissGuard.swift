import SwiftUI

/// Keeps a project open that was opened with a zoom. The system lets people drag such a view back to where it came from.
/// `interactiveDismissDisabled` stops that only until a menu is open: a drag next to it would still close the project.
struct DismissGuard: UIViewRepresentable {
    func makeUIView(context: Context) -> GuardView { GuardView() }
    func updateUIView(_ view: GuardView, context: Context) {}

    /// The system brings its gestures back whenever the window changes, so they are turned off at the beginning of every touch.
    final class GuardView: UIView, UIGestureRecognizerDelegate {
        /// Hears of everything in the window and never takes any of it.
        let watch = UITapGestureRecognizer()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watch.delegate = self
            watch.view?.removeGestureRecognizer(watch)
            window?.addGestureRecognizer(watch)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            for view in sequence(first: self as UIView, next: \.superview) {
                for other in view.gestureRecognizers ?? [] where other.isEnabled && other.name?.hasPrefix("com.apple.UIKit.ZoomInteractiveDismiss") == true {
                    other.isEnabled = false
                }
            }
            return false
        }
    }
}
