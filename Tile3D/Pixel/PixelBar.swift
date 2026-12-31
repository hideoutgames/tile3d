import SwiftUI

/// The options of the active tool. Only shows what applies right now.
struct PixelBar: View {
    let editor: Editor
    @Bindable var pixels: PixelController

    private var tool: PixelTool { pixels.shownTool }

    var body: some View {
        VStack(spacing: 10) {
            if let offer = pixels.offer { OfferBar(count: offer.bystanders.count, accept: pixels.acceptOffer) }
            if let (tile, frame) = pixels.focusedPicture {
                PictureStrip(pixels: pixels, tile: tile, frame: frame)
                    .coversCanvas(isBar: true)
                    // In a narrow window the card in the corner is right beside it.
                    .padding(.trailing, pixels.isNarrow ? PixelStage.cornerSize.width + 12 : 0)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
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
        .animation(.snappy(duration: 0.25), value: pixels.focusedPicture == nil)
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
        } else if tool == .move {
            HStack(spacing: 2) { BarButton(title: "Zoom to Fit", symbol: "arrow.up.left.and.down.right.magnifyingglass") { editor.focus() } }
                .glassBar()
        } else if tool.selects {
            PixelSelectionBar(pixels: pixels, tool: tool)
        } else {
            if tool == .glow { GlowSlider(pixels: pixels) }
            if tool == .rectangle || tool == .ellipse || tool == .dither || tool == .gradient { variants.glassBar() }
            if canMirror || pixels.focus == nil || pixels.selection != nil { limits.glassBar() }
        }
    }

    // MARK: Options

    @ViewBuilder private var variants: some View {
        HStack(spacing: 2) {
            if tool == .dither {
                ForEach(1..<4) { level in
                    Button { pixels.ditherLevel = level } label: { DitherSwatch(level: level, isOn: pixels.ditherLevel == level) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityLabel(Text(Double(level) / 4, format: .percent))
                        .accessibilityAddTraits(pixels.ditherLevel == level ? .isSelected : [])
                }
            } else if tool == .gradient {
                Button { pixels.swapColors() } label: { BlendSwatch(steps: pixels.blend.steps) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Swap Colors")
                BarButton(title: "Dither", symbol: "checkerboard.rectangle", isOn: pixels.isGradientDithered) { pixels.isGradientDithered.toggle() }
            } else {
                BarButton(
                    title: "Filled", symbol: tool == .rectangle ? (pixels.isShapeFilled ? "rectangle.fill" : "rectangle") : (pixels.isShapeFilled ? "circle.fill" : "circle"),
                    isOn: pixels.isShapeFilled) { pixels.isShapeFilled.toggle() }
            }
        }
    }

    private var canMirror: Bool { pixels.paintsOnModel || tool != .replace && tool != .gradient }

    /// Where strokes are repeated and where they stop.
    private var limits: some View {
        HStack(spacing: 2) {
            if pixels.paintsOnModel {
                ModelMirrorButton(editor: editor)
                BarButton(title: "Only Change This Tile", symbol: "square.on.square.dashed", isOn: pixels.makesUnique) { pixels.makesUnique.toggle() }
                    .needs(pixels.sheet?.isUnwrapped == true ? "Every face has its own pixels" : nil)
            } else {
                let isTexture = pixels.sheet?.isUnwrapped == true
                if canMirror, !isTexture { SheetMirrorButton(pixels: pixels) }
                if pixels.focus == nil {
                    BarButton(title: isTexture ? "Stay Inside Piece" : "Stay Inside Tile", symbol: pixels.staysInTile ? "lock.square.fill" : "lock.square", isOn: pixels.staysInTile) {
                        pixels.staysInTile.toggle()
                    }
                }
                if pixels.selection != nil {
                    BarButton(title: "Deselect", symbol: "xmark.square") { pixels.deselect() }
                }
            }
        }
    }
}

/// What to do with the selected pixels.
private struct PixelSelectionBar: View {
    @Bindable var pixels: PixelController
    let tool: PixelTool

    var body: some View {
        if tool == .wand {
            HStack(spacing: 2) {
                BarButton(title: "Connected Pixels Only", symbol: "link", isOn: pixels.wandStaysConnected) { pixels.wandStaysConnected.toggle() }
            }
            .glassBar()
        }
        EditButtons(
            hasSelection: pixels.selection != nil, canDuplicate: pixels.canDuplicate, pasteNeeds: ClipboardWatch.shared.hasPicture ? nil : "Copy an image first", copy: pixels.copySelection,
            paste: pixels.paste, duplicate: pixels.duplicateSelection, delete: pixels.deleteSelection)
        ViewThatFits(in: .horizontal) {
            actions(isShort: false)
            actions(isShort: true)
        }
    }

    private func actions(isShort: Bool) -> some View {
        HStack(spacing: 2) {
            if pixels.selection == nil {
                BarButton(title: "Select All", symbol: "checkmark.square") { pixels.selectAll() }
            } else {
                if !isShort {
                    BarButton(title: "Flip Horizontally", symbol: Symbols.flipHorizontally) { pixels.flipSelection(horizontally: true) }
                    BarButton(title: "Flip Vertically", symbol: Symbols.flipVertically) { pixels.flipSelection(horizontally: false) }
                    BarButton(title: "Turn", symbol: "rotate.right") { pixels.turnSelection() }
                }
                more(isShort: isShort)
            }
        }
        .glassBar()
    }

    private func more(isShort: Bool) -> some View {
        Menu {
            if isShort {
                Section {
                    Button("Turn", systemImage: "rotate.right") { pixels.turnSelection() }
                    Button("Flip Horizontally", systemImage: Symbols.flipHorizontally) { pixels.flipSelection(horizontally: true) }
                    Button("Flip Vertically", systemImage: Symbols.flipVertically) { pixels.flipSelection(horizontally: false) }
                }
            }
            Button("Cut", systemImage: "scissors") { pixels.cutSelection() }
            Menu("Scale", systemImage: "arrow.up.left.and.arrow.down.right") {
                ForEach(2..<5) { factor in Button("\(factor)×") { pixels.scaleSelection(by: factor) } }
            }
            if pixels.canOutline { OutlineButton(pixels: pixels) }
            Button("Adjust Colors", systemImage: "slider.horizontal.3") { pixels.beginAdjusting() }
            MakeSolidButton(pixels: pixels)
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
