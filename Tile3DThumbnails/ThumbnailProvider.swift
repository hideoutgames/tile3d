import QuickLookThumbnailing
import UIKit

/// Shows the preview that is saved inside every project in Files and in the project browser.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let url = request.fileURL.appending(path: "Preview.png")
        guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)), image.size.width > 0, image.size.height > 0 else {
            return handler(nil, CocoaError(.fileReadNoSuchFile))
        }
        let scale = min(request.maximumSize.width / image.size.width, request.maximumSize.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        handler(QLThumbnailReply(contextSize: size) {
            // Small sheets stay crisp when they are enlarged.
            UIGraphicsGetCurrentContext()?.interpolationQuality = image.size.width < 300 ? .none : .high
            image.draw(in: CGRect(origin: .zero, size: size))
            return true
        }, nil)
    }
}
