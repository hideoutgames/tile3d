import SwiftUI

/// The pictures of the tile in focus, in the order in which they show. The one that is being drawn has a ring.
struct PictureStrip: View {
    static let height: CGFloat = 66
    /// Room between this and the bar below.
    static let gap: CGFloat = 10
    private static let side: CGFloat = 46
    private static let spacing: CGFloat = 9

    let pixels: PixelController
    let tile: MovingTile
    let frame: Int

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: pixels.playsPictures ? "Pause" : "Play", symbol: pixels.playsPictures ? "pause.fill" : "play.fill") { pixels.playsPictures.toggle() }
            pictures
            BarButton(title: "Add Picture", symbol: "plus") { pixels.duplicatePicture(frame) }
            BarButton(title: "Ghosts", symbol: "square.on.square.dashed", isOn: pixels.showsGhosts) { pixels.showsGhosts.toggle() }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .sensoryFeedback(.selection, trigger: frame)
    }

    private var pictures: some View {
        let sheet = pixels.shownSheet, picture = sheet?.composite
        return ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: Self.spacing) {
                    ForEach(tile.frames, id: \.self) { place in
                        let index = tile.frames.firstIndex(of: place) ?? 0
                        PictureButton(
                            picture: picture?.cropped(to: tile.area(of: index)), number: index + 1, isChosen: index == frame, side: Self.side) { pixels.show(picture: index) }
                            .contentShape(.contextMenuPreview, .rect(cornerRadius: 10))
                            .contextMenu {
                                Button("Duplicate", systemImage: "plus.square.on.square") { pixels.duplicatePicture(index) }
                                Button("Delete", systemImage: "trash", role: .destructive) { pixels.deletePicture(index) }
                            }
                    }
                    .reorderable()
                }
                .reorderContainer(for: PixelPoint.self, itemID: \.self) { difference in
                    guard let place = difference.sources.first, let from = tile.frames.firstIndex(of: place) else { return }
                    let others = tile.frames.filter { $0 != place }
                    switch difference.destination.position {
                    case .before(let other): pixels.movePicture(from, to: others.firstIndex(of: other) ?? others.count)
                    case .end: pixels.movePicture(from, to: others.count)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: Self.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            // As wide as all pictures, as long as there is room for them.
            .frame(maxWidth: CGFloat(tile.frames.count) * (Self.side + Self.spacing) - Self.spacing + 14)
            .onChange(of: frame, initial: true) { withAnimation(.snappy(duration: 0.25)) { scroll.scrollTo(tile.frames[frame], anchor: .center) } }
        }
        .animation(.snappy(duration: 0.25), value: tile.frames)
    }
}

private struct PictureButton: View {
    let picture: PixelImage?
    let number: Int
    let isChosen: Bool
    let side: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Color(uiColor: UIColor(patternImage: Checkerboard.image))
                if let picture { Image(decorative: picture.cgImage, scale: 1).interpolation(.none).resizable().scaledToFit() }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
            .overlay { if isChosen { RoundedRectangle(cornerRadius: 13).strokeBorder(.tint, lineWidth: 2.5).padding(-3.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel("Picture \(number)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
