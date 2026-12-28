import SwiftUI

/// What can be done with the light in hand, at the bottom where the tools are otherwise.
struct LightControls: View {
    let editor: Editor
    @State private var size = CGSize(width: 420, height: 50)
    private var lights: LightController { editor.lights }

    /// Whatever people choose to go on with the model.
    private var choices: [AnyHashable] {
        [editor.modeling.tool, editor.pixels.tool, editor.rigging.tool, editor.animation.tool, editor.activeLayer?.id, editor.activeSheet?.id, editor.modeling.brush.area,
         editor.references.selection]
    }

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin, place = editor.references.layout.bottomBar(size).offsetBy(dx: -origin.x, dy: -origin.y)
            if let light = lights.adjusted, !editor.hidesTools {
                LightBar(lights: lights, light: light, isNarrow: editor.references.layout.area.width < 620)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .position(x: place.midX, y: place.midY)
                    // Nothing gets in the way while a finger moves the light.
                    .opacity(lights.grip == nil ? 1 : 0)
                    .allowsHitTesting(lights.grip == nil)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.2), value: lights.adjusted?.id)
        .animation(.snappy(duration: 0.25), value: lights.adjusted?.cone == nil)
        .animation(.easeOut(duration: 0.15), value: lights.grip == nil)
        .onChange(of: choices) { _ = lights.putAway() }
        // A render shows best what a light does, so it stays in hand on the way there and back.
        .onChange(of: lights.canShow) { if !lights.canShow { _ = lights.putAway() } }
    }
}

private struct LightBar: View {
    let lights: LightController
    let light: RenderLight
    /// There is no room for long sliders.
    let isNarrow: Bool

    /// A share from 0 to 1 for something that people double rather than add to.
    private func share(_ value: WritableKeyPath<RenderLight, Float>, in range: ClosedRange<Float>) -> Binding<Double> {
        let low = log2(range.lowerBound), high = log2(range.upperBound)
        return Binding { Double((log2(light[keyPath: value]) - low) / (high - low)) } set: { place in
            lights.update(light.id) { $0[keyPath: value] = pow(2, low + Float(place) * (high - low)) }
        }
    }

    private func edit(_ isEditing: Bool) { if isEditing { lights.editor.beginChange(.light) } else { lights.editor.endChange() } }

    var body: some View {
        HStack(spacing: 2) {
            ColorWell("Color", color: Binding { light.color } set: { lights.recolor(light.id, $0) }).padding(.leading, 8)
            HStack(spacing: 8) {
                Image(systemName: "sun.min").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: share(\.reach, in: RenderLight.reaches), in: 0...1) { Text("Brightness") } onEditingChanged: { wholePull($0, edit) }.frame(width: isNarrow ? 90 : 150)
                Image(systemName: "sun.max").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            BarButton(title: "Spotlight", symbol: "flashlight.on.fill", isOn: light.cone != nil) { lights.setCone(light.id, light.cone == nil) }
            if light.cone != nil {
                HStack(spacing: 8) {
                    Slider(value: Binding { light.cone ?? 60 } set: { cone in lights.update(light.id) { $0.cone = cone } }, in: RenderLight.cones) { Text("Width") } onEditingChanged: { wholePull($0, edit) }
                        .frame(width: isNarrow ? 60 : 100)
                }
                .padding(.horizontal, 10)
                .transition(.opacity)
            }
            LightMotionMenu(motion: light.motion) { motion in lights.update(light.id) { $0.motion = motion } }
            Menu { LightMenu(lights: lights, light: light) } label: { BarSymbol(symbol: "ellipsis") }
                .accessibilityLabel("More")
            BarButton(title: "Done", symbol: "checkmark", isOn: true) { _ = lights.putAway() }.keyboardShortcut(.defaultAction)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .glassBar()
        // It would run away from itself.
        .transformPreference(CanvasCover.self) { $0 = CanvasCover.defaultValue }
    }
}

/// What else can be done with a light, at its controls and at its row in the Scene panel.
struct LightMenu: View {
    let lights: LightController
    let light: RenderLight
    /// Only its row has a place to type a name.
    var rename: (() -> Void)?

    var body: some View {
        Button("Focus", systemImage: "camera") { lights.focus(on: light.id) }
        if let rename { Button("Rename", systemImage: "pencil", action: rename) }
        Button("Duplicate", systemImage: "plus.square.on.square") { lights.duplicate(light.id) }
        Button("Delete", systemImage: "trash", role: .destructive) { lights.delete(light.id) }
    }
}
