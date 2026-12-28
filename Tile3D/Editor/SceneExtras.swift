import SwiftUI

/// What else is in the scene, below its objects: the camera for pictures, lights, and pictures to build from. Touches on the canvas go right
/// through pictures, so this is one of the places where people take them in hand again.
struct SceneExtras: View {
    private static let height: CGFloat = 44
    private static let edge: CGFloat = 6
    let editor: Editor
    let list: OutlineState
    /// How many rows the objects have.
    let rowsAbove: Int
    @Environment(\.panelHeight) private var panelHeight

    private var lights: LightController { editor.lights }
    private var references: ReferenceController { editor.references }
    private var camera: CameraController { editor.pictureCamera }

    static func count(in editor: Editor) -> Int { (editor.pictureCamera.canShow ? 1 : 0) + editor.lights.listed.count + editor.references.listed.count }
    /// With many of them, half a row more shows that there are others.
    static func height(for count: Int) -> CGFloat { count == 0 ? 0 : (count > 3 ? 3.5 : CGFloat(count)) * height + edge + 1 }

    /// In a low panel, these take what the objects leave, but at least half of it.
    private func shownHeight(_ count: Int) -> CGFloat {
        let room = panelHeight - 46, objects = CGFloat(rowsAbove) * Self.height + 8
        return min(Self.height(for: count), max(room - objects, room / 2))
    }

    var body: some View {
        let count = Self.count(in: editor)
        if count > 0 {
            VStack(spacing: 0) {
                Divider().padding(.horizontal, 18)
                RowScroller(height: CGFloat(count) * Self.height + Self.edge, rows: VStack(spacing: 0) {
                    if camera.canShow { cameraRow }
                    ForEach(lights.listed) { row($0) }
                    ForEach(references.listed) { row($0) }
                }.padding(.bottom, Self.edge))
            }
            .frame(height: shownHeight(count))
        }
    }

    private var cameraRow: some View {
        let isShown = camera.isVisible
        return row(isSelected: camera.isHeld, isShown: isShown || editor.mode != .model, select: { camera.adjust() }, toggle: editor.mode == .model ? { camera.toggle() } : nil) {
            Image(systemName: "camera.fill").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
        } name: {
            Text("Camera")
                .font(.callout)
                .fontWeight(camera.isHeld ? .semibold : .regular)
                .foregroundStyle(isShown || camera.isHeld || editor.mode != .model ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } menu: {
            CameraMenu(camera: camera)
        }
    }

    private func row(_ light: RenderLight) -> some View {
        let isSelected = lights.selection == light.id
        return row(isSelected: isSelected, isShown: light.isVisible, select: { lights.adjust(light.id) }, toggle: { lights.toggle(light.id) }) {
            Image(systemName: light.cone == nil ? "lightbulb.fill" : "flashlight.on.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(cgColor: light.color.cgColor))
                .shadow(color: .black.opacity(0.35), radius: 1)
        } name: {
            OutlineName(editor: editor, list: list, id: light.id, name: light.name, isStrong: isSelected, isVisible: light.isVisible) { name in lights.update(light.id) { $0.name = name } }
        } menu: {
            LightMenu(lights: lights, light: light) { list.renaming = light.id }
        }
        .accessibilityLabel(light.name)
    }

    private func row(_ reference: Reference) -> some View {
        let isSelected = references.selection == reference.id, isShown = reference.isVisible && !references.isHidden
        return row(isSelected: isSelected, isShown: isShown, select: { references.adjust(reference.id) }, toggle: { references.toggle(reference.id) }) {
            Color.clear.overlay {
                if let picture = references.picture(of: reference) {
                    Image(decorative: picture.image, scale: 1).resizable().interpolation(picture.hasHardPixels ? .none : .medium).scaledToFill()
                }
            }
        } name: {
            Text("Picture")
                .font(.callout)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isShown ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } menu: {
            ReferenceMenu(references: references, picture: reference)
        }
    }

    private func row(
        isSelected: Bool, isShown: Bool, select: @escaping () -> Void, toggle: (() -> Void)?, @ViewBuilder picture: () -> some View, @ViewBuilder name: () -> some View,
        @ViewBuilder menu: () -> some View
    ) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                picture()
                    .frame(width: 32, height: 32)
                    .background(.fill.tertiary)
                    .clipShape(.rect(cornerRadius: 9))
                    .opacity(isShown ? 1 : 0.4)
                name()
            }
            .padding(.leading, 17)
            .frame(height: Self.height)
            .contentShape(.rect)
            .onTapGesture(perform: select)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            if isSelected {
                Menu(content: menu) {
                    Image(systemName: "ellipsis").font(.callout).frame(width: 30, height: Self.height).contentShape(.rect)
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Options")
            }
            if let toggle {
                Button(action: toggle) {
                    Image(systemName: isShown ? "eye" : "eye.slash")
                        .font(.callout)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(isShown ? .secondary : .tertiary)
                        .frame(width: 36, height: Self.height)
                        .contentShape(.rect)
                }
                .accessibilityLabel(isShown ? "Hide" : "Show")
            }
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
