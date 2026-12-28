import SwiftUI

/// How bright things shine and how they move: the ones that were lit last, and whatever gets lit next.
struct GlowSlider: View {
    let pixels: PixelController

    var body: some View {
        HStack(spacing: 6) {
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
            .padding(.leading, 10)
            LightMotionMenu(motion: pixels.glowMotion) { pixels.moveLight($0) }
        }
        .glassBar()
    }
}

extension LightMotion {
    static let symbol = "light.beacon.max"
}

extension LightMotion.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .flicker: "Flicker"
        case .pulse: "Pulse"
        case .blink: "Blink"
        }
    }

    var symbol: String {
        switch self {
        case .flicker: "flame"
        case .pulse: "waveform.path"
        case .blink: LightMotion.symbol
        }
    }
}

extension LightMotion.Speed {
    var title: LocalizedStringResource {
        switch self {
        case .slow: "Slow"
        case .normal: "Normal"
        case .fast: "Fast"
        }
    }
}

/// Lets a light get darker and brighter by itself. It stays open, so that people can see what each of them does.
struct LightMotionMenu: View {
    let motion: LightMotion?
    let choose: (LightMotion?) -> Void

    var body: some View {
        Menu {
            Picker("Motion", selection: Binding { motion?.kind } set: { kind in choose(kind.map { LightMotion(kind: $0, speed: motion?.speed ?? .normal) }) }) {
                Label("Steady", systemImage: "lightbulb").tag(LightMotion.Kind?.none)
                ForEach(LightMotion.Kind.allCases) { kind in Label { Text(kind.title) } icon: { Image(systemName: kind.symbol) }.tag(Optional(kind)) }
            }
            .pickerStyle(.inline)
            if let motion {
                Picker("Speed", selection: Binding { motion.speed } set: { choose(LightMotion(kind: motion.kind, speed: $0)) }) {
                    ForEach(LightMotion.Speed.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            BarSymbol(symbol: LightMotion.symbol, isOn: motion != nil)
        }
        .menuActionDismissBehavior(.disabled)
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Motion")
        .accessibilityValue(Text(motion?.kind.title ?? "Steady"))
    }
}
