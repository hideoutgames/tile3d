import MetalKit
import SwiftUI

/// What can be done with the camera while it is in hand, and what it sees.
struct CameraControls: View {
    let editor: Editor
    @State private var size = CGSize(width: 150, height: 50)
    private var camera: CameraController { editor.pictureCamera }

    /// Whatever people choose to go on with the model.
    private var choices: [AnyHashable] {
        [editor.modeling.tool, editor.pixels.tool, editor.rigging.tool, editor.animation.tool, editor.activeLayer?.id, editor.activeSheet?.id, editor.modeling.brush.area]
    }

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin, layout = editor.references.layout, bar = layout.bottomBar(size).offsetBy(dx: -origin.x, dy: -origin.y)
            if let adjusted = camera.adjusted, !editor.hidesTools {
                CameraBar(camera: camera, isFitted: adjusted.isFitted)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .position(x: bar.midX, y: bar.midY)
                    // Nothing gets in the way while a finger moves the camera, except for what it is about.
                    .opacity(camera.grip == nil ? 1 : 0)
                    .allowsHitTesting(camera.grip == nil)
                    .transition(.opacity)
                let picture = pictureSize(in: layout.area), place = layout.free(CGRect(origin: layout.area.origin, size: picture)).offsetBy(dx: -origin.x, dy: -origin.y)
                Button { camera.lookThrough() } label: {
                    // The picture itself takes no touches.
                    CameraPicture(editor: editor).frame(width: picture.width, height: picture.height).overlay { Color.clear.contentShape(.rect) }
                }
                    .buttonStyle(.plain)
                    .clipShape(.rect(cornerRadius: 20))
                    .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.85), lineWidth: 1.5) }
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                    .contentShape(.hoverEffect, .rect(cornerRadius: 20))
                    .hoverEffect(.lift)
                    .position(x: place.midX, y: place.midY)
                    .transition(.opacity.combined(with: .scale(0.92)))
                    .accessibilityLabel("Preview")
                    .accessibilityHint("Opens Export")
            }
        }
        .animation(.snappy(duration: 0.25), value: camera.adjusted == nil)
        .animation(.easeOut(duration: 0.15), value: camera.grip == nil)
        .onChange(of: choices) { _ = camera.putAway() }
        .onChange(of: camera.canShow) { if !camera.canShow { _ = camera.putAway() } }
    }

    /// In the shape that pictures have, and small enough to leave the model in sight.
    private func pictureSize(in area: CGRect) -> CGSize {
        let most = CGSize(width: min(area.width * 0.45, 300), height: min(area.height * 0.3, 210)), aspect = editor.export.plan.aspect
        let width = max(min(most.width, most.height * aspect), 60)
        return CGSize(width: width, height: width / aspect)
    }
}

private struct CameraBar: View {
    let camera: CameraController
    let isFitted: Bool

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: "Use This View", symbol: "camera.viewfinder") { camera.takeView() }
            BarButton(title: "Fit", symbol: "arrow.up.left.and.arrow.down.right", isOn: isFitted) { camera.fit() }
            BarButton(title: "Done", symbol: "checkmark", isOn: true) { _ = camera.putAway() }.keyboardShortcut(.defaultAction)
        }
        .glassBar()
        // It would run away from itself.
        .transformPreference(CanvasCover.self) { $0 = CanvasCover.defaultValue }
    }
}

/// The same things at the row of the camera in the Scene panel. Nobody can delete it, because pictures have to come from somewhere.
struct CameraMenu: View {
    let camera: CameraController

    var body: some View {
        Button("Look Through", systemImage: "photo") { camera.lookThrough() }
        Button("Use This View", systemImage: "camera.viewfinder") { camera.takeView() }
        Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { camera.fit() }
    }
}

/// Shows what the camera sees, exactly the way it will be saved.
private struct CameraPicture: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> CameraPictureView { CameraPictureView(editor: editor) }
    func updateUIView(_ view: CameraPictureView, context: Context) {}
}

final class CameraPictureView: MTKView, MTKViewDelegate {
    private let editor: Editor
    private let renderer = Renderer()

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        isPaused = true
        enableSetNeedsDisplay = true
        colorPixelFormat = Renderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Taps are for the button around it.
        isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(comeBack), name: UIScene.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func comeBack() { setNeedsDisplay() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsDisplay()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 1, window != nil else { return }
        let frame = withObservationTracking { editor.export.preview(in: bounds.size) } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.setNeedsDisplay() }
        }
        renderer?.draw(frame, in: self)
    }
}
