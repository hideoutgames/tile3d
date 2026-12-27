import MetalKit
import SwiftUI
import simd

/// A body in the corner of a room. The walls and the floor show the pictures that it was made from, the way its shadows would fall, and in red
/// what of them it does not have. The room turns by itself until somebody turns it.
struct CarvingRoom: UIViewRepresentable {
    let model: CarvedModel
    /// The side that somebody chooses a picture for.
    let side: ViewSide
    let pixelsPerUnit: Int
    @Environment(\.accessibilityReduceMotion) private var isStill

    func makeUIView(context: Context) -> CarvingRoomView { CarvingRoomView() }
    func updateUIView(_ view: CarvingRoomView, context: Context) { view.show(self, isStill: isStill) }
}

final class CarvingRoomView: MTKView, MTKViewDelegate {
    private let renderer = Renderer()
    private var room: CarvingRoom?
    /// The body alone. It stays the same for as long as its pictures do, so that nothing has to be built again for every image.
    private var scene: Project?
    private var pictures: [ViewSide: any MTLTexture] = [:]
    private var camera = OrbitCamera(yaw: 0.6, pitch: 0.42)
    private var lastTime: CFTimeInterval?

    /// How far it turns in a second. Once around takes about twenty of them.
    private static let speed: Float = 0.3

    init() {
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        colorPixelFormat = Renderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(turn)))
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Preview")
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CarvingRoomView, _) in view.setNeedsDisplay() }
        turnsByItself = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private var turnsByItself: Bool {
        get { !isPaused }
        set { (isPaused, enableSetNeedsDisplay, lastTime) = (!newValue, !newValue, nil) }
    }

    func show(_ room: CarvingRoom, isStill: Bool) {
        if self.room?.model.revision != room.model.revision {
            scene = Project(sprite: room.model.mesh, on: room.model.sheets, pixelsPerUnit: room.pixelsPerUnit)
            pictures = Dictionary(uniqueKeysWithValues: ViewSide.allCases.compactMap { side in room.model.picture(of: side, opacity: 130).flatMap(texture).map { (side, $0) } })
            // Whoever has turned it to look at something goes on looking there while the depth changes.
            if self.room?.model.views != room.model.views { turnsByItself = !isStill }
        }
        self.room = room
        setNeedsDisplay()
    }

    private func texture(of picture: PixelImage) -> (any MTLTexture)? {
        var picture = picture
        // The colors of a picture in the scene are already multiplied with their alpha.
        picture.edit { pixels in
            for index in pixels.indices {
                let color = pixels[index], alpha = Int(color.a)
                pixels[index] = RGBA(r: UInt8(Int(color.r) * alpha / 255), g: UInt8(Int(color.g) * alpha / 255), b: UInt8(Int(color.b) * alpha / 255), a: color.a)
            }
        }
        return device.flatMap { try? MTKTextureLoader(device: $0).newTexture(cgImage: picture.cgImage, options: [.SRGB: false]) }
    }

    @objc private func turn(_ gesture: UIPanGestureRecognizer) {
        if turnsByItself { turnsByItself = false }
        camera.orbit(by: gesture.translation(in: self))
        // The floor is only a picture, and nothing can be seen from below it.
        camera.pitch = max(camera.pitch, 0.05)
        gesture.setTranslation(.zero, in: self)
        setNeedsDisplay()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0, let room, let scene else { return }
        let now = CACurrentMediaTime()
        if turnsByItself, let lastTime { camera.yaw += Float(min(now - lastTime, 0.1)) * Self.speed }
        lastTime = now
        renderer?.draw(frame(of: room, scene), in: self)
    }

    /// Where the walls stand: behind the body, wherever somebody looks from.
    private func walls(around extent: SIMD3<Float>, from yaw: Float) -> (left: Float, back: Float) {
        let gap = max(extent.x, extent.z) * 0.3, left = -extent.x / 2 - gap, back = -extent.z / 2 - gap
        return (sin(yaw) < 0 ? -left : left, cos(yaw) < 0 ? -back : back)
    }

    /// The corners of the body and of the walls from all around, turned to where somebody looks from right now. The room stays at the same
    /// distance that way while it turns.
    private func corners(around extent: SIMD3<Float>) -> [SIMD3<Float>] {
        let half = extent / 2
        return stride(from: Float(0), to: 2 * .pi, by: .pi / 12).flatMap { yaw -> [SIMD3<Float>] in
            let (left, back) = walls(around: extent, from: yaw), turn = simd_quatf(angle: camera.yaw - yaw, axis: .up)
            let places = [-1, 1].flatMap { sign in [SIMD2(sign * half.x, -half.z), SIMD2(sign * half.x, half.z), SIMD2(sign * half.x, back), SIMD2(left, sign * half.z)] }
            return places.flatMap { place in [0, extent.y].map { turn.act(SIMD3(place.x, $0, place.y)) } }
        }
    }

    private func frame(of room: CarvingRoom, _ scene: Project) -> SceneFrame {
        let model = room.model, pixel = 1 / Float(room.pixelsPerUnit), extent = model.extent * pixel
        camera.offset = .zero
        camera.fit(corners(around: extent), around: SIMD3(0, extent.y / 2, 0), into: CGRect(origin: .zero, size: bounds.size).insetBy(dx: 14, dy: 14), of: bounds.size)
        var frame = SceneFrame(project: scene, camera: camera, plane: WorkPlane(), colors: CanvasColors(traitCollection))
        let (left, back) = walls(around: extent, from: camera.yaw)
        for side in ViewSide.allCases {
            let isTurned = model.views[side]?.isTurned == true, place = model.place(of: side).map { ($0.low * pixel, $0.high * pixel) }
            let (low, high) = place ?? (SIMD3(-extent.x / 2, 0, -extent.z / 2), SIMD3(extent.x / 2, extent.y, extent.z / 2))
            let stand = switch side {
            case .front: PictureStand(right: .right, up: .up, foot: SIMD3((low.x + high.x) / 2, 0, back), size: SIMD2(high.x - low.x, high.y - low.y))
            case .side: PictureStand(right: isTurned ? -.forward : .forward, up: .up, foot: SIMD3(left, 0, (low.z + high.z) / 2), size: SIMD2(high.z - low.z, high.y - low.y))
            case .top: PictureStand(
                right: isTurned ? -.right : .right, up: isTurned ? .forward : -.forward, foot: SIMD3((low.x + high.x) / 2, 0, isTurned ? low.z : high.z),
                size: SIMD2(high.x - low.x, high.z - low.z))
            }
            if let picture = pictures[side] { frame.references.append(StandingPicture(stand: stand, texture: picture, opacity: 1, hasHardPixels: true)) }
            let isNext = side == room.side
            frame.overlay.outline(stand.corners, isNext ? UIColor.tintColor.components(traitCollection) : frame.colors.label.opacity(0.18), width: isNext ? 2.5 : 1.5)
        }
        return frame
    }
}
