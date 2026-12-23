import SwiftUI

/// How bright things shine: the ones that were lit last, and whatever gets lit next.
struct GlowSlider: View {
    let pixels: PixelController

    var body: some View {
        Slider(value: Binding { pixels.glowStrength } set: { pixels.dim(to: $0) }, in: 0.1...1) {
            Text("Brightness")
        } minimumValueLabel: {
            Image(systemName: "lightbulb.min")
        } maximumValueLabel: {
            Image(systemName: "lightbulb.max")
        } onEditingChanged: { isEditing in
            if isEditing { pixels.beginDimming() } else { pixels.endDimming() }
        }
        .foregroundStyle(.secondary)
        .frame(width: 220)
        .padding(.horizontal, 10)
        .glassBar()
    }
}
