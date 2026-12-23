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
    let shared: SharedSky
    let sky: Sky
    /// How much of the screen the worlds and clouds use, from the top.
    let height: CGFloat
    /// How far the sun shines in from the corner, without washing the world out.
    let glow: CGFloat
    var scroll: CGFloat = 0
    /// Lets a finger turn the world.
    var isTurnable = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCovered) private var isCovered
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let colors = Backdrop.colors(scheme)
        ZStack(alignment: .top) {
            colors[0]
            SkyCanvas(
                shared: shared, sky: sky, color: colors[0], isDark: scheme == .dark, scroll: scroll, isTurnable: isTurnable, isStill: reduceMotion, isResting: isCovered || phase != .active)
                .frame(height: height)
            // Lighter toward the horizon, where it also softens the end of the canvas.
            LinearGradient(colors: [colors[1].opacity(0), colors[1]], startPoint: .top, endPoint: .bottom)
                .padding(.top, height * 0.45)
                .allowsHitTesting(false)
            if scheme == .light {
                RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)], center: .topLeading, startRadius: 0, endRadius: glow)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }
}

/// What the tabs of the main menu have in common. There is only one canvas. It moves to the tab that is on screen and keeps its last
/// image on the way, so nothing flashes or jumps.
final class SharedSky {
    fileprivate lazy var canvas = SkyCanvasView()
    fileprivate let places = NSHashTable<SkyPlace>.weakObjects()
    /// The world above the cards changes from day to day.
    let world: StarterScene

    init() {
        let worlds: [StarterScene] = [.cottage, .island, .tower]
        world = worlds[(Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0) % worlds.count]
    }
}

private struct SkyCanvas: UIViewRepresentable {
    let shared: SharedSky
    let sky: Sky
    let color: Color
    let isDark: Bool
    let scroll: CGFloat
    let isTurnable: Bool
    /// Nothing ever moves.
    let isStill: Bool
    /// Nobody looks right now.
    let isResting: Bool

    func makeUIView(context: Context) -> SkyPlace { SkyPlace(shared) }

    func updateUIView(_ place: SkyPlace, context: Context) {
        place.isUserInteractionEnabled = isTurnable
        place.arrange = { view in
            view.sky = sky
            view.color = UIColor(color).components(view.traitCollection)
            view.scroll = scroll
            view.isStill = isStill
            view.isResting = isResting
            view.scene.isDark = isDark
            view.refresh()
        }
    }
}

/// Where a tab shows the canvas, as soon as it is on screen itself.
private final class SkyPlace: UIView {
    private let shared: SharedSky
    var arrange: ((SkyCanvasView) -> Void)? { didSet { show() } }
    private var hasCanvas: Bool { shared.canvas.superview === self }

    init(_ shared: SharedSky) {
        self.shared = shared
        super.init(frame: .zero)
        shared.places.add(self)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { take() } else if hasCanvas { shared.places.allObjects.first { $0.window != nil }?.take() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        show()
    }

    private func take() {
        addSubview(shared.canvas)
        show()
    }

    private func show() {
        guard hasCanvas, let arrange else { return }
        shared.canvas.frame = bounds
        arrange(shared.canvas)
    }
}

private final class SkyCanvasView: MTKView, MTKViewDelegate {
    var sky = Sky()
    var color = SIMD4<Float>(0, 0, 0, 1)
    var scroll: CGFloat = 0
    var isStill = false
    var isResting = false
    let scene = SkyScene()

    private let renderer = Renderer()
    private var lastTime = CACurrentMediaTime()
    /// Seconds that things have moved for. They stand still while nothing is drawn, so nothing jumps afterward.
    private var time = 0.0
    private var turn: Float = 0
    private var spin: Float = 0

    init() {
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        colorPixelFormat = Renderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 60
        // The last image is not stretched when the next tab has more sky.
        contentMode = .topLeft
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan)))
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    /// Draws all the time while something moves, and once when something has changed otherwise. Nothing moves while an editor is on top
    /// or another app is in front.
    func refresh() {
        let isVisible = window != nil && scroll < bounds.height * 2
        isPaused = isStill || isResting || !isVisible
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
            time += Double(step)
        }
        var colors = CanvasColors(traitCollection)
        (colors.background, colors.sky, colors.ground) = (color, color, color)
        let frame = scene.frame(of: sky, size: bounds.size, time: time, turn: turn, scroll: scroll, colors: colors)
        renderer?.draw(frame, detail: isStill ? .full : ImageDetail(isFine: false), in: self)
    }
}

/// Arranges worlds and clouds in space so that they appear at their places on the screen.
@MainActor
final class SkyScene {
    var isDark = false {
        didSet {
            guard isDark != oldValue else { return }
            cloud = nil
            faces = []
        }
    }

    /// A model with a camera that shows it about as large as it will be on screen. From closer up, perspective would change its size.
    private struct Model {
        static let share: CGFloat = 0.16
        /// All objects as one.
        let project: Project
        /// What the layers of each object do all the time, such as smoke that rises or a flag that waves.
        private var clips: [UUID: Clip] = [:]
        var camera: OrbitCamera

        @MainActor init?(_ scene: Project?) {
            guard let scene, case let merged = scene.merged(), let bounds = merged.withoutHaze.bounds else { return nil }
            for object in scene.objects { for layer in object.layers { clips[layer.id] = object.clips.first } }
            project = Self.joined(merged, moving: Set(scene.objects.flatMap { $0.clips.first?.tracks.map(\.target) ?? [] }))
            let middle = (bounds.min + bounds.max) / 2
            camera = SkyScene.view
            let view = CGRect(x: 0, y: 0, width: 1000, height: 1000), border = view.width * (1 - Self.share) / 2
            camera.fit(merged.withoutHaze.outerPoints([{ _ in .rest }]), around: middle, into: view.insetBy(dx: border, dy: border), of: view.size)
        }

        /// Puts everything that never moves into one layer, which is less work in every image.
        private static func joined(_ scene: Project, moving targets: Set<TrackTarget>) -> Project {
            func moves(_ layer: ModelLayer) -> Bool { ([layer.id] + scene.ancestors(ofLayer: layer.id)).contains { targets.contains(.layer($0)) } }
            var still = ModelLayer(name: ""), result = scene
            for layer in scene.layers where layer.isVisible && !moves(layer) { still.mesh.append(layer.mesh) }
            result.layers = [still] + scene.layers.filter(moves)
            return result
        }

        /// Where the layers that move are after some seconds.
        func matrices(at time: Double) -> [UUID: simd_float4x4] {
            project.layerMatrices { id in
                guard let clip = clips[id] else { return .rest }
                return clip.pose(of: .layer(id), at: (time * clip.rate).truncatingRemainder(dividingBy: Double(clip.frameCount)))
            }
        }
    }

    private static var view: OrbitCamera {
        var camera = OrbitCamera()
        camera.yaw = 0.55
        camera.pitch = 0.34
        return camera
    }

    private var worlds: [StarterScene: Model] = [:]
    private var cloud: Model?
    private var faces: [Face] = []

    func frame(of sky: Sky, size: CGSize, time: Double, turn: Float, scroll: CGFloat = 0, colors: CanvasColors) -> SceneFrame {
        for world in sky.worlds where worlds[world.scene] == nil { worlds[world.scene] = Model(world.scene.open()) }
        cloud = cloud ?? Model(Self.cloud(isDark: isDark))

        // Looking through a part of a much larger view keeps things near the edges from being distorted.
        let side = max(size.width, size.height) * 1.6
        let full = CGSize(width: side, height: side)
        let area = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        // The first world keeps its real size, because light and shadows are made for that.
        let first = sky.worlds.first, distance = (first.flatMap { worlds[$0.scene]?.camera.distance } ?? 20) * Float(Model.share * side / (first?.size ?? 200))
        var camera = Self.view
        camera.target = .zero
        camera.distance = distance

        /// Moves a model to a point on the screen and to a size there, at some depth.
        func matrix(_ model: Model, at point: CGPoint, depth: Float, size: CGFloat, turn: Float) -> simd_float4x4 {
            let ray = camera.ray(through: CGPoint(x: area.minX + point.x, y: area.minY + point.y), in: full)
            let place = ray.point(at: distance * depth / dot(ray.direction, -camera.back))
            let scale = distance * depth / model.camera.distance * Float(size / side / Model.share)
            return simd_float4x4(translation: place, rotation: simd_quatf(angle: turn, axis: .up), scale: SIMD3(repeating: scale))
                * simd_float4x4(translation: -model.camera.target)
        }

        var project = Project.tileSet()
        project.layers = []
        project.sheets.append(Self.white)
        var transforms: [UUID: simd_float4x4] = [:]
        for (index, world) in sky.worlds.enumerated() {
            guard let model = worlds[world.scene] else { continue }
            let bob = CGFloat(sin(time * 0.8 + Double(index) * 1.7)) * world.size * 0.008
            let place = matrix(model, at: CGPoint(x: world.center.x, y: world.center.y - scroll + bob), depth: 1, size: world.size, turn: turn)
            project.layers += model.project.layers
            for layer in model.project.layers { transforms[layer.id] = place }
            for (layer, matrix) in model.matrices(at: time) { transforms[layer] = place * matrix }
        }

        // Clouds are drawn like previews: they cast no shadows on the worlds.
        var corners: [Vertex] = []
        for item in sky.clouds {
            guard let cloud else { break }
            // The ones that leave on one side come back on the other.
            let way = size.width + item.size * 1.4
            let x = (item.start.x + item.size * 0.7 + item.speed * time).truncatingRemainder(dividingBy: way) - item.size * 0.7
            let place = matrix(cloud, at: CGPoint(x: x, y: item.start.y - scroll * CGFloat(0.7 / max(item.depth, 1))), depth: item.depth, size: item.size, turn: 0)
            corners += cloud.project.layers[0].mesh.vertices.map { Vertex(position: place.transform(point: $0.position)) }
        }

        var frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: colors)
        frame.layerTransforms = transforms
        frame.window = SceneWindow(area: area, in: full)
        frame.light.shadesGround = false
        frame.overlay.preview = Mesh(vertices: corners, faces: cloudFaces(sky.clouds.count))
        frame.overlay.previewOpacity = 1
        if isDark {
            for star in Self.stars {
                let glow = 0.75 + 0.25 * sin(time * (0.6 + star.strength) + star.x * 40)
                let ray = camera.ray(through: CGPoint(x: area.minX + star.x * size.width, y: area.minY + star.y * size.height - scroll * 0.12), in: full)
                frame.overlay.point(ray.point(at: distance * 3.6), SIMD4(1, 1, 1, Float((0.25 + 0.55 * star.strength) * glow)), size: Float(1.2 + 1.6 * star.strength))
            }
        }
        return frame
    }

    /// The tiles of several clouds, one after the other. Only their corners move, so this stays the same from image to image.
    private func cloudFaces(_ count: Int) -> [Face] {
        guard let mesh = cloud?.project.layers.first?.mesh else { return [] }
        if faces.count != mesh.faces.count * count {
            faces = (0..<count).flatMap { index in
                mesh.faces.map { face in
                    var face = face
                    for corner in 0..<face.count { face[corner] += index * mesh.vertices.count }
                    return face
                }
            }
        }
        return faces
    }

    /// White on top and tinted by the sky below. The snow of the tile set would look like rock up here.
    private static func cloud(isDark: Bool) -> Project? {
        guard var cloud = StarterFile.open("cloud"), let bounds = cloud.bounds else { return nil }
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
