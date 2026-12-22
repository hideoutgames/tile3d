import SwiftUI

/// Places on a slider for speeds. The middle is 1, and around it small movements change little.
nonisolated enum SpeedScale {
    static let stops = [0.5, 0.75, 1, 1.25, 1.5, 2]
    private static let bend = 1.4
    /// How close the slider has to come to a stop to stay there.
    private static let reach = 0.04

    /// From -1 to 1.
    static func place(of speed: Double) -> Double {
        let power = log(speed) / log(Clip.speedRange.upperBound)
        return (power < 0 ? -1 : 1) * pow(abs(power), 1 / bend)
    }

    static func speed(at place: Double) -> Double {
        if let stop = stops.min(by: { abs(self.place(of: $0) - place) < abs(self.place(of: $1) - place) }), abs(self.place(of: stop) - place) < reach { return stop }
        let speed = pow(Clip.speedRange.upperBound, (place < 0 ? -1 : 1) * pow(abs(place), bend))
        return (speed * 100).rounded() / 100
    }

    static func title(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }
}

/// Shows how fast the clip plays, and opens the slider that changes it.
struct SpeedButton: View {
    let animation: AnimationController
    @State private var isOpen = false

    var body: some View {
        let speed = animation.shownClip.speed
        Button { isOpen = true } label: {
            Text(SpeedScale.title(speed))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(speed == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .padding(.horizontal, 8)
                .frame(minWidth: 38, minHeight: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Speed")
        .accessibilityValue(SpeedScale.title(speed))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { SpeedPanel(animation: animation).presentationCompactAdaptation(.popover) }
    }
}

private struct SpeedPanel: View {
    let animation: AnimationController
    /// Whether the clip only plays to show what the slider does.
    @State private var isShowing = false

    var body: some View {
        let clip = animation.shownClip
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(SpeedScale.title(clip.speed)).font(.title3.weight(.semibold))
                Spacer()
                Text(Duration.seconds(clip.duration), format: .units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2)))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Slider(value: Binding { SpeedScale.place(of: clip.speed) } set: { animation.setSpeed(SpeedScale.speed(at: $0)) }, in: -1...1, neutralValue: 0) {
                Text("Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill").foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: "hare.fill").foregroundStyle(.secondary)
            } onEditingChanged: { isEditing in
                if isEditing { begin() } else { animation.endSpeedDrag() }
            }
            .accessibilityValue(SpeedScale.title(clip.speed))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 330)
        .sensoryFeedback(.selection, trigger: SpeedScale.stops.contains(clip.speed) ? clip.speed : 0) { _, stop in stop != 0 }
        .onDisappear { if isShowing { animation.pause() } }
    }

    private func begin() {
        animation.beginSpeedDrag()
        guard !animation.isPlaying else { return }
        animation.play()
        isShowing = animation.isPlaying
    }
}
