import SwiftUI

/// The pictures that stand in the scene, below its objects. Touches on the canvas go right through them, so this is one of the
/// places where people take them in hand again.
struct ReferenceRows: View {
    private static let height: CGFloat = 44
    private static let edge: CGFloat = 6
    let references: ReferenceController
    @Environment(\.panelHeight) private var panelHeight

    /// With many pictures, half a row more shows that there are others.
    static func height(for count: Int) -> CGFloat { count == 0 ? 0 : (count > 3 ? 3.5 : CGFloat(count)) * height + edge + 1 }

    /// In a low panel, pictures take what the objects leave, but at least half of it.
    private var shownHeight: CGFloat {
        let project = references.editor.project, room = panelHeight - 46, objects = CGFloat(project.objects.count + project.layers.count) * Self.height + 8
        return min(Self.height(for: references.listed.count), max(room - objects, room / 2))
    }

    var body: some View {
        if !references.listed.isEmpty {
            VStack(spacing: 0) {
                Divider().padding(.horizontal, 18)
                RowScroller(height: CGFloat(references.listed.count) * Self.height + Self.edge, rows: VStack(spacing: 0) { ForEach(references.listed) { row($0) } }.padding(.bottom, Self.edge))
            }
            .frame(height: shownHeight)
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

extension EnvironmentValues {
    /// How high the floating panel around a view is, together with its header.
    @Entry var panelHeight = CGFloat.infinity
}

/// Next to a `ScrollView`, the list of objects would leave room for the bar of the window, although the panel floats far below it.
/// This one keeps to itself.
private struct RowScroller<Rows: View>: UIViewRepresentable {
    /// Of all rows together.
    let height: CGFloat
    let rows: Rows

    private var configuration: some UIContentConfiguration { UIHostingConfiguration { rows }.margins(.all, 0).minSize(width: 0, height: 0) }

    func makeUIView(context: Context) -> FadingScrollView { FadingScrollView(configuration.makeContentView()) }

    func updateUIView(_ view: FadingScrollView, context: Context) {
        view.content.configuration = configuration
        view.height = height
    }
}

/// Fades out at the end like the rows above, for as long as there is more to scroll to.
private final class FadingScrollView: UIScrollView {
    let content: any UIView & UIContentView
    var height: CGFloat = 0 { didSet { if height != oldValue { setNeedsLayout() } } }
    private let fade = CAGradientLayer()

    init(_ content: any UIView & UIContentView) {
        self.content = content
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        layer.mask = fade
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Also called for every step of scrolling.
    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: bounds.width, height: height)
        if contentSize != size {
            (contentSize, content.frame) = (size, CGRect(origin: .zero, size: size))
            // Fewer rows than before may not reach as far.
            contentOffset.y = min(contentOffset.y, max(height - bounds.height, 0))
        }
        let isAtEnd = bounds.maxY >= height - 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(isAtEnd ? 1 : 0).cgColor]
        fade.locations = [NSNumber(value: 1 - 20 / max(bounds.height, 20)), 1]
        CATransaction.commit()
    }
}
