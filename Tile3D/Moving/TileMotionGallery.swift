import SwiftUI

extension TileMotion {
    var title: LocalizedStringResource {
        switch self {
        case .flow: "Flow"
        case .ripple: "Ripple"
        case .flicker: "Flicker"
        case .sway: "Sway"
        case .pulse: "Pulse"
        case .twinkle: "Twinkle"
        }
    }
}

extension TileWay {
    var title: LocalizedStringResource {
        switch self {
        case .right: "Right"
        case .down: "Down"
        case .left: "Left"
        case .up: "Up"
        }
    }
}

/// Shows whether a tile moves, and opens the gallery that lets it.
struct TileMotionButton: View {
    let editor: Editor
    /// The chosen piece of the active sheet, in pixels.
    let area: PixelRect?
    /// Where the arrow is. In the Tiles panel, the gallery covers the sheet that way and leaves the model in sight.
    var edge = SwiftUI.Edge.bottom
    @State private var trial: TileMotionTrial?

    var body: some View {
        let isMoving = trial.map { $0.tile != nil } ?? (area.flatMap { editor.activeSheet?.picture(at: $0) } != nil)
        BarButton(title: "Motion", symbol: "water.waves", isOn: isMoving) { trial = area.flatMap { TileMotionTrial(editor, area: $0) } }
            .needs(area == nil ? "Select one tile at a time" : nil)
            .popover(isPresented: Binding { trial != nil } set: { if !$0 { close() } }, arrowEdge: edge) {
                if let trial { TileMotionGallery(trial: trial, close: close).presentationCompactAdaptation(.popover) }
            }
    }

    private func close() {
        trial?.finish()
        trial = nil
    }
}

/// Ready made motion, shown on the tile itself. It stays open, so that people can try one after another and see each of them on the model.
struct TileMotionGallery: View {
    let trial: TileMotionTrial
    let close: () -> Void
    /// Nothing would happen on the model otherwise, and nobody would know why.
    @State private var showsSwitch = !CanvasSettings.shared.movesTiles

    var body: some View {
        VStack(spacing: 16) {
            if !trial.row.isEmpty { TurnsCard(trial: trial) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(CardSize.side), spacing: CardSize.gap), count: 4), spacing: 14) {
                card(.none, "None")
                ForEach(TileMotion.allCases) { card(.ready($0), $0.title) }
                drawCard
            }
            MotionControls(trial: trial)
            if showsSwitch { Toggle("Moving Tiles", isOn: Bindable(CanvasSettings.shared).movesTiles).frame(width: CardSize.width) }
        }
        .padding(18)
        .fixedSize()
        .sensoryFeedback(.selection, trigger: trial.choice)
        .task { await trial.load() }
        .onDisappear { trial.finish() }
    }

    private func card(_ choice: TileMotionTrial.Choice, _ title: LocalizedStringResource) -> some View {
        TileCard(title: title, isChosen: trial.choice == choice) { trial.choose(choice) } picture: {
            MovingPicture(pictures: trial.pictures[choice] ?? [], rate: trial.rate(of: choice), repeats: trial.isWhole)
        }
    }

    /// Whoever has drawn pictures before gets them back here first.
    private var drawCard: some View {
        TileCard(title: "Draw", isChosen: trial.choice == .own) {
            if trial.own != nil, trial.choice != .own { return trial.choose(.own) }
            trial.draw()
            close()
        } picture: {
            if let own = trial.own {
                MovingPicture(pictures: trial.pictures[.own] ?? [], rate: trial.rate(of: .own), swings: own.swings, repeats: trial.isWhole)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .tint).padding(4)
                    }
            } else {
                Image(systemName: "pencil.and.scribble").font(.system(size: 27, weight: .medium)).foregroundStyle(.tint)
            }
        }
        .accessibilityLabel("Draw Pictures")
    }
}

private enum CardSize {
    static let side: CGFloat = 72
    static let gap: CGFloat = 12
    static let radius: CGFloat = 16
    static let width = 4 * side + 3 * gap
}

/// A square picture with a name, one of which is chosen.
private struct TileCard<Picture: View>: View {
    let title: LocalizedStringResource
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                picture
                    .frame(width: CardSize.side, height: CardSize.side)
                    .background(.fill.tertiary)
                    .clipShape(.rect(cornerRadius: CardSize.radius))
                    .ring(isChosen)
                Text(title)
                    .font(.caption.weight(isChosen ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: CardSize.radius))
        .hoverEffect(.lift)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Several tiles that have been chosen together, and what they look like as one that moves.
private struct TurnsCard: View {
    let trial: TileMotionTrial

    var body: some View {
        let pictures = trial.pictures[.turns] ?? [], isChosen = trial.choice == .turns
        Button { trial.choose(.turns) } label: {
            HStack(spacing: 14) {
                MovingPicture(pictures: pictures, rate: trial.rate(of: .turns), swings: isChosen && trial.swings, repeats: trial.isWhole)
                    .frame(width: CardSize.side, height: CardSize.side)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Play in Turn")
                        .font(.callout.weight(isChosen ? .bold : .medium))
                    HStack(spacing: 4) {
                        ForEach(pictures.prefix(8).indices, id: \.self) { index in
                            Image(decorative: pictures[index].cgImage, scale: 1)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                                .clipShape(.rect(cornerRadius: 5))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .background(.fill.tertiary)
            .clipShape(.rect(cornerRadius: CardSize.radius))
            .ring(isChosen)
            .contentShape(.rect(cornerRadius: CardSize.radius))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Play in Turn")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

private extension View {
    /// Goes around a card without taking any room.
    func ring(_ isChosen: Bool) -> some View {
        overlay { RoundedRectangle(cornerRadius: CardSize.radius).strokeBorder(.primary.opacity(0.1)) }
            .overlay { if isChosen { RoundedRectangle(cornerRadius: CardSize.radius + 3.5).strokeBorder(.tint, lineWidth: 2.5).padding(-4.5) } }
    }
}

/// An arrow that shows where a flow goes. Every tap turns both a quarter further.
private struct WayButton: View {
    let trial: TileMotionTrial
    @State private var turns: Int

    init(trial: TileMotionTrial) {
        self.trial = trial
        turns = TileWay.allCases.firstIndex(of: trial.flow) ?? 0
    }

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { turns += 1 }
            trial.flow = TileWay.allCases[turns % TileWay.allCases.count]
        } label: {
            BarSymbol(symbol: "arrow.right").rotationEffect(.degrees(Double(turns) * 90))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Direction")
        .accessibilityValue(trial.flow.title)
        .sensoryFeedback(.selection, trigger: turns)
    }
}

/// How fast a tile moves, and where a flow goes.
private struct MotionControls: View {
    @Bindable var trial: TileMotionTrial

    var body: some View {
        let choice = trial.choice
        HStack(spacing: 12) {
            if choice == .ready(.flow) {
                WayButton(trial: trial)
            } else if choice == .turns || choice == .own {
                BarButton(title: "Back and Forth", symbol: "arrow.left.and.right", isOn: trial.swings) { trial.swings.toggle() }
            }
            Slider(value: Binding { SpeedScale.place(of: trial.speed) } set: { trial.speed = SpeedScale.speed(at: $0) }, in: -1...1, neutralValue: 0) {
                Text("Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill").foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: "hare.fill").foregroundStyle(.secondary)
            }
            .accessibilityValue(SpeedScale.title(trial.speed))
            .disabled(choice == .none)
        }
        .frame(width: CardSize.width, height: 40)
        .animation(.snappy(duration: 0.2), value: choice)
        .sensoryFeedback(.selection, trigger: SpeedScale.stops.contains(trial.speed) ? trial.speed : 0) { _, stop in stop != 0 }
    }
}
