import QuickLookThumbnailing
import UIKit

/// Shows the preview that is saved inside every project, in front of the sky from the main menu. A project without a picture looks like
/// the app icon.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let url = request.fileURL.appending(path: "Preview.png")
        let picture = UIImage(contentsOfFile: url.path(percentEncoded: false)).flatMap { $0.size.width > 0 && $0.size.height > 0 ? $0 : nil }
        let side = min(request.maximumSize.width, request.maximumSize.height)
        handler(QLThumbnailReply(contextSize: CGSize(width: side, height: side)) {
            guard let context = UIGraphicsGetCurrentContext() else { return false }
            if let picture {
                Self.fill(context, side: side, from: UIColor(red: 0.74, green: 0.87, blue: 0.97, alpha: 1), to: UIColor(red: 0.93, green: 0.96, blue: 0.98, alpha: 1))
                Self.draw(picture, in: context, side: side)
            } else {
                Self.fill(context, side: side, from: UIColor(white: 0.12, alpha: 1), to: UIColor(white: 0.055, alpha: 1))
                Self.drawCube(in: context, side: side)
            }
            return true
        }, nil)
    }

    private static func fill(_ context: CGContext, side: CGFloat, from top: UIColor, to bottom: UIColor) {
        guard let colors = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: nil) else { return }
        context.drawLinearGradient(colors, start: .zero, end: CGPoint(x: 0, y: side), options: [])
    }

    private static func draw(_ picture: UIImage, in context: CGContext, side: CGFloat) {
        let space = side * 0.94, scale = min(space / picture.size.width, space / picture.size.height)
        let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        // Small sheets stay crisp when they are enlarged.
        context.interpolationQuality = picture.size.width < 300 ? .none : .high
        picture.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    }

    /// Three panes with round corners, at the places that they have in the icon.
    private static func drawCube(in context: CGContext, side: CGFloat) {
        let panes: [(corners: [CGPoint], white: CGFloat)] = [
            ([CGPoint(x: 512, y: 158), CGPoint(x: 800, y: 324), CGPoint(x: 512, y: 490), CGPoint(x: 224, y: 324)], 1),
            ([CGPoint(x: 205, y: 357), CGPoint(x: 493, y: 523), CGPoint(x: 493, y: 855), CGPoint(x: 205, y: 689)], 0.82),
            ([CGPoint(x: 819, y: 357), CGPoint(x: 819, y: 689), CGPoint(x: 531, y: 855), CGPoint(x: 531, y: 523)], 0.64)
        ]
        context.scaleBy(x: side / 1024, y: side / 1024)
        for (corners, white) in panes {
            for (index, corner) in corners.enumerated() {
                func toward(_ other: CGPoint) -> CGPoint {
                    let share = 47 / hypot(other.x - corner.x, other.y - corner.y)
                    return CGPoint(x: corner.x + (other.x - corner.x) * share, y: corner.y + (other.y - corner.y) * share)
                }
                let start = toward(corners[(index + 3) % 4])
                if index == 0 { context.move(to: start) } else { context.addLine(to: start) }
                context.addQuadCurve(to: toward(corners[(index + 1) % 4]), control: corner)
            }
            context.setFillColor(UIColor(white: white, alpha: 1).cgColor)
            context.fillPath()
        }
    }
}
