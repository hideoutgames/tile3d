import LinkPresentation
import SwiftUI

extension View {
    /// Shows the share sheet for a file as soon as there is one.
    func shareSheet(_ file: Binding<SharedFile?>) -> some View { background { ShareAnchor(file: file) } }
}

/// The place that the share sheet points at.
private struct ShareAnchor: UIViewControllerRepresentable {
    @Binding var file: SharedFile?

    final class Coordinator {
        /// The file that the sheet is for.
        var shown: SharedFile.ID?
        /// Goes on until the sheet is there.
        var showing: Task<Void, any Error>?
        let start = ContinuousClock.now
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.shown != file?.id else { return }
        coordinator.shown = file?.id
        coordinator.showing?.cancel()
        guard let file else { return }
        let sheet = UIActivityViewController(activityItems: file.urls.map { SharedItem($0, of: file) }, applicationActivities: nil)
        // Without a rectangle the sheet points at the view itself. Its size is not known yet when the panel has only just come.
        sheet.popoverPresentationController?.sourceView = controller.view
        sheet.completionWithItemsHandler = { _, _, _, _ in self.file = nil }
        coordinator.showing = Task {
            // A file that has waited for the panel comes together with it, and the sheet has to point at where the panel ends up.
            try await Task.sleep(until: coordinator.start + .milliseconds(450))
            // The system only shows one thing at a time, so a menu or a message that is open has to be closed first.
            while sheet.presentingViewController == nil {
                if controller.presentedViewController == nil { controller.present(sheet, animated: true) }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) { coordinator.showing?.cancel() }
}

private final class SharedItem: NSObject, UIActivityItemSource {
    private let url: URL
    private let file: SharedFile

    init(_ url: URL, of file: SharedFile) { (self.url, self.file) = (url, file) }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { url }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        // Pictures and videos bring their own preview.
        guard let thumbnail = file.thumbnail else { return nil }
        let data = LPLinkMetadata()
        data.title = file.title
        data.originalURL = url
        data.iconProvider = NSItemProvider(object: thumbnail)
        return data
    }
}
