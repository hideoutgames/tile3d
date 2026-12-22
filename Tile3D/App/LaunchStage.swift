import MetalKit
import SwiftUI
import simd

/// The picture on the start screen: small worlds that float in the sky around the name of the app.
struct LaunchStage: View {
    let geometry: DocumentLaunchGeometryProxy
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = LaunchLayout(title: geometry.titleViewFrame, in: geometry.frame.size)
        let sky = Backdrop.colors(scheme)
        ZStack(alignment: .top) {
            sky[0]
            FloatingIslands(islands: layout.islands, sky: sky[0], isStill: reduceMotion)
                .frame(height: layout.height)
            // The sky gets lighter toward the horizon, below everything that floats.
            LinearGradient(colors: [sky[1].opacity(0), sky[1]], startPoint: .top, endPoint: .bottom)
                .padding(.top, layout.height * 0.8)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Finds room for the islands. The system centers the name and the buttons in an area of its own.
nonisolated struct LaunchLayout {
    struct Island: Equatable {
        var scene: StarterScene
        var center: CGPoint
        /// The longer side on screen.
        var size: CGFloat
    }

    private(set) var islands: [Island] = []
    /// How far down the islands reach.
    private(set) var height: CGFloat = 1

    init(title area: CGRect, in size: CGSize) {
        guard area.width > 0, size.width > 0 else { return }
        let top: CGFloat = 30, buttons = area.midY + 32
        height = min(area.midY + 110, size.height)
        if area.width > 600 {
            // Next to the name, with the lower end behind the buttons.
            let left = area.minX + 270, bottom = buttons + 30
            let side = min(area.maxX - left, bottom - top)
            add(.cottage, x: (left + area.maxX) / 2, y: bottom - side / 2, side)
        } else {
            let bottom = area.midY - 96
            add(.cottage, x: area.midX, y: (top + bottom) / 2, min(area.width, bottom - top))
        }
        let margin = min(area.minX, size.width - area.maxX)
        if margin > 130 {
            add(.island, x: margin * 0.52, y: buttons - 10, min(margin * 0.8, 190))
            add(.tower, x: size.width - margin * 0.48, y: top + 110, min(margin * 0.85, 210))
        } else if area.width > 600, area.midY > 240 {
            add(.island, x: area.minX + 118, y: top + 74, 128)
        }
    }

    private mutating func add(_ scene: StarterScene, x: CGFloat, y: CGFloat, _ size: CGFloat) {
        if size > 80 { islands.append(Island(scene: scene, center: CGPoint(x: x, y: y), size: size)) }
    }
}

/// Models drawn by the canvas renderer, each swaying on its own.
private struct FloatingIslands: UIViewRepresentable {
    let islands: [LaunchLayout.Island]
    let sky: Color
    let isStill: Bool

    func makeUIView(context: Context) -> FloatingIslandsView { FloatingIslandsView() }

    func updateUIView(_ view: FloatingIslandsView, context: Context) {
        view.show(islands, sky: UIColor(sky), isStill: isStill)
    }
}

final class FloatingIslandsView: MTKView, MTKViewDelegate {
    private struct Model {
        var layers: [ModelLayer]
        /// Fills a square view when seen from here.
        var camera: OrbitCamera
    }

    private let renderer = Renderer()
    private var models: [StarterScene: Model] = [:]
    private var islands: [LaunchLayout.Island] = []
    private var sky = SIMD4<Float>(0, 0, 0, 1)
    private let began = CACurrentMediaTime()

    init() {
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        sampleCount = Renderer.sampleCount
        colorPixelFormat = Renderer.colorFormat
        depthStencilPixelFormat = Renderer.depthFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 60
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ islands: [LaunchLayout.Island], sky color: UIColor, isStill: Bool) {
        self.islands = islands
        sky = color.components(traitCollection)
        isPaused = isStill
        enableSetNeedsDisplay = isStill
        for island in islands where models[island.scene] == nil {
            guard let project = island.scene.open() else { continue }
            var camera = OrbitCamera()
            camera.yaw = 0.55
            camera.pitch = 0.34
            camera.fit(project, space: 1)
            models[island.scene] = Model(layers: project.layers, camera: camera)
        }
        setNeedsDisplay()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0, let frame = sceneFrame(at: isPaused ? 0 : Float(CACurrentMediaTime() - began)) else { return }
        renderer?.draw(frame, in: self)
    }

    private func sceneFrame(at time: Float) -> SceneFrame? {
        guard var camera = islands.first.flatMap({ models[$0.scene]?.camera }) else { return nil }
        // Looking through a part of a much larger view keeps islands near the edge from being distorted.
        let side = max(bounds.width, bounds.height) * 1.6
        let full = CGSize(width: side, height: side)
        let area = CGRect(x: (side - bounds.width) / 2, y: (side - bounds.height) / 2, width: bounds.width, height: bounds.height)
        camera.target = .zero

        var project = Project.tileSet()
        project.layers = []
        var transforms: [UUID: simd_float4x4] = [:]
        for (index, island) in islands.enumerated() {
            guard let model = models[island.scene] else { continue }
            // Smaller islands are farther away.
            let ray = camera.ray(through: CGPoint(x: area.minX + island.center.x, y: area.minY + island.center.y), in: full)
            let distance = model.camera.distance * Float(side / island.size)
            var place = ray.point(at: distance / dot(ray.direction, -camera.back))
            let phase = time * 0.23 + Float(index) * 2.1
            place.y += sin(time * 0.8 + Float(index) * 1.7) * 0.07 * (time > 0 ? 1 : 0)
            let turn = simd_quatf(angle: time > 0 ? sin(phase) * 0.45 : 0, axis: .up)
            let matrix = simd_float4x4(translation: place, rotation: turn) * simd_float4x4(translation: -model.camera.target)
            project.layers += model.layers
            for layer in model.layers { transforms[layer.id] = matrix }
        }
        var colors = CanvasColors(traitCollection)
        colors.background = sky
        var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: colors)
        frame.layerTransforms = transforms
        frame.window = SceneWindow(area: area, in: full)
        return frame
    }
}
