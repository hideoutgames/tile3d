import SwiftUI

/// The magnifier above the finger while a color is picked. The ring shows the new color next to the current one.
struct LoupeView: View {
    let editor: Editor
    let pixels: PixelController
    @Environment(\.colorScheme) private var colorScheme
    private static let size: CGFloat = 132
    static let count = 9

    var body: some View {
        GeometryReader { proxy in
            if let loupe = pixels.loupe, let sheet = editor.project.sheet(loupe.sheet) {
                let origin = proxy.frame(in: .global).origin
                let place = CGPoint(x: loupe.location.x - origin.x, y: loupe.location.y - origin.y)
                magnifier(loupe, sheet)
                    .position(x: place.x, y: place.y - (loupe.location.y > Self.size + 60 ? 1 : -1) * (Self.size / 2 + 34))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.18), value: pixels.loupe == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func magnifier(_ loupe: Loupe, _ sheet: Sheet) -> some View {
        Canvas { context, size in
            let side = size.width / CGFloat(Self.count), half = Self.count / 2, image = sheet.composite
            let shades = Checkerboard.shades(isDark: colorScheme == .dark), square = Checkerboard.side(forTile: sheet.tileSize, pointsPerPixel: side)
            for y in 0..<Self.count {
                for x in 0..<Self.count {
                    let place = PixelPoint(x: loupe.point.x + x - half, y: loupe.point.y + y - half), color = loupe.picture?[y * Self.count + x] ?? image[place.x, place.y]
                    let cell = CGRect(x: CGFloat(x) * side, y: CGFloat(y) * side, width: side, height: side)
                    // The squares below empty pixels belong to the sheet, so they move along with it.
                    let isLight = (place.x.wrapped(square * 2) < square) == (place.y.wrapped(square * 2) < square)
                    context.fill(Path(cell.insetBy(dx: -0.25, dy: -0.25)), with: .color(white: isLight ? shades.light : shades.dark))
                    if color.a > 0 { context.fill(Path(cell.insetBy(dx: -0.25, dy: -0.25)), with: .color(color.color)) }
                    context.stroke(Path(cell), with: .color(.gray.opacity(0.25)), lineWidth: 0.5)
                }
            }
            let middle = CGRect(x: CGFloat(half) * side, y: CGFloat(half) * side, width: side, height: side)
            context.stroke(Path(middle.insetBy(dx: -1, dy: -1)), with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(Path(middle), with: .color(.white), lineWidth: 2)
        }
        .frame(width: Self.size, height: Self.size)
        .clipShape(.circle)
        .overlay {
            ZStack {
                Circle().trim(from: 0.5, to: 1).stroke((loupe.color ?? pixels.color).color, lineWidth: 14)
                Circle().trim(from: 0, to: 0.5).stroke(pixels.color.color, lineWidth: 14)
                Circle().stroke(.white, lineWidth: 2).padding(-8)
                Circle().stroke(.white, lineWidth: 1).padding(7)
            }
        }
        // Without this, the ring would throw a shadow on the pixels inside of it.
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    }
}
