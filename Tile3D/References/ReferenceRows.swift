import SwiftUI

/// The pictures that stand in the scene, below its objects. Touches on the canvas go right through them, so this is one of the
/// places where people take them in hand again.
struct ReferenceRows: View {
    private static let height: CGFloat = 44
    private static let edge: CGFloat = 6
    let references: ReferenceController
    @State private var isAtEnd = true

    /// The objects above need most of the room. Half a row more shows that there are others.
    private static func room(for count: Int) -> CGFloat { (count > 3 ? 3.5 : CGFloat(count)) * height + edge }
    static func height(for count: Int) -> CGFloat { count == 0 ? 0 : room(for: count) + 1 }

    var body: some View {
        if !references.listed.isEmpty {
            VStack(spacing: 0) {
                Divider().padding(.horizontal, 18)
                ScrollView {
                    VStack(spacing: 0) { ForEach(references.listed) { row($0) } }.padding(.bottom, Self.edge)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 2 } action: { isAtEnd = $1 }
                .mask {
                    // Fades out like the rows above when there is more to scroll to.
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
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
