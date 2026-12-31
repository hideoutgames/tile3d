import SwiftUI

/// Moves the camera across the ground for as long as it is held.
struct Joystick: View {
    let editor: Editor
    let size: CGFloat
    @State private var offset = CGSize.zero
    private var radius: CGFloat { size * 0.32 }
    private var isActive: Bool { editor.movesOrbitPoint }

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
                        editor.movesOrbitPoint = true
                    }
                    .onEnded { _ in
                        editor.movesOrbitPoint = false
                        withAnimation(.snappy(duration: 0.2)) { offset = .zero }
                    })
            .task(id: isActive) {
                var last = ContinuousClock.now
                while isActive, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(8))
                    let now = ContinuousClock.now, pull = SIMD2(Float(offset.width / radius), Float(-offset.height / radius))
                    editor.camera.travel(Self.way(pull, in: Float((now - last) / .seconds(1)), speed: CanvasSettings.shared.joystickSpeed))
                    last = now
                }
            }
            .accessibilityLabel("Move Camera")
    }

    /// How far it goes in some seconds, compared with how far away the model is.
    nonisolated static func way(_ pull: SIMD2<Float>, in seconds: Float, speed: Double) -> SIMD2<Float> { pull * seconds * 0.9 * Float(speed) }
}

/// The joystick of the canvas. The tools of the mode leave a place for it, and without any tools it is in the corner.
struct CanvasJoystick: View {
    let editor: Editor
    let place: Anchor<CGRect>?

    /// A flat sheet has no camera to move, and Export has a joystick of its own beside the compass while it looks through the camera.
    private var isShown: Bool {
        switch editor.mode {
        case .pixel: CanvasSettings.shared.showsJoystick && editor.pixels.paintsOnModel
        case .level: CanvasSettings.shared.showsJoystick && !editor.levels.isMapInFront
        case .export: CanvasSettings.shared.showsJoystick && !editor.export.isFraming
        case .model, .rig, .animate: CanvasSettings.shared.showsJoystick
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = ToolColumnLayout.joystick, corner = CGPoint(x: Metrics.margin, y: geometry.size.height - Metrics.margin - size)
            let frame = place.map { geometry[$0] } ?? CGRect(origin: corner, size: CGSize(width: size, height: size))
            if isShown {
                Joystick(editor: editor, size: size)
                    .coversCanvas()
                    .position(x: frame.midX, y: frame.midY)
                    .animation(.snappy(duration: 0.25), value: frame)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: isShown)
    }
}

/// How fast the joystick goes.
struct JoystickSpeed: View {
    @Bindable private var settings = CanvasSettings.shared

    var body: some View {
        Slider(value: Binding { SpeedScale.place(of: settings.joystickSpeed) } set: { settings.joystickSpeed = SpeedScale.speed(at: $0) }, in: -1...1, neutralValue: 0) {
            Text("Joystick Speed")
        } minimumValueLabel: {
            Image(systemName: "tortoise")
        } maximumValueLabel: {
            Image(systemName: "hare")
        }
        .foregroundStyle(.secondary)
        .accessibilityValue(SpeedScale.title(settings.joystickSpeed))
        .sensoryFeedback(.selection, trigger: SpeedScale.stops.contains(settings.joystickSpeed) ? settings.joystickSpeed : 0) { _, stop in stop != 0 }
    }
}

// MARK: Room

/// The tools of a mode, in the middle of the leading edge. When the joystick is turned on, they move up for it as far as they have to.
struct ToolColumn<Tools: View>: View {
    /// What bars and handles take from the bottom. The tools and the joystick stay above that.
    var below: CGFloat = 0
    /// What a bar in the middle takes from the bottom. Only a joystick beside the tools could reach it, so it stands above that.
    var beside = ToolColumnLayout.row
    /// The most that the tools ever take, so that the joystick stays where it is when some of them come and go.
    var most = CGSize.zero
    @ViewBuilder let tools: Tools

    var body: some View {
        let hasJoystick = CanvasSettings.shared.showsJoystick
        ToolColumnLayout(below: below, beside: beside, most: most, hasJoystick: hasJoystick) {
            tools
            if hasJoystick {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .anchorPreference(key: JoystickPlace.self, value: .bounds) { $0 }
                    .layoutValue(key: IsJoystick.self, value: true)
            }
        }
        .animation(.snappy(duration: 0.25), value: hasJoystick)
        .animation(.snappy(duration: 0.25), value: below)
    }
}

/// Where the tools of a mode leave room for the joystick.
struct JoystickPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

private nonisolated struct IsJoystick: LayoutValueKey {
    static let defaultValue = false
}

nonisolated struct ToolColumnLayout: Layout {
    static let joystick: CGFloat = 112
    /// Between the joystick and whatever is around it.
    static let gap: CGFloat = 12
    /// What the joystick takes from a bar that begins beside it.
    static let room = joystick + gap
    /// A bar at the bottom, with the space above it.
    static let row: CGFloat = 50 + gap

    var below: CGFloat = 0
    var beside: CGFloat = row
    var most = CGSize.zero
    var hasJoystick = false

    /// The joystick is below the tools. Only where the window is too low for both, it stands beside them.
    func frames(of tools: CGSize, in area: CGSize) -> (tools: CGRect, joystick: CGRect) {
        let most = CGSize(width: max(tools.width, most.width), height: max(tools.height, most.height))
        let isBelow = hasJoystick && most.height + Self.room + below <= area.height, taken = below + (isBelow ? Self.room : 0)
        let top = max(min((area.height - tools.height) / 2, area.height - taken - tools.height), 0)
        let place = isBelow ? CGPoint(x: 0, y: area.height - below - Self.joystick) : CGPoint(x: most.width + Self.gap, y: area.height - max(below, beside) - Self.joystick)
        return (CGRect(origin: CGPoint(x: 0, y: top), size: tools), CGRect(origin: place, size: CGSize(width: Self.joystick, height: Self.joystick)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: subviews.first?.sizeThatFits(.unspecified) ?? .zero)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tools = subviews.filter { !$0[IsJoystick.self] }.map { ($0, $0.sizeThatFits(ProposedViewSize(bounds.size))) }
        let frames = frames(of: tools.first?.1 ?? .zero, in: bounds.size)
        for (subview, size) in tools { subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + frames.tools.minY), proposal: ProposedViewSize(size)) }
        for subview in subviews where subview[IsJoystick.self] {
            subview.place(at: CGPoint(x: bounds.minX + frames.joystick.minX, y: bounds.minY + frames.joystick.minY), proposal: ProposedViewSize(frames.joystick.size))
        }
    }
}
