import UIKit

/// Lets something finish while another app is in front already.
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    /// The system closes apps that go on for longer than it allows.
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }

    func end() {
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
