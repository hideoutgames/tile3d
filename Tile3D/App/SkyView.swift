import MetalKit
import SwiftUI
import simd

/// What floats in the sky behind the projects, in points from the top left.
nonisolated struct Sky: Equatable {
    struct World: Equatable {
        var scene: StarterScene
        var center: CGPoint
        /// The longer side on screen.
        var size: CGFloat
    }

    struct Cloud: Equatable {
        var start: CGPoint
        var size: CGFloat
        /// Points per second.
        var speed: CGFloat
        /// How far away it is, compared to the worlds. Everything above 1 is behind them.
        var depth: Float
    }

    var worlds: [World] = []
    var clouds: [Cloud] = []
}

/// The sky behind the main menu. It is drawn by the canvas renderer, so its worlds look the way they do while people build.
struct SkyView: View {
    let sky: Sky
    /// How much of the screen the worlds and clouds use, from the top.
    let height: CGFloat
    var scroll: CGFloat = 0
    /// Lets a finger turn the world.
    var isTurnable = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colors = Backdrop.colors(scheme)
        ZStack(alignment: .top) {
            colors[0]
            SkyCanvas(sky: sky, color: colors[0], isDark: scheme == .dark, scroll: scroll, isTurnable: isTurnable, isStill: reduceMotion)
                .frame(height: height)
            // Lighter toward the horizon, where it also softens the end of the canvas.
            LinearGradient(colors: [colors[1].opacity(0), colors[1]], startPoint: .top, endPoint: .bottom)
                .padding(.top, height * 0.45)
                .allowsHitTesting(false)
            if scheme == .light {
                RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)], center: .topLeading, startRadius: 0, endRadius: 620)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct SkyCanvas: UIViewRepresentable {
    let sky: Sky
    let color: Color
    let isDark: Bool
    let scroll: CGFloat
    let isTurnable: Bool
    let isStill: Bool

    func makeUIView(context: Context) -> SkyCanvasView { SkyCanvasView() }

    func updateUIView(_ view: SkyCanvasView, context: Context) {
        view.sky = sky
        view.color = UIColor(color).components(view.traitCollection)
        view.scroll = scroll
        view.isStill = isStill
        view.isUserInteractionEnabled = isTurnable
        view.scene.isDark = isDark
        view.refresh()
    }
}

private final class SkyCanvasView: MTKView, MTKViewDelegate {
    var sky = Sky()
    var color = SIMD4<Float>(0, 0, 0, 1)
    var scroll: CGFloat = 0
    var isStill = false
    let scene = SkyScene()

    private let renderer = Renderer()
    private let began = CACurrentMediaTime()
    private var lastTime = CACurrentMediaTime()
    private var turn: Float = 0
    private var spin: Float = 0

    init() {
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        sampleCount = Renderer.sampleCount
        colorPixelFormat = Renderer.colorFormat
        depthStencilPixelFormat = Renderer.depthFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 60
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan)))
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    /// Draws all the time while something moves, and once when everything rests. Nothing is drawn while an editor is on top.
    func refresh() {
        let isVisible = window != nil && scroll < bounds.height * 2
        isPaused = isStill || !isVisible
        enableSetNeedsDisplay = isPaused
        if isVisible { setNeedsDisplay() }
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        let moved = Float(recognizer.translation(in: self).x)
        recognizer.setTranslation(.zero, in: self)
        turn += moved * 0.008
        spin = recognizer.state == .ended ? Float(recognizer.velocity(in: self).x) * 0.008 : 0
        if isPaused { setNeedsDisplay() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let now = CACurrentMediaTime(), step = Float(min(now - lastTime, 0.1))
        lastTime = now
        if !isStill {
            // A push from a finger fades until the world turns at its own pace again.
            spin *= pow(0.12, step)
            turn += (0.11 + spin) * step
        }
        var colors = CanvasColors(traitCollection)
        colors.background = color
        renderer?.draw(scene.frame(of: sky, size: bounds.size, time: isStill ? 0 : now - began, turn: turn, scroll: scroll, colors: colors), in: self)
    }
}

/// Arranges worlds and clouds in space so that they appear at their places on the screen.
@MainActor
final class SkyScene {
    var isDark = false { didSet { if isDark != oldValue { clouds = [] } } }

    /// A model with the camera that lets it fill a square view.
    private struct Model {
        var layers: [ModelLayer]
        var camera: OrbitCamera

        @MainActor init?(_ project: Project?) {
            guard let project else { return nil }
            layers = project.layers
            camera = SkyScene.view
            camera.fit(project, space: 1)
        }
    }

    private static let distance: Float = 40
    private static var view: OrbitCamera {
        var camera = OrbitCamera()
        camera.yaw = 0.55
        camera.pitch = 0.34
        return camera
    }

    private var worlds: [StarterScene: Model] = [:]
    private var clouds: [Model] = []

    func frame(of sky: Sky, size: CGSize, time: Double, turn: Float, scroll: CGFloat = 0, colors: CanvasColors) -> SceneFrame {
        load(sky)
        // Looking through a part of a much larger view keeps things near the edges from being distorted.
        let side = max(size.width, size.height) * 1.6
        let full = CGSize(width: side, height: side)
        let area = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        var camera = Self.view
        camera.target = .zero
        camera.distance = Self.distance

        func place(_ point: CGPoint, _ depth: Float) -> SIMD3<Float> {
            let ray = camera.ray(through: CGPoint(x: area.minX + point.x, y: area.minY + point.y), in: full)
            return ray.point(at: Self.distance * depth / dot(ray.direction, -camera.back))
        }

        var project = Project.tileSet()
        project.layers = []
        project.sheets.append(Self.white)
        var transforms: [UUID: simd_float4x4] = [:]
        func add(_ model: Model, at place: SIMD3<Float>, depth: Float, size: CGFloat, turn: Float) {
            let scale = Self.distance * depth / model.camera.distance * Float(size / side)
            let matrix = simd_float4x4(translation: place, rotation: simd_quatf(angle: turn, axis: .up), scale: SIMD3(repeating: scale))
                * simd_float4x4(translation: -model.camera.target)
            project.layers += model.layers
            for layer in model.layers { transforms[layer.id] = matrix }
        }

        for (index, world) in sky.worlds.enumerated() {
            guard let model = worlds[world.scene] else { continue }
            let bob = CGFloat(sin(time * 0.8 + Double(index) * 1.7)) * world.size * 0.008
            add(model, at: place(CGPoint(x: world.center.x, y: world.center.y - scroll + bob), 1), depth: 1, size: world.size, turn: turn)
        }
        for (cloud, model) in zip(sky.clouds, clouds) {
            // Clouds that leave on one side come back on the other.
            let way = size.width + cloud.size * 1.4
            let x = (cloud.start.x + cloud.size * 0.7 + cloud.speed * time).truncatingRemainder(dividingBy: way)
            let shift = scroll * CGFloat(0.7 / max(cloud.depth, 1))
            add(model, at: place(CGPoint(x: x - cloud.size * 0.7, y: cloud.start.y - shift), cloud.depth), depth: cloud.depth, size: cloud.size, turn: 0)
        }

        var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: colors)
        frame.layerTransforms = transforms
        frame.window = SceneWindow(area: area, in: full)
        if isDark {
            for star in Self.stars {
                let glow = 0.75 + 0.25 * sin(time * (0.6 + star.strength) + star.x * 40)
                let point = CGPoint(x: star.x * size.width, y: star.y * size.height - scroll * 0.12)
                frame.overlay.point(place(point, 8), SIMD4(1, 1, 1, Float((0.25 + 0.55 * star.strength) * glow)), size: Float(1.2 + 1.6 * star.strength))
            }
        }
        return frame
    }

    private func load(_ sky: Sky) {
        for world in sky.worlds where worlds[world.scene] == nil { worlds[world.scene] = Model(world.scene.open()) }
        guard clouds.count < sky.clouds.count, let cloud = Model(Self.cloud(isDark: isDark)) else { return }
        clouds = sky.clouds.map { _ in
            // The renderer keeps meshes by layer, so every cloud needs a layer of its own.
            var copy = cloud
            for layer in copy.layers.indices { copy.layers[layer].id = UUID() }
            return copy
        }
    }

    /// White on top and tinted by the sky below. The snow of the tile set would look like rock up here.
    private static func cloud(isDark: Bool) -> Project? {
        guard var cloud = StarterObject.cloud.open(), let bounds = cloud.bounds else { return nil }
        let top = isDark ? SIMD3<Float>(116, 128, 186) : SIMD3(255, 255, 255), bottom = isDark ? SIMD3<Float>(72, 82, 138) : SIMD3(190, 214, 240)
        for layer in cloud.layers.indices {
            let mesh = cloud.layers[layer].mesh
            for index in mesh.faces.indices {
                cloud.layers[layer].mesh.update(face: index) { face in
                    face.sheet = white.id
                    for corner in 0..<face.count {
                        let height = (mesh.position(face[corner]).y - bounds.min.y) / (bounds.max.y - bounds.min.y)
                        let color = simd_mix(bottom, top, SIMD3(repeating: min(height * 1.6, 1)))
                        face.setTint(RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255), at: corner)
                    }
                }
            }
        }
        return cloud
    }

    private static let white = Sheet(name: "", image: PixelImage(width: 128, height: 256, fill: .white), tileSize: 16)

    private static let stars: [(x: Double, y: Double, strength: Double)] = {
        var seed: UInt64 = 77
        func random() -> Double {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Double(seed % 10_000) / 10_000
        }
        return (0..<70).map { _ in (random(), random(), random()) }
    }()
}
