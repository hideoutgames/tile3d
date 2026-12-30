import SwiftUI
import UniformTypeIdentifiers

/// The active sheet, the current color with everything to mix a new one, and the palette.
struct ColorPanel: View {
    let editor: Editor
    let pixels: PixelController
    @AppStorage("pixel.showsColorField") private var showsField = true

    private var color: Binding<RGBA> { Binding { pixels.color } set: { pixels.choose($0) } }

    var body: some View {
        FoldingPanel("Colors") {
            SheetMenu(editor: editor)
                .padding(.leading, 8)
                .padding(.trailing, 44)
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Button { withAnimation(.snappy(duration: 0.25)) { showsField.toggle() } } label: {
                        ColorSwatch(color: pixels.color).frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.lift)
                    .accessibilityLabel("Mix a Color")
                    HexField(color: color)
                    BarButton(title: "Pick Color", symbol: "eyedropper", isOn: pixels.isPicking) { pixels.isPicking.toggle() }
                    PaletteMenu(editor: editor, pixels: pixels)
                }
                if showsField { ColorField(color: color) }
                // The row is there before anything was drawn. If it came with the first stroke, the panels would move, and the drawing with them.
                RecentColors(colors: pixels.recentColors.isEmpty ? [pixels.color] : pixels.recentColors, selection: color)
                PaletteGrid(editor: editor, pixels: pixels)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        } swatch: {
            ColorSwatch(color: pixels.color)
        }
    }
}

/// A color on squares, which show how much of it is see-through.
struct ColorSwatch: View {
    let color: RGBA

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(uiColor: UIColor(patternImage: Checkerboard.image)))
            .overlay { RoundedRectangle(cornerRadius: 10).fill(color.color) }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15)) }
            .contentShape(.rect)
    }
}

/// The color as six digits, ready to be typed or pasted.
private struct HexField: View {
    @Binding var color: RGBA
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Hex", text: $text)
            .font(.callout.monospaced())
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.done)
            .focused($isFocused)
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
            .onChange(of: color, initial: true) { if !isFocused { text = color.hex } }
            .onChange(of: text) { if isFocused, text.count >= 6, let typed = RGBA(hex: text) { color = typed } }
            .onChange(of: isFocused) {
                if !isFocused, let typed = RGBA(hex: text), typed != color { color = typed }
                text = color.hex
            }
            .accessibilityLabel("Hex Color")
    }
}

/// Saturation and brightness in one field, with the hue below. Never covers the drawing.
private struct ColorField: View {
    @Binding var color: RGBA
    /// Grays have no hue of their own, so the last one is kept.
    @State private var hsb = SIMD3<Float>(0, 0, 0)

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack {
                    Rectangle().fill(RGBA(hsb: SIMD3(hsb.x, 1, 1)).color)
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)) }
                .overlay { Thumb(color: color).position(x: CGFloat(hsb.y) * proxy.size.width, y: CGFloat(1 - hsb.z) * proxy.size.height) }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    set(SIMD3(hsb.x, part(value.location.x, of: proxy.size.width), 1 - part(value.location.y, of: proxy.size.height)))
                })
            }
            .frame(height: 104)
            .accessibilityElement()
            .accessibilityLabel("Brightness")
            .accessibilityValue(Text(Double(hsb.z), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { set(hsb + SIMD3(0, 0, $0 == .increment ? 0.05 : -0.05)) }

            GeometryReader { proxy in
                LinearGradient(colors: (0...6).map { RGBA(hsb: SIMD3(Float($0) / 6, 1, 1)).color }, startPoint: .leading, endPoint: .trailing)
                    .clipShape(.capsule)
                    .overlay { Thumb(color: RGBA(hsb: SIMD3(hsb.x, 1, 1))).position(x: 11 + CGFloat(hsb.x) * (proxy.size.width - 22), y: proxy.size.height / 2) }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        // Red sits at both ends. Stopping right before the end keeps the thumb there.
                        set(SIMD3(min(part(value.location.x - 11, of: proxy.size.width - 22), 0.9999), hsb.y, hsb.z))
                    })
            }
            .frame(height: 22)
            .accessibilityElement()
            .accessibilityLabel("Hue")
            .accessibilityValue(Text(Double(hsb.x), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { set(hsb + SIMD3($0 == .increment ? 0.05 : -0.05, 0, 0)) }
        }
        .onChange(of: color, initial: true) {
            guard RGBA(hsb: hsb, alpha: color.a) != color else { return }
            let new = color.hsb
            hsb = SIMD3(new.y == 0 || new.z == 0 ? hsb.x : new.x, new.z == 0 ? hsb.y : new.y, new.z)
        }
    }

    private func part(_ value: CGFloat, of size: CGFloat) -> Float { Float(min(max(value / max(size, 1), 0), 1)) }

    private func set(_ value: SIMD3<Float>) {
        hsb = SIMD3(min(max(value.x, 0), 1), min(max(value.y, 0), 1), min(max(value.z, 0), 1))
        color = RGBA(hsb: hsb)
    }

    private struct Thumb: View {
        let color: RGBA

        var body: some View {
            Circle()
                .fill(color.color)
                .strokeBorder(.white, lineWidth: 3)
                .frame(width: 24, height: 24)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 0.5)
                .allowsHitTesting(false)
        }
    }
}

private struct RecentColors: View {
    let colors: [RGBA]
    @Binding var selection: RGBA

    var body: some View {
        HStack(spacing: 0) {
            ForEach(colors, id: \.self) { color in
                Button { selection = color } label: {
                    Circle()
                        .fill(color.color)
                        .strokeBorder(.primary.opacity(0.15))
                        .frame(width: 21, height: 21)
                        .overlay { if color == selection { Circle().strokeBorder(.tint, lineWidth: 2).padding(-3) } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(color.hex))
            }
            // Keeps the first colors at the leading edge until the row is full.
            ForEach(colors.count..<max(PixelController.recentLimit, colors.count), id: \.self) { _ in Color.clear }
        }
        .frame(height: 28)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent Colors")
    }
}

/// Ready made palettes, and ways to get or change one.
private struct PaletteMenu: View {
    let editor: Editor
    let pixels: PixelController
    @State private var isImporting = false
    @State private var failed = false

    var body: some View {
        Menu {
            Menu("Palettes", systemImage: "swatchpalette") { PaletteChoices { pixels.usePalette($0.colors) } }
            Section {
                Button("Colors from Sheet", systemImage: "square.grid.3x3") { pixels.useSheetColorsAsPalette() }
                Button("Import", systemImage: "square.and.arrow.down") { isImporting = true }
                Button("Sort", systemImage: "arrow.up.arrow.down") { pixels.sortPalette() }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Palette Options")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.types) { result in
            guard let url = try? result.get() else { return }
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            guard let colors = (try? Data(contentsOf: url)).flatMap(PaletteFile.colors(in:)) else { return failed = true }
            pixels.usePalette(colors)
        }
        .alert("No colors were found in this file.", isPresented: $failed) {}
    }

    private static let types: [UTType] = [.image, .plainText] + PaletteFile.extensions.compactMap { UTType(filenameExtension: $0) }
}

/// All palettes that come with the app, for a menu, with the one that somebody has put together above them.
struct PaletteChoices: View {
    var current: BuiltInPalette?
    let choose: (BuiltInPalette) -> Void

    var body: some View {
        ForEach([[current, BuiltInPalette.standard].compactMap(\.self), BuiltInPalette.popular, BuiltInPalette.own], id: \.first?.id) { group in
            Section {
                ForEach(group) { palette in
                    Button { choose(palette) } label: {
                        Label { Text(palette.name) } icon: { Image(uiImage: PaletteStrip.image(of: palette.colors)) }
                    }
                }
            }
        }
    }
}

/// A small picture of a palette for menus.
enum PaletteStrip {
    private static var known: [[RGBA]: UIImage] = [:]

    static func image(of colors: [RGBA]) -> UIImage {
        if let image = known[colors] { return image }
        let columns = 4, side: CGFloat = 7
        // A few colors spread over the whole palette stand for the rest.
        let shown = (0..<columns * columns).map { colors[min($0 * colors.count / (columns * columns), colors.count - 1)] }
        let size = CGSize(width: CGFloat(columns) * side, height: CGFloat(columns) * side)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6).addClip()
            for (index, color) in shown.enumerated() {
                UIColor(cgColor: color.cgColor).setFill()
                context.fill(CGRect(x: CGFloat(index % columns) * side, y: CGFloat(index / columns) * side, width: side, height: side))
            }
        }.withRenderingMode(.alwaysOriginal)
        known[colors] = image
        return image
    }
}

/// The palette. Colors can be dragged to another place.
private struct PaletteGrid: View {
    let editor: Editor
    let pixels: PixelController
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: Palette.columns)

    var body: some View {
        // Scrolls only when there is no room for all colors.
        ViewThatFits(in: .vertical) {
            grid
            ScrollView { grid }.scrollIndicators(.hidden)
        }
        .clipShape(.rect(cornerRadius: 10))
    }

    private var grid: some View {
        let colors = editor.project.palette
        return LazyVGrid(columns: Self.columns, spacing: 0) {
            ForEach(colors, id: \.self) { color in
                PaletteCell(color: color, isSelected: color == pixels.color) { pixels.choose(color) }
                    .contentShape(.contextMenuPreview, .rect(cornerRadius: 7))
                    .contextMenu { menu(for: color) }
            }
            .reorderable()
            if !colors.contains(pixels.color) {
                Button { pixels.addColorToPalette() } label: {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.6))
                        .aspectRatio(1, contentMode: .fit)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add to Palette")
            }
        }
        .reorderContainer(for: RGBA.self, itemID: \.self) { difference in
            guard let color = difference.sources.first else { return }
            switch difference.destination.position {
            case .before(let other): pixels.movePaletteColor(color, before: other)
            case .end: pixels.movePaletteColor(color, before: nil)
            }
        }
    }

    @ViewBuilder private func menu(for color: RGBA) -> some View {
        if color != pixels.color {
            Menu("Blend with Current Color", systemImage: "circle.lefthalf.filled") {
                ForEach([1, 2, 3, 5], id: \.self) { steps in
                    Button("\(steps) Steps") { pixels.addRamp(from: color, steps: steps) }
                }
            }
            Button("Replace on Sheet", systemImage: "rectangle.2.swap") { pixels.replaceEverywhere(color, with: pixels.color) }
        }
        Button("Remove", systemImage: "trash", role: .destructive) { pixels.removeFromPalette(color) }
    }
}

private struct PaletteCell: View {
    let color: RGBA
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Rectangle()
                .fill(color.color)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if isSelected {
                        Rectangle()
                            .strokeBorder(.white, lineWidth: 2.5)
                            .background(Rectangle().strokeBorder(.black.opacity(0.5), lineWidth: 4))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(color.hex))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

nonisolated extension RGBA {
    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255) }
}
