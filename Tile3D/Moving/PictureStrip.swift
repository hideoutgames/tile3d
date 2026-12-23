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
    @State private var names = PictureNames()

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: pixels.playsPictures ? "Pause" : "Play", symbol: pixels.playsPictures ? "pause.fill" : "play.fill") { pixels.togglePlaying() }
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
        let sheet = pixels.shownSheet, isNight = pixels.editor.needsNight, names = names.names(of: tile.frames)
        return ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: Self.spacing) {
                    ForEach(names, id: \.self) { name in
                        let index = names.firstIndex(of: name) ?? 0
                        PictureButton(picture: sheet?.picture(of: tile.area(of: index), isNight: isNight), number: index + 1, isChosen: index == frame, side: Self.side) {
                            pixels.show(picture: index)
                        }
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: 10))
                        .contextMenu {
                            Button("Duplicate", systemImage: "plus.square.on.square") { pixels.duplicatePicture(index) }
                            Button("Delete", systemImage: "trash", role: .destructive) { pixels.deletePicture(index) }
                        }
                    }
                    .reorderable()
                }
                .reorderContainer(for: Int.self, itemID: \.self) { difference in
                    guard let name = difference.sources.first, let index = names.firstIndex(of: name) else { return }
                    let others = names.filter { $0 != name }
                    switch difference.destination.position {
                    case .before(let other): move(index, to: others.firstIndex(of: other) ?? others.count)
                    case .end: move(index, to: others.count)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: Self.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            // As wide as all pictures, as long as there is room for them.
            .frame(maxWidth: CGFloat(names.count) * (Self.side + Self.spacing) - Self.spacing + 14)
            .onChange(of: frame, initial: true) { withAnimation(.snappy(duration: 0.25)) { scroll.scrollTo(names[frame], anchor: .center) } }
        }
        .animation(.snappy(duration: 0.25), value: names)
    }

    private func move(_ index: Int, to target: Int) {
        pixels.movePicture(index, to: target)
        if let frames = pixels.focusedPicture?.tile.frames { names.move(index, to: target, among: frames) }
    }
}

/// Names that stay with pictures while their order changes. Places on the sheet cannot do that, because the first picture is always the tile
/// itself, and only what is on it changes.
final class PictureNames {
    private var places: [PixelPoint] = []
    private var names: [Int] = []
    private var last = 0

    func names(of frames: [PixelPoint]) -> [Int] {
        guard frames != places else { return names }
        let known = Dictionary(zip(places, names)) { first, _ in first }
        names = frames.map { place in
            if let name = known[place] { return name }
            last += 1
            return last
        }
        places = frames
        return names
    }

    /// Goes along with a picture that has got another place in the order.
    func move(_ index: Int, to target: Int, among frames: [PixelPoint]) {
        guard frames.count == names.count, names.indices.contains(index), names.indices.contains(target) else { return }
        names.insert(names.remove(at: index), at: target)
        places = frames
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
