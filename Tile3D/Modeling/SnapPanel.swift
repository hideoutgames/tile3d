import SwiftUI

/// Shows how finely things snap, and opens the panel that sets it.
struct SnapButton: View {
    let editor: Editor
    private let settings = CanvasSettings.shared
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "grid")
                Text(value).monospacedDigit()
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(settings.snapPixels > 0 ? .primary : .secondary)
            .padding(.horizontal, 14)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Snap")
        .accessibilityValue(value)
        .popover(isPresented: $isShown) { SnapPanel(editor: editor) }
    }

    private var value: String {
        if settings.snapPixels == 0 { return String(localized: "Off") }
        return settings.snapsToTile ? String(localized: "1 Tile") : String(localized: "\(settings.snapPixels) px")
    }
}

/// Sets the snapping step to the pixel, and shows on a tile what it means.
struct SnapPanel: View {
    let editor: Editor
    @Bindable private var settings = CanvasSettings.shared
    /// The step to go back to after snapping was off.
    @State private var last = 1
    @State private var typed = ""

    init(editor: Editor) { self.editor = editor }

    private var tile: Int { editor.activeSheet?.tileSize ?? editor.project.pixelsPerUnit }
    private var isOn: Bool { settings.snapPixels > 0 }
    private var pixels: Int { settings.snapsToTile ? tile : isOn ? settings.snapPixels : last }

    /// Steps that fit into a tile without a rest. For most tiles these are its halves.
    private var stops: [Int] { (1...tile).filter { tile % $0 == 0 } }

    /// Choosing the size of a tile means the tile itself, so that the step follows when the sheet changes.
    private func set(_ value: Int) {
        let value = min(max(value, 1), tile * 8)
        settings.snapsToTile = value == tile
        settings.snapPixels = value == tile ? max(settings.snapPixels, 1) : value
    }

    var body: some View {
        VStack(spacing: 14) {
            Toggle(isOn: Binding { isOn } set: { turnsOn in
                if !turnsOn { last = settings.snapPixels }
                settings.snapPixels = turnsOn ? last : 0
            }) { Text("Snap").font(.headline) }

            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    if let sheet = editor.activeSheet {
                        SnapPicture(sheet: sheet, brush: editor.modeling.brush, pixels: pixels)
                            .frame(width: 104, height: 104)
                    }
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            BarButton(title: "Smaller", symbol: "minus") { set(pixels - 1) }.disabled(pixels <= 1)
                            Spacer(minLength: 0)
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                TextField("Step", text: $typed)
                                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: CGFloat(max(typed.count, 1)) * 28 + 4)
                                Text("px").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                            }
                            .onChange(of: typed) { if let value = Int(typed), value != pixels, value > 0 { set(value) } }
                            .onChange(of: pixels, initial: true) { typed = String(pixels) }
                            Spacer(minLength: 0)
                            BarButton(title: "Larger", symbol: "plus") { set(pixels + 1) }
                        }
                        .buttonRepeatBehavior(.enabled)
                        Text(meaning).font(.callout).foregroundStyle(.secondary)
                    }
                }
                slider
            }
            .disabled(!isOn)
            .opacity(isOn ? 1 : 0.35)

            Divider()
            LabeledContent("Turn by") {
                Picker("Turn by", selection: $settings.turnDegrees) {
                    ForEach([1, 5, 10, 15, 30, 45, 90], id: \.self) { Text("\($0)°").tag($0) }
                }
                .labelsHidden()
                .tint(.primary)
                .padding(.trailing, -10)
            }
            .frame(height: 31)
            .disabled(!isOn)
            Toggle("Place on Whole Tiles", isOn: $settings.placesOnCells)
            Toggle("Mirror", isOn: Bindable(editor.modeling).isMirrored)
        }
        .padding(20)
        .frame(width: 330)
        .animation(.snappy(duration: 0.2), value: isOn)
    }

    /// The step as a part of a tile, when it is an even one.
    private var meaning: String {
        if pixels == tile { return String(localized: "1 Tile") }
        if pixels > tile, pixels % tile == 0 { return String(localized: "\(pixels / tile) Tiles") }
        return tile % pixels == 0 ? String(localized: "1/\(tile / pixels) Tile") : String(localized: "Pixels")
    }

    // MARK: Slider

    /// Stops are equally far apart, and the pixels between two stops share the space between them.
    private func place(of pixels: Int) -> Double {
        guard let index = stops.lastIndex(where: { $0 <= pixels }), index < stops.count - 1 else { return Double(stops.count - 1) }
        return Double(index) + Double(pixels - stops[index]) / Double(stops[index + 1] - stops[index])
    }

    private func pixels(at place: Double) -> Int {
        let index = min(max(Int(place), 0), stops.count - 1), rest = place - Double(index)
        guard index < stops.count - 1, rest > 0.16 else { return stops[index] }
        // Holds on to stops a little, so that they are easy to hit.
        return rest > 0.84 ? stops[index + 1] : Int((Double(stops[index]) + rest * Double(stops[index + 1] - stops[index])).rounded())
    }

    private var slider: some View {
        VStack(spacing: 2) {
            Slider(value: Binding { place(of: pixels) } set: { set(pixels(at: $0)) }, in: 0...Double(max(stops.count - 1, 1))) {
                Text("Step")
            } ticks: {
                SliderTickContentForEach(stops.indices.map(Double.init), id: \.self) { SliderTick($0) }
            }
            .sensoryFeedback(.selection, trigger: pixels) { _, new in stops.contains(new) }
            // The number below each tick is a shortcut to it.
            GeometryReader { proxy in
                let inset: CGFloat = 18, room = proxy.size.width - inset * 2
                ForEach(Array(stops.enumerated()), id: \.element) { index, stop in
                    Button { set(stop) } label: {
                        Text("\(stop)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(stop == pixels ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(width: 28, height: 24)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .position(x: inset + room * CGFloat(index) / CGFloat(max(stops.count - 1, 1)), y: 12)
                }
            }
            .frame(height: 24)
        }
    }
}

/// A tile with the steps drawn over it.
private struct SnapPicture: View {
    let sheet: Sheet
    let brush: TileBrush
    let pixels: Int

    var body: some View {
        // Steps larger than a tile need more of them to be seen.
        let tiles = max(1, (pixels + sheet.tileSize - 1) / sheet.tileSize)
        let area = PixelRect(x: brush.area.x, y: brush.area.y, width: 1, height: 1)
        VStack(spacing: 0) {
            ForEach(0..<min(tiles, 4), id: \.self) { _ in
                HStack(spacing: 0) {
                    ForEach(0..<min(tiles, 4), id: \.self) { _ in BrushPicture(sheet: sheet, area: area) }
                }
            }
        }
        .overlay {
            Canvas { context, size in
                let step = size.width * CGFloat(pixels) / CGFloat(min(tiles, 4) * sheet.tileSize)
                var lines = Path()
                for place in stride(from: step, to: size.width - 0.5, by: step) {
                    lines.move(to: CGPoint(x: place, y: 0))
                    lines.addLine(to: CGPoint(x: place, y: size.height))
                    lines.move(to: CGPoint(x: 0, y: size.height - place))
                    lines.addLine(to: CGPoint(x: size.width, y: size.height - place))
                }
                context.stroke(lines, with: .color(.black.opacity(0.35)), lineWidth: 1.5)
                context.stroke(lines, with: .color(.white.opacity(0.85)), lineWidth: 0.75)
                let one = Path(CGRect(x: 0, y: size.height - step, width: step, height: step).insetBy(dx: 1, dy: 1))
                context.fill(one, with: .style(.tint.opacity(pixels < sheet.tileSize ? 0.45 : 0.15)))
                context.stroke(one, with: .style(.tint), lineWidth: 2)
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}
