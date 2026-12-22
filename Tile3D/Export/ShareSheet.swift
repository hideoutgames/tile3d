import LinkPresentation
import SwiftUI

extension View {
    /// Shows the share sheet for a file as soon as there is one.
    func shareSheet(_ file: Binding<SharedFile?>) -> some View { background { ShareAnchor(file: file) } }
}

/// The place that the share sheet points at.
private struct ShareAnchor: UIViewControllerRepresentable {
    @Binding var file: SharedFile?

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let file, controller.presentedViewController == nil else { return }
        let sheet = UIActivityViewController(activityItems: [SharedItem(file)], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = controller.view
        sheet.popoverPresentationController?.sourceRect = controller.view.bounds
        sheet.completionWithItemsHandler = { _, _, _, _ in self.file = nil }
        // The view may still be on its way into the window.
        Task { controller.present(sheet, animated: true) }
    }
}

private final class SharedItem: NSObject, UIActivityItemSource {
    private let file: SharedFile

    init(_ file: SharedFile) { self.file = file }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { file.url }
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { file.url }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        // Pictures and videos bring their own preview.
        guard let thumbnail = file.thumbnail else { return nil }
        let data = LPLinkMetadata()
        data.title = file.title
        data.originalURL = file.url
        data.iconProvider = NSItemProvider(object: thumbnail)
        return data
    }
}
