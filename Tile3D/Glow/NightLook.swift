import SwiftUI

/// Makes the interface dark for as long as the canvas is.
///
/// SwiftUI has a modifier for this, but a view that covers the window never gets the look of the system back from it, and popovers
/// that are open already do not follow.
struct NightLook: UIViewControllerRepresentable {
    let isDark: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.isDark = isDark }

    final class Controller: UIViewController {
        var isDark = false {
            didSet {
                guard isDark != oldValue else { return }
                // Halfway through the change of the canvas, both looks fit equally well.
                change?.cancel()
                change = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Nightfall.duration / 2))
                    if !Task.isCancelled { self?.show() }
                }
            }
        }
        private var change: Task<Void, Never>?
        private var isAtRest = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            show()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            isAtRest = true
            show()
        }

        /// The main menu below comes back into sight now, and it has its own look.
        override func viewWillDisappear(_ animated: Bool) {
            isAtRest = false
            show()
            super.viewWillDisappear(animated)
        }

        private func show() {
            var screen: UIViewController = self
            while let parent = screen.parent { screen = parent }
            screen.overrideUserInterfaceStyle = isDark ? .dark : .unspecified
            view.window?.overrideUserInterfaceStyle = isDark && isAtRest ? .dark : CanvasSettings.shared.appearance.style
        }
    }
}
