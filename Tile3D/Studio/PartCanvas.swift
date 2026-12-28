import SwiftUI

/// The sprite with the outlines of its parts. A tap takes a part in hand, or a finger draws which pixels belong to it.
struct PartCanvas: View {
    let draft: StudioDraft
    /// The last pixel of a stroke.
    @State private var last: PixelPoint?
    @State private var hasMoved = false
    /// Goes back to false by itself, also when the system takes the finger away in the middle of a stroke.
    @GestureState private var isTouched = false

    var body: some View {
        GeometryReader { space in
            if let sprite = draft.sprite {
                let fit = Fit(sprite, in: space.size)
                ZStack {
                    PartPicture(sprite: sprite, owners: draft.isIsometric ? draft.box!.owners : draft.recipe.owners, count: draft.isIsometric ? 3 : draft.recipe.parts.count, selection: draft.index, isDrawing: draft.tool == .draw)
                        .frame(width: fit.size.width + PartPicture.margin * 2, height: fit.size.height + PartPicture.margin * 2)
                        .position(x: space.size.width / 2, y: space.size.height / 2)
                    Color.clear.contentShape(.rect)
                }
                .gesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, isTouched, _ in isTouched = true }.onChanged { touch($0, fit) }.onEnded { finish($0, fit) })
            }
        }
        // Without this, a stroke that never came to its end would keep Undo waiting.
        .onChange(of: isTouched) { if !isTouched { endStroke() } }
        .accessibilityElement()
        .accessibilityLabel("Sprite")
        .accessibilityAddTraits(.allowsDirectInteraction)
        .accessibilityIdentifier("sprite")
    }

    /// How large the sprite is on screen. Every pixel has the same size.
    private struct Fit {
        let scale: CGFloat
        let origin: CGPoint
        let size: CGSize

        init(_ sprite: StudioSprite, in room: CGSize) {
            let margin = PartPicture.margin * 2, (width, height) = (CGFloat(sprite.width), CGFloat(sprite.height)), most = max(min((room.width - margin) / width, (room.height - margin) / height, 26), 0.1)
            scale = most >= 2 ? (most * 2).rounded(.down) / 2 : most
            size = CGSize(width: width * scale, height: height * scale)
            origin = CGPoint(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2)
        }

        func pixel(_ place: CGPoint) -> PixelPoint {
            PixelPoint(x: Int(((place.x - origin.x) / scale).rounded(.down)), y: Int(((place.y - origin.y) / scale).rounded(.down)))
        }
    }

    private func touch(_ value: DragGesture.Value, _ fit: Fit) {
        guard draft.tool == .draw, draft.part != nil else { return }
        let pixel = fit.pixel(value.location)
        if !hasMoved {
            // Until a finger has left its first pixel, it may be a tap.
            guard pixel != fit.pixel(value.startLocation) else { return }
            hasMoved = true
            draft.beginChange()
            last = fit.pixel(value.startLocation)
        }
        guard let sprite = draft.sprite, let last else { return }
        draft.take(PixelImage.line(from: last, to: pixel).filter { sprite.image.contains($0.x, $0.y) }.map { $0.y * sprite.width + $0.x })
        self.last = pixel
    }

    private func endStroke() {
        if hasMoved { draft.endChange() }
        (last, hasMoved) = (nil, false)
    }

    private func finish(_ value: DragGesture.Value, _ fit: Fit) {
        if hasMoved { return endStroke() }
        let pixel = fit.pixel(value.location)
        if draft.tool == .draw, draft.part != nil { return draft.fill(at: pixel) }
        withAnimation(.snappy(duration: 0.25)) { draft.selection = draft.part(at: pixel) }
    }
}

/// The sprite in its own colors. Whatever does not belong to the part in hand steps back.
private struct PartPicture: View {
    let sprite: StudioSprite
    /// The number of a part for every pixel, or of a side of a box.
    let owners: [Int]
    let count: Int
    let selection: Int?
    let isDrawing: Bool

    /// Room for the outlines around it.
    static let margin: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let area = CGRect(origin: .zero, size: size).insetBy(dx: Self.margin, dy: Self.margin), scale = area.width / CGFloat(sprite.width)
            let matrix = CGAffineTransform(translationX: Self.margin, y: Self.margin).scaledBy(x: scale, y: scale)
            let image = context.resolve(Image(decorative: sprite.image.cgImage, scale: 1).interpolation(.none))
            func path(_ part: Int) -> Path? {
                PixelMask(sprite.image.bounds, bits: owners.map { $0 == part }).map { Path($0.outline).applying(matrix) }
            }
            var faint = context
            faint.opacity = selection == nil ? 1 : isDrawing ? 0.55 : 0.32
            faint.draw(image, in: area)
            guard let selection else {
                for part in 0..<count { if let path = path(part) { context.stroke(path, with: .color(Color(uiColor: StudioDraft.hue(part))), style: StrokeStyle(lineWidth: 2, lineJoin: .round)) } }
                return
            }
            guard let path = path(selection) else { return }
            var clear = context
            clear.clip(to: path)
            clear.draw(image, in: area)
            let color = Color(uiColor: StudioDraft.hue(selection))
            if isDrawing { context.fill(path, with: .color(color.opacity(0.28))) }
            context.stroke(path, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
    }
}
