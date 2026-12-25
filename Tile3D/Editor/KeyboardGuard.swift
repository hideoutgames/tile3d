import SwiftUI

/// Keeps the keyboard from pushing the editor around, and tells where its upper edge is in the window.
struct KeyboardGuard: UIViewRepresentable {
    /// The upper edge, or nil without a keyboard at the bottom of the window.
    let change: (CGFloat?) -> Void

    func makeUIView(context: Context) -> KeyboardGuardView { KeyboardGuardView() }

    func updateUIView(_ view: KeyboardGuardView, context: Context) { view.change = change }
}

final class KeyboardGuardView: UIView {
    var change: (CGFloat?) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Every controller up to the window makes room for the keyboard on its own, and the modifier for this reaches only one of them.
        var responder: UIResponder? = self
        while let current = responder {
            (current as? KeyboardAvoiding)?.stayInPlace()
            responder = current.next
        }
    }

    @objc private func keyboardMoves(_ notification: Notification) {
        guard let window, let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        change(Self.edge(of: window.convert(frame, from: window.screen.coordinateSpace), in: window.bounds))
    }

    /// A small floating keyboard does not count, people move it out of the way by hand.
    static func edge(of keyboard: CGRect, in window: CGRect) -> CGFloat? {
        keyboard.width >= window.width && keyboard.minY < window.maxY && keyboard.maxY >= window.maxY ? keyboard.minY : nil
    }
}

@MainActor private protocol KeyboardAvoiding { func stayInPlace() }

extension UIHostingController: KeyboardAvoiding {
    fileprivate func stayInPlace() { safeAreaRegions.remove(.keyboard) }
}

/// Tells whether somebody types into a text field that lies on top of this view, or anywhere in its window.
struct TypingDetector: UIViewRepresentable {
    var inWindow = false
    let change: (Bool) -> Void

    func makeUIView(context: Context) -> TypingDetectorView { TypingDetectorView() }

    func updateUIView(_ view: TypingDetectorView, context: Context) { (view.inWindow, view.change) = (inWindow, change) }
}

final class TypingDetectorView: UIView {
    var inWindow = false
    var change: (Bool) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(typingBegins), name: UITextField.textDidBeginEditingNotification, object: nil)
        center.addObserver(self, selector: #selector(typingEnds), name: UITextField.textDidEndEditingNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func contains(_ notification: Notification) -> Bool {
        guard let field = notification.object as? UIView, let window, field.window == window else { return false }
        return inWindow || bounds.contains(field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: self))
    }

    @objc private func typingBegins(_ notification: Notification) { change(contains(notification)) }

    @objc private func typingEnds(_ notification: Notification) { if contains(notification) { change(false) } }
}
