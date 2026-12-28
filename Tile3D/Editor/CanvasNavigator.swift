import SwiftUI
import simd

/// The view compass, and a joystick when it is turned on. Export always has one beside the compass, because people move the camera there.
struct CanvasNavigator: View {
    let editor: Editor
    /// The panel of the current mode, on screen.
    var panel: CGRect?
    @State private var frame = CGRect.zero

    private var bottomInset: CGFloat { editor.canvasController?.bottomInset ?? 0 }

    /// How far the compass has to go to the side. Nil when there is no room for it.
    private var shift: CGFloat? {
        var area = frame
        area.size.height -= bottomInset
        return CompassPlace.place(in: area, beside: panel).map { area.maxX - $0.maxX }
    }

    private var movesPicture: Bool { editor.mode == .export && editor.export.isFraming }

    var body: some View {
        ZStack {
            Group {
                if let shift {
                    HStack(spacing: CompassPlace.gap) {
                        if movesPicture, CompassPlace.hasRoomForJoystick(in: frame) { joystick(CompassPlace.size) }
                        Compass(editor: editor)
                    }
                    .coversCanvas()
                    .padding(.trailing, max(editor.canvasController?.trailingInset ?? 0, shift))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: shift)
            if CanvasSettings.shared.showsJoystick, !movesPicture {
                joystick(112)
                    .coversCanvas()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .animation(.snappy(duration: 0.25), value: movesPicture)
        .padding(.bottom, bottomInset)
        .animation(.snappy(duration: 0.25), value: editor.pixels.offer == nil)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    private func joystick(_ size: CGFloat) -> some View { Joystick(isActive: Bindable(editor).movesOrbitPoint, size: size) { editor.camera.travel($0) }.transition(.opacity) }
}

/// Where the view compass is: in the corner, or beside a panel that reaches down to it.
nonisolated enum CompassPlace {
    static let size: CGFloat = 88
    static let gap: CGFloat = 8
    /// What the tools take up at the leading edge.
    private static let tools: CGFloat = 58

    /// Nil when it would cover the tools, which only happens in the smallest windows. The view turns without it as well.
    static func place(in area: CGRect, beside panel: CGRect?) -> CGRect? {
        let corner = CGRect(x: area.maxX - size, y: area.maxY - size, width: size, height: size)
        guard let panel, !panel.isEmpty, panel.insetBy(dx: -gap, dy: -gap).intersects(corner) else { return corner }
        let place = corner.offsetBy(dx: panel.minX - gap - area.maxX, dy: 0)
        return place.minX >= area.minX + tools + gap ? place : nil
    }

    /// In a narrow window, the joystick beside it would only make the picture smaller. Two fingers move that as well.
    static func hasRoomForJoystick(in area: CGRect) -> Bool { area.width >= 600 }

    /// The compass together with the joystick, which only Export has beside it.
    static func withJoystick(in area: CGRect, beside panel: CGRect?) -> CGRect? {
        place(in: area, beside: panel).map { hasRoomForJoystick(in: area) ? $0.union($0.offsetBy(dx: -gap - size, dy: 0)) : $0 }
    }
}

/// Three axes that turn with the camera. Tapping one looks along it, dragging turns the view, and two taps show everything.
private struct Compass: View {
    let editor: Editor
    private static let size = CompassPlace.size - 12, radius = size / 2 - 13

    private struct Tip: Identifiable {
        let id: Int
        let direction: SIMD3<Float>
        let color: Color
        let label: String
        let name: LocalizedStringKey
        var isPositive: Bool { id < 3 }
    }

    private static let tips = [
        Tip(id: 0, direction: .right, color: .red, label: "X", name: "Right"),
        Tip(id: 1, direction: .up, color: .green, label: "Y", name: "Top"),
        Tip(id: 2, direction: .forward, color: .blue, label: "Z", name: "Front"),
        Tip(id: 3, direction: -.right, color: .red, label: "", name: "Left"),
        Tip(id: 4, direction: -.up, color: .green, label: "", name: "Bottom"),
        Tip(id: 5, direction: -.forward, color: .blue, label: "", name: "Back")
    ]

    var body: some View {
        let camera = editor.camera, size = Self.size, radius = Self.radius
        ZStack {
            ForEach(Self.tips.sorted { dot($0.direction, camera.back) < dot($1.direction, camera.back) }) { tip in
                let x = CGFloat(dot(tip.direction, camera.right)) * radius
                let y = -CGFloat(dot(tip.direction, camera.up)) * radius
                if tip.isPositive {
                    Path { path in
                        path.move(to: CGPoint(x: size / 2, y: size / 2))
                        path.addLine(to: CGPoint(x: size / 2 + x, y: size / 2 + y))
                    }
                    .stroke(tip.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                Button { look(along: tip.direction) } label: {
                    ZStack {
                        Circle().fill(tip.isPositive ? tip.color : tip.color.opacity(0.35))
                        Text(tip.label).font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    }
                    .frame(width: tip.isPositive ? 17 : 11, height: tip.isPositive ? 17 : 11)
                    .padding(6)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tip.name))
                .offset(x: x, y: y)
            }
        }
        .frame(width: size, height: size)
        .padding(6)
        // Fingers go to the canvas, which gives back the taps.
        .allowsHitTesting(false)
        .overlay { CompassTouches(tap: tap) { editor.focus() } }
        .accessibilityAction(named: "Zoom to Fit") { editor.focus() }
    }

    /// Looks along the tip under a finger, or the one in front when there are several.
    private func tap(at point: CGPoint) {
        let camera = editor.camera, middle = CompassPlace.size / 2
        let tips = Self.tips.filter { tip in
            let place = CGPoint(x: middle + CGFloat(dot(tip.direction, camera.right)) * Self.radius, y: middle - CGFloat(dot(tip.direction, camera.up)) * Self.radius)
            return hypot(place.x - point.x, place.y - point.y) < (tip.isPositive ? 15 : 12)
        }
        if let tip = tips.max(by: { dot($0.direction, camera.back) < dot($1.direction, camera.back) }) { look(along: tip.direction) }
    }

    private func look(along direction: SIMD3<Float>) {
        editor.withCameraAnimation { camera in
            // Tapping the side that already faces you turns to the opposite one.
            let direction = dot(camera.back, direction) > 0.999 ? -direction : direction
            if abs(direction.y) > 0.9 {
                camera.pitch = direction.y * (.pi / 2 - 0.001)
                camera.yaw = (camera.yaw / (.pi / 2)).rounded() * (.pi / 2)
            } else {
                camera.pitch = 0
                camera.yaw = atan2(direction.x, direction.z)
            }
        }
    }
}

/// Takes the fingers on the compass and hands them to the canvas below. A finger there can be one of several that zoom or move the view, and the
/// others may be beside the compass.
private struct CompassTouches: UIViewRepresentable {
    let tap: (CGPoint) -> Void
    let tapTwice: () -> Void

    func makeUIView(context: Context) -> CompassTouchView { CompassTouchView() }
    func updateUIView(_ view: CompassTouchView, context: Context) { (view.tap, view.tapTwice) = (tap, tapTwice) }
}

final class CompassTouchView: UIView {
    var tap: (CGPoint) -> Void = { _ in }
    var tapTwice: () -> Void = {}
    private weak var canvas: SceneCanvasView?
    private var isLookingBelow = false
    private var lastTap = Date.distantPast

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isLookingBelow && hypot(point.x - bounds.midX, point.y - bounds.midY) < bounds.width / 2
    }

    /// A finger has come and gone. The second time in a row, everything is shown.
    func wasTapped(at point: CGPoint) {
        if lastTap.timeIntervalSinceNow > -0.35 {
            lastTap = .distantPast
            return tapTwice()
        }
        lastTap = .now
        tap(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let window, let touch = touches.first {
            isLookingBelow = true
            canvas = window.hitTest(touch.location(in: window), with: event) as? SceneCanvasView ?? canvas
            isLookingBelow = false
        }
        canvas?.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { canvas?.touchesMoved(touches, with: event) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { canvas?.touchesEnded(touches, with: event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { canvas?.touchesCancelled(touches, with: event) }
}

/// Moves the camera across the ground for as long as it is held.
private struct Joystick: View {
    @Binding var isActive: Bool
    let size: CGFloat
    let move: (SIMD2<Float>) -> Void
    @State private var offset = CGSize.zero
    private var radius: CGFloat { size * 0.32 }

    var body: some View {
        Circle()
            .fill(.primary.opacity(isActive ? 0.55 : 0.35))
            .frame(width: size * 0.4, height: size * 0.4)
            .offset(offset)
            .frame(width: size, height: size)
            .background {
                // Without these, nobody could tell what it does.
                ForEach(0..<4) { side in
                    Image(systemName: "chevron.compact.up").font(.system(size: size * 0.13, weight: .semibold)).foregroundStyle(.tertiary).offset(y: size * -0.41).rotationEffect(.degrees(Double(side) * 90))
                }
            }
            .glassEffect(.regular, in: .circle)
            .contentShape(.circle)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let length = hypot(value.translation.width, value.translation.height)
                        let scale = length > radius ? radius / length : 1
                        offset = CGSize(width: value.translation.width * scale, height: value.translation.height * scale)
                        isActive = true
                    }
                    .onEnded { _ in
                        isActive = false
                        withAnimation(.snappy(duration: 0.2)) { offset = .zero }
                    })
            .task(id: isActive) {
                var last = ContinuousClock.now
                while isActive, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(8))
                    let now = ContinuousClock.now
                    let seconds = Float((now - last) / .seconds(1))
                    last = now
                    move(SIMD2(Float(offset.width / radius), Float(-offset.height / radius)) * seconds * 0.9)
                }
            }
            .accessibilityLabel("Move Camera")
    }
}
