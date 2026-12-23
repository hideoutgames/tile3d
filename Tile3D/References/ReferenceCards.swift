import SwiftUI

/// The cards on the canvas. They lie below all tools and panels.
struct ReferenceCards: View {
    let editor: Editor
    private var references: ReferenceController { editor.references }

    var body: some View {
        GeometryReader { geometry in
            let edges = geometry.safeAreaInsets, frame = geometry.frame(in: .global)
            ZStack {
                // Without knowing yet what is in the way, cards would jump right after a project has opened.
                if references.isShown, references.layout.area.width > 0, !references.layout.covers.isEmpty || editor.hidesTools {
                    if references.waiting > 0 {
                        let others = references.cards.map(references.frame(of:)), place = references.layout.first(for: WaitingCard.reference, around: others)
                        WaitingCard()
                            .frame(width: place.width, height: place.height)
                            .position(x: place.midX - frame.minX, y: place.midY - frame.minY)
                    }
                    ForEach(references.cards) { card in
                        let place = references.frame(of: card).offsetBy(dx: -frame.minX, dy: -frame.minY)
                        CardView(references: references, card: card, picture: references.picture(of: card), isSelected: references.selection == card.id)
                            .frame(width: place.width + 2 * CardCanvasView.margin, height: place.height + 2 * CardCanvasView.margin)
                            .position(x: place.midX, y: place.midY)
                            .zIndex(references.held?.id == card.id ? 1 : 0)
                            // It is there at once and fades in by itself, because views that fade in like this take no touches yet.
                            .transition(.asymmetric(insertion: .identity, removal: .scale(scale: 0.9).combined(with: .opacity)))
                    }
                }
            }
            .animation(.snappy(duration: 0.28), value: references.layout)
            .animation(.snappy(duration: 0.25), value: references.isShown)
            .onChange(of: Room(frame: frame, edges: edges), initial: true) { _, room in
                references.layout.window = CGSize(width: frame.width + edges.leading + edges.trailing, height: frame.height + edges.top + edges.bottom)
                references.layout.area = room.area
            }
        }
    }

    /// The part of the window without the bars of the system.
    private struct Room: Equatable {
        var frame: CGRect
        var edges: EdgeInsets

        var area: CGRect {
            // In a narrow window the modes have a row of their own below the bar.
            let top: CGFloat = PixelStage.isNarrow(frame.width) ? 66 : 8
            return CGRect(
                x: frame.minX + Metrics.margin, y: frame.minY + top, width: max(frame.width - 2 * Metrics.margin, 0), height: max(frame.height - top - Metrics.margin, 0))
        }
    }
}

/// Keeps a place for a picture that takes a while, for example because it has to come from iCloud first.
private struct WaitingCard: View {
    @State private var isShown = false

    static let reference = {
        var reference = Reference(width: 1, height: 1)
        reference.size = 0.16
        return reference
    }()

    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .opacity(isShown ? 1 : 0)
            .task {
                // Most pictures are there before anybody could wonder.
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(.easeOut(duration: 0.25)) { isShown = true }
            }
    }
}

// MARK: Controls

/// What can be done with the picture in hand: right next to a card, or at the bottom for one in the scene.
struct ReferenceControls: View {
    let editor: Editor
    @State private var size = CGSize(width: 380, height: 50)
    private var references: ReferenceController { editor.references }

    /// Nothing gets in the way while a finger moves the picture.
    private var isMoving: Bool { references.held != nil || references.grip != nil }

    /// Whatever people choose to go on with the model.
    private var choices: [AnyHashable] {
        [editor.modeling.tool, editor.pixels.tool, editor.rigging.tool, editor.animation.tool, editor.activeLayer?.id, editor.activeSheet?.id,
         editor.modeling.brush.area, editor.pixels.color]
    }

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin, layout = references.layout
            if references.isShown, let picture = references[references.selection], picture.stand == nil || references.adjusted != nil {
                let place = (picture.stand == nil ? layout.bar(size, for: references.frame(of: picture)) : layout.bottomBar(size)).offsetBy(dx: -origin.x, dy: -origin.y)
                ReferenceBar(references: references, picture: picture)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .position(x: place.midX, y: place.midY)
                    .opacity(isMoving ? 0 : 1)
                    .allowsHitTesting(!isMoving)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.28), value: references.layout)
        .animation(.snappy(duration: 0.2), value: references.selection)
        .animation(.easeOut(duration: 0.15), value: isMoving)
        .modifier(ReferencePickers(references: references))
        .onChange(of: editor.mode) { _ = references.putAway() }
        .onChange(of: editor.hidesTools) { _ = references.putAway() }
        .onChange(of: editor.changeCount) { _ = references.putAway() }
        // The model may take another tool when it comes to the front, and nobody has chosen that.
        .onChange(of: Choice(all: choices, isOnModel: editor.pixels.paintsOnModel)) { if $0.isOnModel == $1.isOnModel { _ = references.putAway() } }
    }
}

private struct Choice: Equatable {
    var all: [AnyHashable]
    var isOnModel: Bool
}

private struct ReferenceBar: View {
    let references: ReferenceController
    let picture: Reference

    /// In a very narrow window there is no room for words.
    private var isNarrow: Bool { references.layout.area.width < 480 }
    private var opacity: Binding<Double> { Binding { picture.opacity } set: { value in references.update(picture.id) { $0.opacity = value } } }

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 10) {
                Image(systemName: "circle.lefthalf.filled").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
                // A picture that nobody can see would be lost.
                Slider(value: opacity, in: 0.15...1) { Text("Opacity") }.frame(width: isNarrow ? 70 : 120)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            if references.canStand {
                SceneSwitch(isOn: picture.stand != nil, hidesWord: isNarrow) {
                    if picture.stand == nil { references.placeInScene(picture.id) } else { references.takeOut(picture.id) }
                }
            }
            Menu { ReferenceSources(references: references) } label: { BarSymbol(symbol: "plus") }
                .accessibilityLabel("Add Picture")
            Menu { ReferenceMenu(references: references, picture: picture) } label: { BarSymbol(symbol: "ellipsis") }
                .accessibilityLabel("More")
            // A card is out of hand as soon as somebody touches anything else, but pictures in the scene fill most of the canvas.
            if picture.stand != nil {
                BarButton(title: "Done", symbol: "checkmark", isOn: true) { _ = references.putAway() }.keyboardShortcut(.defaultAction)
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .glassBar()
        // It would run away from itself.
        .transformPreference(CanvasCover.self) { $0 = CanvasCover.defaultValue }
    }
}

/// What else can be done with the picture in hand, at its controls and at its row in the Scene panel.
struct ReferenceMenu: View {
    let references: ReferenceController
    let picture: Reference

    var body: some View {
        if let stand = picture.stand {
            Button("Focus", systemImage: "camera") { references.focus(on: picture.id) }
            Picker("Direction", selection: Binding { stand.direction } set: { references.turn(picture.id, to: $0) }) {
                Text("Front").tag(PictureStand.Direction.front)
                Text("Side").tag(PictureStand.Direction.side)
                Text("Floor").tag(PictureStand.Direction.floor)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle("Two-Sided", systemImage: "square.2.layers.3d", isOn: Binding { picture.isTwoSided } set: { isOn in references.update(picture.id) { $0.isTwoSided = isOn } })
        }
        Menu("Replace", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { ReferenceSources(references: references, replaced: picture.id) }
        Button("Remove", systemImage: "trash", role: .destructive) { references.question = .removal }
    }
}

/// Takes a card into the scene and back. This has a word, because a symbol alone does not explain it.
private struct SceneSwitch: View {
    let isOn: Bool
    let hidesWord: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "cube").symbolVariant(isOn ? .fill : .none)
                if !hidesWord { Text("In Scene") }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background { Capsule().fill(.primary.opacity(isOn ? 0.09 : 0)) }
            .contentShape(.capsule)
        }
        .hoverEffect(.highlight)
        .accessibilityLabel("In Scene")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// Leaves the place at the bottom to the controls of a picture in the scene. The tools have nothing to do while they show.
    func makesWay(for references: ReferenceController) -> some View {
        let isGone = references.adjusted != nil
        return opacity(isGone ? 0 : 1).allowsHitTesting(!isGone).animation(.snappy(duration: 0.2), value: isGone)
            // Otherwise the controls would stay above the empty place of a panel.
            .transformPreference(CanvasCover.self) { if isGone { $0 = CanvasCover.defaultValue } }
    }
}

// MARK: Room

/// Where tools and panels cover the canvas, in the window.
struct CanvasCover: PreferenceKey {
    struct Value: Equatable {
        var panels: [CGRect] = []
        /// These get longer and shorter all the time.
        var bars: [CGRect] = []
    }

    static let defaultValue = Value()

    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.panels += next.panels
        value.bars += next.bars
    }
}

extension View {
    /// Tells pictures on the canvas to stay clear of this view.
    func coversCanvas(isBar: Bool = false) -> some View {
        background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                Color.clear.preference(key: CanvasCover.self, value: isBar ? .init(bars: [frame]) : .init(panels: [frame]))
            }
        }
    }
}
