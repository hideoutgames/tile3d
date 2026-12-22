import QuickLookThumbnailing
import UIKit

/// Shows the preview that is saved inside every project, in front of the sky from the main menu.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let url = request.fileURL.appending(path: "Preview.png")
        let picture = UIImage(contentsOfFile: url.path(percentEncoded: false)).flatMap { $0.size.width > 0 && $0.size.height > 0 ? $0 : nil }
        let side = min(request.maximumSize.width, request.maximumSize.height)
        handler(QLThumbnailReply(contextSize: CGSize(width: side, height: side)) {
            guard let context = UIGraphicsGetCurrentContext() else { return false }
            Self.drawSky(in: context, side: side)
            if let picture { Self.draw(picture, in: context, side: side) } else { Self.drawFloor(in: context, side: side) }
            return true
        }, nil)
    }

    private static func drawSky(in context: CGContext, side: CGFloat) {
        let colors = [UIColor(red: 0.74, green: 0.87, blue: 0.97, alpha: 1).cgColor, UIColor(red: 0.93, green: 0.96, blue: 0.98, alpha: 1).cgColor]
        guard let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: side), options: [])
    }

    private static func draw(_ picture: UIImage, in context: CGContext, side: CGFloat) {
        let space = side * 0.94, scale = min(space / picture.size.width, space / picture.size.height)
        let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        // Small sheets stay crisp when they are enlarged.
        context.interpolationQuality = picture.size.width < 300 ? .none : .high
        picture.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    }

    /// Lines on an empty floor, for projects without a model.
    private static func drawFloor(in context: CGContext, side: CGFloat) {
        let unit = side / 8.5
        func point(_ x: CGFloat, _ z: CGFloat) -> CGPoint { CGPoint(x: side / 2 + (x - z) * 0.866 * unit, y: side / 2 + (x + z) * 0.5 * unit) }
        for step in 0...4 {
            let a = CGFloat(step) - 2
            context.addLines(between: [point(a, -2), point(a, 2)])
            context.addLines(between: [point(-2, a), point(2, a)])
        }
        context.setStrokeColor(UIColor(white: 0.45, alpha: 0.6).cgColor)
        context.setLineWidth(max(side / 160, 0.5))
        context.strokePath()
    }
}
