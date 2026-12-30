import SwiftUI

/// Stands below an earlier state that somebody looks at. It tells when that was, leads back to the project as it is now, or goes back there for good.
struct LookBar: View {
    let history: HistoryController

    var body: some View {
        ZStack {
            if let state = history.goal {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        label(state).padding(.trailing, 10)
                        buttons(state)
                    }
                    .padding(.leading, 22)
                    .padding(.trailing, 9)
                    .frame(height: 62)
                    .glassEffect(.regular, in: .capsule)
                    VStack(spacing: 12) {
                        label(state)
                        HStack(spacing: 10) { buttons(state) }
                    }
                    .padding(14)
                    .glassEffect(.regular, in: .rect(cornerRadius: Metrics.panelRadius))
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: history.goal == nil)
    }

    private func label(_ state: ProjectHistory.State) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("You are looking at").font(.caption).foregroundStyle(.secondary)
            Group { if let time = state.time { Text(verbatim: time.nameOfMoment) } else { Text("an earlier step") } }.font(.callout.weight(.semibold).monospacedDigit())
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func buttons(_ state: ProjectHistory.State) -> some View {
        Button("Back to Now") { history.stopLooking() }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)
        Button { history.goBack() } label: {
            if let time = state.time { Text("Go Back to \(time.formatted(date: .omitted, time: .shortened))") } else { Text("Go Back There") }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        // A moment ago it was somewhere else.
        .disabled(history.look?.state != state)
    }
}

private extension Date {
    /// The time alone for today, and otherwise with the day, such as "Yesterday at 21:05".
    var nameOfMoment: String {
        guard !Calendar.current.isDateInToday(self) else { return formatted(date: .omitted, time: .shortened) }
        let formatter = DateFormatter()
        (formatter.dateStyle, formatter.timeStyle, formatter.doesRelativeDateFormatting) = (.medium, .short, true)
        return formatter.string(from: self)
    }
}

extension View {
    /// Makes room for something else without losing its place or its state.
    func goesAway(while isAway: Bool) -> some View {
        opacity(isAway ? 0 : 1).allowsHitTesting(!isAway).accessibilityHidden(isAway).animation(.easeOut(duration: 0.18), value: isAway)
    }
}
