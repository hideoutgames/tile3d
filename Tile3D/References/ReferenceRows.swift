import SwiftUI

/// The pictures that stand in the scene, below its objects. Touches on the canvas go right through them, so this is one of the
/// places where people take them in hand again.
struct ReferenceRows: View {
    private static let height: CGFloat = 44
    private static let edge: CGFloat = 6
    let references: ReferenceController

    /// The objects above need most of the room. Half a row more shows that there are others.
    private static func room(for count: Int) -> CGFloat { (count > 3 ? 3.5 : CGFloat(count)) * height + edge }
    static func height(for count: Int) -> CGFloat { count == 0 ? 0 : room(for: count) + 1 }

    var body: some View {
        if !references.listed.isEmpty {
            VStack(spacing: 0) {
                Divider().padding(.horizontal, 18)
                RowScroller(rows: VStack(spacing: 0) { ForEach(references.listed) { row($0) } }.padding(.bottom, Self.edge))
                    .frame(maxHeight: Self.room(for: references.listed.count))
            }
        }
    }

    private func row(_ reference: Reference) -> some View {
        let isSelected = references.selection == reference.id, isShown = reference.isVisible && !references.isHidden
        return HStack(spacing: 0) {
            Button { references.adjust(reference.id) } label: {
                HStack(spacing: 9) {
                    Color.clear
                        .frame(width: 32, height: 32)
                        .overlay {
                            if let picture = references.picture(of: reference) {
                                Image(decorative: picture.image, scale: 1).resizable().interpolation(picture.hasHardPixels ? .none : .medium).scaledToFill()
                            }
                        }
                        .background(.fill.tertiary)
                        .clipShape(.rect(cornerRadius: 9))
                        .opacity(isShown ? 1 : 0.4)
                    Text("Picture")
                        .font(.callout)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(isShown ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 17)
                .frame(height: Self.height)
                .contentShape(.rect)
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if isSelected {
                Menu { ReferenceMenu(references: references, picture: reference) } label: {
                    Image(systemName: "ellipsis").font(.callout).frame(width: 30, height: Self.height).contentShape(.rect)
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Picture Options")
            }
            Button { references.toggle(reference.id) } label: {
                Image(systemName: isShown ? "eye" : "eye.slash")
                    .font(.callout)
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isShown ? .secondary : .tertiary)
                    .frame(width: 36, height: Self.height)
                    .contentShape(.rect)
            }
            .accessibilityLabel(isShown ? "Hide" : "Show")
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .background { RoundedRectangle(cornerRadius: 14).fill(isSelected ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear)).padding(.vertical, 1) }
        .padding(.horizontal, 6)
    }
}

/// Next to a `ScrollView`, the list of objects would leave room for the bar of the window, although the panel floats far below it.
/// This one keeps to itself.
private struct RowScroller<Rows: View>: UIViewRepresentable {
    let rows: Rows

    private var configuration: some UIContentConfiguration { UIHostingConfiguration { rows }.margins(.all, 0).minSize(width: 0, height: 0) }

    func makeUIView(context: Context) -> FadingScrollView { FadingScrollView(configuration.makeContentView()) }
    func updateUIView(_ view: FadingScrollView, context: Context) { view.content.configuration = configuration }
}

/// Fades out at the end like the rows above, for as long as there is more to scroll to.
private final class FadingScrollView: UIScrollView {
    let content: any UIView & UIContentView
    private let fade = CAGradientLayer()

    init(_ content: any UIView & UIContentView) {
        self.content = content
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        layer.mask = fade
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor), content.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor), content.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Also called for every step of scrolling.
    override func layoutSubviews() {
        super.layoutSubviews()
        let isAtEnd = bounds.maxY >= contentSize.height - 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(isAtEnd ? 1 : 0).cgColor]
        fade.locations = [NSNumber(value: 1 - 20 / max(bounds.height, 20)), 1]
        CATransaction.commit()
    }
}
