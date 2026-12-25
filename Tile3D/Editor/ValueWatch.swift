import SwiftUI

/// Tells about a value whenever it has become another one, such as the place of a panel. Panels may move several times before the next image.
/// `onChange`, `onPreferenceChange` and `task(id:)` can miss the last time then, above all when something goes back to where it was before.
struct ValueWatch<Value: Equatable>: UIViewRepresentable {
    let value: Value
    let change: (Value) -> Void

    final class Coordinator {
        /// What nobody has heard of yet.
        var next: ValueWatch?
        var told: Value?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator, isWaiting = coordinator.next != nil
        coordinator.next = self
        guard !isWaiting else { return }
        // Nothing may change while views are being updated.
        Task {
            guard let next = coordinator.next else { return }
            coordinator.next = nil
            guard next.value != coordinator.told else { return }
            coordinator.told = next.value
            next.change(next.value)
        }
    }
}
