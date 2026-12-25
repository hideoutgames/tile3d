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
        /// The file that the sheet is for, or was for last.
        var shown: SharedFile.ID?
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
        guard let file, context.coordinator.shown != file.id else { return }
        context.coordinator.shown = file.id
        let sheet = UIActivityViewController(activityItems: file.urls.map { SharedItem($0, of: file) }, applicationActivities: nil)
        // Without a rectangle the sheet points at the view itself. Its size is not known yet when the panel has only just come.
        sheet.popoverPresentationController?.sourceView = controller.view
        sheet.completionWithItemsHandler = { _, _, _, _ in self.file = nil }
        // A file that has waited for the panel comes together with it, and the sheet has to point at where the panel ends up.
        let wait = .milliseconds(450) - context.coordinator.start.duration(to: .now)
        Task {
            if wait > .zero { try? await Task.sleep(for: wait) }
            controller.present(sheet, animated: true)
        }
    }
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
