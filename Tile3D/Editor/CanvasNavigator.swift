import SwiftUI
import simd

/// The view compass, and a joystick when it is turned on.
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

    var body: some View {
        ZStack {
            Group {
                if let shift {
                    Compass(editor: editor)
                        .coversCanvas()
                        .padding(.trailing, max(editor.canvasController?.trailingInset ?? 0, shift))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: shift)
            if CanvasSettings.shared.showsJoystick {
                Joystick(isActive: Bindable(editor).movesOrbitPoint) { editor.camera.travel($0) }
                    .coversCanvas()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .padding(.bottom, bottomInset)
        .animation(.snappy(duration: 0.25), value: editor.pixels.offer == nil)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

/// Where the view compass is: in the corner, or beside a panel that reaches down to it.
nonisolated enum CompassPlace {
    static let size: CGFloat = 88
    private static let gap: CGFloat = 8
    /// What the tools take up at the leading edge.
    private static let tools: CGFloat = 58

    /// Nil when it would cover the tools, which only happens in the smallest windows. The view turns without it as well.
    static func place(in area: CGRect, beside panel: CGRect?) -> CGRect? {
        let corner = CGRect(x: area.maxX - size, y: area.maxY - size, width: size, height: size)
        guard let panel, !panel.isEmpty, panel.insetBy(dx: -gap, dy: -gap).intersects(corner) else { return corner }
        let place = corner.offsetBy(dx: panel.minX - gap - area.maxX, dy: 0)
        return place.minX >= area.minX + tools + gap ? place : nil
    }
}

/// Three axes that turn with the camera. Tapping one looks along it, dragging turns the view, and two taps show everything.
private struct Compass: View {
    let editor: Editor
    private let size = CompassPlace.size - 12
    /// How much of the current drag has already turned the camera.
    @State private var turned = CGSize.zero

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
        let camera = editor.camera
        let radius = size / 2 - 13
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
        .contentShape(.circle)
        // A drag that starts on a tip turns the view instead of tapping the tip.
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    editor.camera.orbit(by: CGPoint(x: (value.translation.width - turned.width) * 2, y: (value.translation.height - turned.height) * 2))
                    turned = value.translation
                }
                .onEnded { _ in turned = .zero })
        .onTapGesture(count: 2) { editor.focus() }
        .accessibilityAction(named: "Zoom to Fit") { editor.focus() }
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

/// Moves the camera across the ground for as long as it is held.
private struct Joystick: View {
    @Binding var isActive: Bool
    let move: (SIMD2<Float>) -> Void
    @State private var offset = CGSize.zero
    private let radius: CGFloat = 36

    var body: some View {
        Circle()
            .fill(.primary.opacity(isActive ? 0.55 : 0.35))
            .frame(width: 44, height: 44)
            .offset(offset)
            .frame(width: 112, height: 112)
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
