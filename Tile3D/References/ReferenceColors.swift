import CoreGraphics
import simd

/// Taking colors from pictures, in Pixel mode.
extension ReferenceController {
    /// What the magnifier shows for a place on a card.
    func loupe(on card: Reference, at place: CGPoint) -> Loupe? {
        guard let picture = picture(of: card) else { return nil }
        let frame = frame(of: card), scale = Double(picture.width) / Double(max(frame.width, 1))
        return loupe(picture, x: Double(place.x - frame.minX) * scale, y: Double(place.y - frame.minY) * scale, step: scale, at: place)
    }

    /// The same for the first picture in the scene that a touch meets.
    func loupe(_ touch: CanvasTouch) -> Loupe? {
        guard let hit = hit(touch), let picture = picture(of: hit.reference) else { return nil }
        let step = touch.camera.unitsPerPoint(at: touch.ray.point(at: hit.distance), in: touch.size) / hit.stand.size.x * Float(picture.width)
        return loupe(picture, x: Double(hit.share.x) * Double(picture.width), y: Double(hit.share.y) * Double(picture.height), step: Double(step), at: touch.location)
    }

    /// Whether a finger that rests here picks a color, because a picture is there and nothing in front of it.
    func canPick(_ touch: CanvasTouch) -> Bool {
        guard editor.mode == .pixel, !touch.isPencil, loupe(touch) != nil else { return false }
        editor.pixels.surface.update(editor.project)
        return editor.pixels.surface.spot(touch.ray) == nil
    }

    /// Every cell of the magnifier shows as many pixels as a point of the screen does, because that is the color that people see.
    private func loupe(_ picture: ReferencePicture, x: Double, y: Double, step: Double, at place: CGPoint) -> Loupe? {
        guard let sheet = editor.activeSheet else { return nil }
        let colors = picture.colors(around: x, y, step: step, count: LoupeView.count)
        var color = colors[colors.count / 2]
        let isEmpty = color.a == 0
        // The edge of something that was cut out is see-through, but its color is not meant to be.
        color.a = 255
        return Loupe(location: place, sheet: sheet.id, point: PixelPoint(x: 0, y: 0), color: isEmpty ? nil : color, picture: colors)
    }
}
