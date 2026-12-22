import SwiftUI

/// The options of the active tool. Only shows what applies right now.
struct PixelBar: View {
    static let largestBrush = 16

    let editor: Editor
    @Bindable var pixels: PixelController

    var body: some View {
        VStack(spacing: 10) {
            if let label = pixels.sizeLabel {
                Text(label)
                    .font(.callout.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .glassEffect()
            }
            if let offer = pixels.offer { OfferBar(count: offer.bystanders.count, accept: pixels.acceptOffer) }
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) { content }
            }
        }
        .animation(.snappy(duration: 0.25), value: pixels.tool)
        .animation(.snappy(duration: 0.25), value: pixels.selection == nil)
        .animation(.snappy(duration: 0.25), value: pixels.adjustment == nil)
        .animation(.snappy(duration: 0.25), value: pixels.swapSource)
        .animation(.snappy(duration: 0.25), value: pixels.offer == nil)
        .animation(.snappy(duration: 0.25), value: pixels.isPicking)
    }

    @ViewBuilder private var content: some View {
        if pixels.adjustment != nil {
            AdjustmentBar(pixels: pixels)
        } else if pixels.swapSource != nil {
            HStack(spacing: 4) {
                Text("Tap the other tile").font(.callout.weight(.medium)).padding(.leading, 12)
                BarButton(title: "Cancel", symbol: "xmark") { pixels.swapSource = nil }
            }
            .glassBar()
        } else if pixels.tool.selects {
            PixelSelectionBar(pixels: pixels)
        } else {
            if pixels.tool.shape != nil || pixels.tool == .dither || pixels.tool == .gradient { variants.glassBar() }
            if pixels.tool.isFreehand || pixels.tool.shape == .line || pixels.tool.shape != nil && !pixels.isShapeFilled { BrushSize(pixels: pixels).glassBar() }
            limits
        }
    }

    // MARK: Options

    @ViewBuilder private var variants: some View {
        HStack(spacing: 2) {
            if pixels.tool == .dither {
                ForEach(1..<4) { level in
                    Button { pixels.ditherLevel = level } label: { DitherSwatch(level: level, isOn: pixels.ditherLevel == level) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityLabel(Text(Double(level) / 4, format: .percent))
                        .accessibilityAddTraits(pixels.ditherLevel == level ? .isSelected : [])
                }
            } else if pixels.tool == .gradient {
                Button { pixels.swapColors() } label: { BlendSwatch(steps: PaletteBlend(from: pixels.color, to: pixels.secondColor, palette: editor.project.palette).steps) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Swap Colors")
                BarButton(title: "Dither", symbol: "checkerboard.rectangle", isOn: pixels.isGradientDithered) { pixels.isGradientDithered.toggle() }
            } else if let shape = pixels.tool.shape, shape != .line {
                BarButton(
                    title: "Filled", symbol: shape == .rectangle ? (pixels.isShapeFilled ? "rectangle.fill" : "rectangle") : (pixels.isShapeFilled ? "circle.fill" : "circle"),
                    isOn: pixels.isShapeFilled) { pixels.isShapeFilled.toggle() }
            }
        }
    }

    /// Where strokes are repeated and where they stop.
    @ViewBuilder private var limits: some View {
        HStack(spacing: 2) {
            if pixels.paintsOnModel {
                BarButton(title: "Mirror", symbol: Symbols.flipHorizontally, isOn: pixels.mirrorsHorizontally) { pixels.mirrorsHorizontally.toggle() }
                BarButton(title: "Only Change This Tile", symbol: "square.on.square.dashed", isOn: pixels.makesUnique) { pixels.makesUnique.toggle() }
            } else {
                if pixels.tool != .replace, pixels.tool != .gradient { mirrorMenu }
                if pixels.focus == nil {
                    BarButton(title: "Stay Inside Tile", symbol: pixels.staysInTile ? "lock.square.fill" : "lock.square", isOn: pixels.staysInTile) {
                        pixels.staysInTile.toggle()
                    }
                }
            }
        }
        .glassBar()
    }

    private var mirrorMenu: some View {
        Menu {
            Toggle("Left and Right", systemImage: Symbols.flipHorizontally, isOn: $pixels.mirrorsHorizontally)
            Toggle("Up and Down", systemImage: Symbols.flipVertically, isOn: $pixels.mirrorsVertically)
        } label: {
            BarSymbol(
                symbol: pixels.mirrorsVertically && !pixels.mirrorsHorizontally ? Symbols.flipVertically : Symbols.flipHorizontally,
                isOn: pixels.symmetry.isActive)
        }
        .menuActionDismissBehavior(.disabled)
        .buttonStyle(.plain)
        .accessibilityLabel("Mirror")
    }
}

/// Size and shape of the brush, drawn the way it will draw.
private struct BrushSize: View {
    @Bindable var pixels: PixelController

    var body: some View {
        HStack(spacing: 2) {
            Button { pixels.isRound.toggle() } label: {
                TipSwatch(tip: BrushTip(size: pixels.brushSize, isRound: pixels.isRound))
                    .frame(width: 40, height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(pixels.brushSize < 3)
            .accessibilityLabel("Round Brush")
            .accessibilityAddTraits(pixels.isRound ? .isSelected : [])
            Slider(value: Binding { Double(pixels.brushSize) } set: { pixels.brushSize = Int($0.rounded()) }, in: 1...Double(PixelBar.largestBrush)) { Text("Size") }
                .frame(width: 120)
            Text(pixels.brushSize, format: .number)
                .font(.callout.monospacedDigit())
                .frame(width: 28)
            if pixels.hasPencil, pixels.brushSize > 1 {
                BarButton(title: "Pressure", symbol: "applepencil.gen1", isOn: pixels.usesPressure) { pixels.usesPressure.toggle() }
            }
        }
        .padding(.trailing, 2)
    }
}

/// What to do with the selected pixels.
private struct PixelSelectionBar: View {
    @Bindable var pixels: PixelController

    var body: some View {
        if pixels.tool == .wand {
            HStack(spacing: 2) {
                BarButton(title: "Connected Pixels Only", symbol: "link", isOn: pixels.wandStaysConnected) { pixels.wandStaysConnected.toggle() }
            }
            .glassBar()
        }
        HStack(spacing: 2) {
            if pixels.selection != nil {
                BarButton(title: "Flip Horizontally", symbol: Symbols.flipHorizontally) { pixels.flipSelection(horizontally: true) }
                BarButton(title: "Flip Vertically", symbol: Symbols.flipVertically) { pixels.flipSelection(horizontally: false) }
                BarButton(title: "Turn", symbol: "rotate.right") { pixels.turnSelection() }
                BarButton(title: "Copy", symbol: "doc.on.doc") { pixels.copySelection() }
            } else {
                BarButton(title: "Select All", symbol: "checkmark.square") { pixels.selectAll() }
            }
            BarButton(title: "Paste", symbol: "doc.on.clipboard") { pixels.paste() }
            if pixels.selection != nil {
                BarButton(title: "Delete", symbol: "trash") { pixels.deleteSelection() }
                more
            }
        }
        .glassBar()
    }

    private var more: some View {
        Menu {
            Button("Cut", systemImage: "scissors") { pixels.cutSelection() }
            Menu("Scale", systemImage: "arrow.up.left.and.arrow.down.right") {
                ForEach(2..<5) { factor in Button("\(factor)×") { pixels.scaleSelection(by: factor) } }
            }
            Button("Outline", systemImage: "square.dashed") { pixels.outlineShapes() }
            Button("Adjust Colors", systemImage: "slider.horizontal.3") { pixels.beginAdjusting() }
            Divider()
            Button("Select All", systemImage: "checkmark.square") { pixels.selectAll() }
            Button("Deselect", systemImage: "square.dashed") { pixels.deselect() }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }
}

/// Appears after a stroke that changed more of the model than the part that was painted.
private struct OfferBar: View {
    let count: Int
    let accept: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text("Changed ^[\(count) more tile](inflect: true)").font(.callout)
            Button("Make Unique", action: accept)
                .font(.callout.weight(.semibold))
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
        .frame(height: 50)
        .glassEffect(.regular, in: .capsule)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

/// Moves all colors at once, with the result on the canvas right away.
private struct AdjustmentBar: View {
    @Bindable var pixels: PixelController

    var body: some View {
        HStack(spacing: 16) {
            slider("Hue", "paintpalette", \.hue, range: -0.5...0.5)
            slider("Saturation", "drop.halffull", \.saturation, range: -1...1)
            slider("Brightness", "sun.max", \.brightness, range: -1...1)
        }
        .padding(.horizontal, 12)
        .glassBar()
        HStack(spacing: 2) {
            BarButton(title: "Cancel", symbol: "xmark") { pixels.finishAdjusting(keeping: false) }
            BarButton(title: "Done", symbol: "checkmark", isOn: true) { pixels.finishAdjusting(keeping: true) }
        }
        .glassBar()
    }

    private func slider(_ title: LocalizedStringKey, _ symbol: String, _ value: WritableKeyPath<ColorAdjustment, Float>, range: ClosedRange<Float>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: Binding { pixels.adjustment?[keyPath: value] ?? 0 } set: { pixels.adjustment?[keyPath: value] = $0 }, in: range, neutralValue: 0) { Text(title) }
                .frame(minWidth: 70, maxWidth: 140)
        }
    }
}

// MARK: Swatches

/// The pixels of a brush tip, scaled to fit.
private struct TipSwatch: View {
    let tip: BrushTip

    var body: some View {
        Canvas { context, size in
            // Small brushes stay small, so that the picture grows along with the slider.
            let pixel = min(size.width / CGFloat(max(tip.size, 1)), 6), start = (size.width - pixel * CGFloat(tip.size)) / 2
            var path = Path()
            for offset in tip.offsets {
                path.addRect(CGRect(x: start + CGFloat(offset.x + tip.reach) * pixel, y: start + CGFloat(offset.y + tip.reach) * pixel, width: pixel, height: pixel))
            }
            context.fill(path, with: .style(.primary))
        }
        .frame(width: 26, height: 26)
    }
}

private struct DitherSwatch: View {
    let level: Int
    let isOn: Bool

    var body: some View {
        Canvas { context, size in
            let pixel = size.width / 6
            var path = Path()
            for y in 0..<6 {
                for x in 0..<6 where Ink.isDithered(x, y, level: level) {
                    path.addRect(CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel))
                }
            }
            context.fill(path, with: isOn ? .style(.tint) : .style(.primary))
        }
        .frame(width: 24, height: 24)
        .clipShape(.rect(cornerRadius: 5))
        .frame(width: 40, height: 40)
        .contentShape(.rect)
    }
}

/// The colors that a gradient goes through.
private struct BlendSwatch: View {
    let steps: [RGBA]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { Rectangle().fill($1.color) }
        }
        .frame(width: 128, height: 26)
        .clipShape(.capsule)
        .overlay { Capsule().strokeBorder(.separator) }
        .padding(.horizontal, 6)
        .frame(height: 40)
        .contentShape(.rect)
    }
}
