import SwiftUI

/// Options for sharing the model and pictures of it.
struct ExportView: View {
    let editor: Editor
    @Bindable var export: ExportController
    @Environment(\.documentConfiguration) private var document

    init(editor: Editor) {
        self.editor = editor
        export = editor.export
    }

    private var name: String { document?.fileURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Model") }

    var body: some View {
        FoldingPanel("Export", width: 312) {
            Picker("Export", selection: $export.kind.animation(.snappy(duration: 0.25))) {
                ForEach(ExportKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.leading, 12)
            .padding(.trailing, 46)
            .frame(height: 46)
            .padding(.bottom, 4)

            VStack(spacing: 0) {
                switch export.kind {
                case .model: ModelOptions(editor: editor, export: export)
                case .picture, .video, .sprites: RenderOptions(export: export)
                }
            }
            .padding(.horizontal, 16)

            exportButton
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
        } swatch: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)).padding(.bottom, 2)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { export.panelSize = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .onAppear { export.prepare() }
        .alert("Could Not Export", isPresented: Binding { export.errorMessage != nil } set: { if !$0 { export.errorMessage = nil } }) {
        } message: {
            Text(export.errorMessage ?? "")
        }
    }

    @ViewBuilder private var exportButton: some View {
        ZStack {
            if case .running(let share) = export.work {
                HStack(spacing: 12) {
                    if let share { ProgressView(value: share) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                    Button("Cancel", systemImage: "xmark") { export.cancel() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                }
                .padding(.leading, 8)
            } else {
                Button { export.start(named: name) } label: { Label("Export", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(editor.project.isEmpty || export.isWorking)
            }
        }
        .frame(height: 50)
        .shareSheet($export.sharedFile)
    }
}

// MARK: Models

/// The app that gets the model. What it gets is chosen to match, and can still be changed.
private struct ModelOptions: View {
    let editor: Editor
    @Bindable var export: ExportController
    @State private var showsDetails = false

    var body: some View {
        VStack(spacing: 2) {
            ForEach(ModelDestination.allCases) { destination in
                let isChosen = export.destination == destination
                Button { withAnimation(.snappy(duration: 0.2)) { export.destination = destination } } label: {
                    HStack {
                        Text(destination.title).fontWeight(isChosen ? .semibold : .regular)
                        Spacer()
                        if isChosen { Text(export.model.format.title).font(.footnote).foregroundStyle(.secondary) }
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint).opacity(isChosen ? 1 : 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background { if isChosen { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.14)) } }
                    .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.horizontal, -6)
        .padding(.bottom, 6)

        Button { withAnimation(.snappy(duration: 0.25)) { showsDetails.toggle() } } label: {
            HStack {
                Text("Details")
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(showsDetails ? 90 : 0))
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)

        if showsDetails { details.padding(.horizontal, 8) }
    }

    @ViewBuilder private var details: some View {
        OptionRow("Format") {
            Picker("Format", selection: $export.model.format.animation(.snappy(duration: 0.2))) {
                ForEach(ModelFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 130)
        }
        if editor.project.hasRig {
            OptionRow("Rig") { Toggle("Rig", isOn: $export.model.includesRig) }
        }
        if !editor.project.clips.isEmpty {
            OptionRow("Animations") { Toggle("Animations", isOn: $export.model.includesAnimations) }
        }
        // FBX files cannot say this, so the app that opens them decides.
        if export.model.format == .glb {
            OptionRow("Double Sided") { Toggle("Double Sided", isOn: $export.model.isDoubleSided) }
        }
        OptionRow("Scale") {
            Text(Double(export.model.scale), format: .number.precision(.fractionLength(0...2)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Stepper("Scale", value: $export.model.scale, in: 0.25...16, step: 0.25)
        }
        OptionRow("Triangles", isLast: true) {
            Text(editor.project.layers.filter(\.isVisible).reduce(0) { $0 + $1.mesh.triangleCount }, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: Pictures

/// How renders look, one thing at a time, and what comes out.
private struct RenderOptions: View {
    @Bindable var export: ExportController
    @State private var aspect = Aspect.light

    private enum Aspect: CaseIterable {
        case light, pixels, outline, background

        var title: LocalizedStringResource {
            switch self {
            case .light: "Light"
            case .pixels: "Pixel Art"
            case .outline: "Outline"
            case .background: "Background"
            }
        }

        var symbol: String {
            switch self {
            case .light: "sun.max"
            case .pixels: "squareshape.split.3x3"
            case .outline: "pencil.and.outline"
            case .background: "square.3.layers.3d.bottom.filled"
            }
        }
    }

    var body: some View {
        aspects
            .onChange(of: export.kind) { if !choices.contains(aspect) { aspect = .light } }
        VStack(spacing: 0) {
            switch aspect {
            case .light: light
            case .pixels: pixels
            case .outline: outline
            case .background: background
            }
        }
        // Always as tall as the sun, so that nothing below moves.
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .top)
        Divider()
        switch export.kind {
        case .model: EmptyView()
        case .picture: pictureRows
        case .video: videoRows
        case .sprites: spriteRows
        }
    }

    /// Sprites never have a background.
    private var choices: [Aspect] { export.kind == .sprites ? [.light, .pixels, .outline] : Aspect.allCases }

    private var aspects: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { item in
                let isChosen = item == aspect
                Button { withAnimation(.snappy(duration: 0.22)) { aspect = item } } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .symbolVariant(isChosen && item == .light ? .fill : .none)
                        .foregroundStyle(isActive(item) ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(width: 58, height: 40)
                        .background { if isChosen { Capsule().fill(.primary.opacity(0.1)) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(Text(item.title))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                if item != choices.last { Spacer(minLength: 0) }
            }
        }
    }

    private func isActive(_ aspect: Aspect) -> Bool {
        switch aspect {
        case .light: export.render.isLit
        case .pixels: export.render.isPixelated
        case .outline: export.render.hasOutline
        case .background: export.backgroundKind != .none
        }
    }

    // MARK: Look

    private var light: some View {
        HStack(spacing: 18) {
            SunDial(yaw: $export.render.sunYaw, pitch: $export.render.sunPitch, isOn: export.render.isLit)
            VStack(spacing: 14) {
                Toggle("Light", isOn: $export.render.isLit)
                Toggle("Shadow", isOn: $export.render.hasShadow).disabled(!export.render.isLit)
            }
        }
        .frame(height: 124)
    }

    @ViewBuilder private var pixels: some View {
        OptionRow("Pixel Art", isLast: !export.render.isPixelated || export.kind == .sprites) {
            Toggle("Pixel Art", isOn: $export.render.isPixelated.animation(.snappy(duration: 0.2)))
        }
        // Every sprite is as many pixels wide as it is large.
        if export.render.isPixelated, export.kind != .sprites {
            HStack(spacing: 12) {
                Slider(value: Binding { Double(export.render.pixelCount) } set: { export.render.pixelCount = Int($0 / 4) * 4 }, in: 32...320) { Text("Pixels") }
                Text("\(export.render.pixelCount) px").monospacedDigit().foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
            }
            .frame(height: 48)
        }
    }

    @ViewBuilder private var outline: some View {
        OptionRow("Outline", isLast: !export.render.hasOutline) {
            if export.render.hasOutline { ColorWell("Color", color: $export.render.outlineColor) }
            Toggle("Outline", isOn: $export.render.hasOutline.animation(.snappy(duration: 0.2)))
        }
        if export.render.hasOutline {
            HStack(spacing: 14) {
                Capsule().fill(.secondary).frame(width: 14, height: 1.5)
                Slider(value: $export.render.outlineWidth, in: 0.002...0.02) { Text("Width") }
                Capsule().fill(.secondary).frame(width: 14, height: 7)
            }
            .frame(height: 48)
        }
    }

    @ViewBuilder private var background: some View {
        Picker("Background", selection: $export.backgroundKind.animation(.snappy(duration: 0.2))) {
            ForEach(export.backgroundKinds) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.top, 10)
        HStack(spacing: 10) {
            switch export.backgroundKind {
            case .none: EmptyView()
            case .color:
                ForEach(Self.plainColors, id: \.self) { color in
                    Chip(colors: [color], isChosen: export.render.plainColor == color) { export.render.plainColor = color }
                }
                Spacer(minLength: 0)
                ColorWell("Color", color: $export.render.plainColor)
            case .gradient:
                ForEach(Self.gradients, id: \.self) { colors in
                    Chip(colors: colors, isChosen: [export.render.topColor, export.render.bottomColor] == colors) {
                        (export.render.topColor, export.render.bottomColor) = (colors[0], colors[1])
                    }
                }
                Spacer(minLength: 0)
                ColorWell("Top", color: $export.render.topColor)
                ColorWell("Bottom", color: $export.render.bottomColor)
            }
        }
        .frame(height: 60)
    }

    private static let plainColors = [0xFFFFFF, 0xFFF1D6, 0xCFE6FF, 0xD5F0D2, 0x24222E].map(RGBA.init(hex:))
    private static let gradients = [[0xBEDCFF, 0xFAF0E1], [0xFFD9B8, 0xFF9FA8], [0xD9CCFF, 0x9FD8F5], [0x3C3F63, 0x16161F]].map { $0.map(RGBA.init(hex:)) }

    // MARK: Result

    @ViewBuilder private var pictureRows: some View {
        if !export.clips.isEmpty {
            OptionRow("Pose", isLast: export.clip != nil) { clipPicker("Pose") }
            if let clip = export.clip {
                Slider(value: $export.clipFrame, in: 0...Double(max(clip.frameCount, 1))) { Text("Frame") }
                    .frame(height: 40)
                    .overlay(alignment: .bottom) { Divider() }
            }
        }
        OptionRow("Size", isLast: true) {
            shapePicker
            sizePicker(RenderSettings.pictureSides, selection: $export.render.pictureSide) { export.render.shape.size(longSide: $0) }
        }
    }

    @ViewBuilder private var videoRows: some View {
        if !export.clips.isEmpty {
            OptionRow("Clip") { clipPicker("Clip") }
        }
        OptionRow("Turntable") {
            if export.clip == nil || export.turnsClip {
                Picker("Length", selection: $export.render.turnSeconds) {
                    ForEach(RenderSettings.turnLengths, id: \.self) { Text(Duration.seconds($0), format: .units(allowed: [.seconds], width: .narrow)).tag($0) }
                }
                .fixedSize()
            }
            if export.clip != nil { Toggle("Turntable", isOn: $export.turnsClip.animation(.snappy(duration: 0.2))) }
        }
        OptionRow("Format") {
            Picker("Format", selection: $export.render.videoFormat.animation(.snappy(duration: 0.2))) {
                ForEach(VideoFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 130)
        }
        OptionRow("Size", isLast: true) {
            shapePicker
            if export.render.videoFormat == .mp4 {
                sizePicker(RenderSettings.videoSides, selection: $export.render.videoSide) { export.render.shape.size(shortSide: $0) }
            } else {
                sizePicker(RenderSettings.gifSides, selection: $export.render.gifSide) { export.render.shape.size(longSide: $0) }
            }
        }
    }

    @ViewBuilder private var spriteRows: some View {
        OptionRow("Directions") {
            Picker("Directions", selection: $export.render.directions) {
                ForEach(RenderSettings.directionCounts, id: \.self) { Text($0, format: .number).tag($0) }
            }
            .fixedSize()
        }
        if !export.clips.isEmpty {
            OptionRow("Frames") {
                clipPicker("Clip")
                if export.clip != nil {
                    Picker("Frames", selection: $export.render.spriteFrames) {
                        ForEach(RenderSettings.frameCounts, id: \.self) { Text($0, format: .number).tag($0) }
                    }
                    .fixedSize()
                }
            }
        }
        OptionRow("Sprite") {
            Picker("Sprite", selection: $export.render.spriteSide) {
                ForEach(RenderSettings.spriteSides, id: \.self) { Text(PixelSize(width: $0, height: $0).title).tag($0) }
            }
            .fixedSize()
        }
        OptionRow("Sheet", isLast: true) {
            Text(export.outputSize.title).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func clipPicker(_ title: LocalizedStringKey) -> some View {
        Picker(title, selection: $export.clipID.animation(.snappy(duration: 0.2))) {
            Text("None").tag(UUID?.none)
            ForEach(export.clips) { Text($0.name).tag(Optional($0.id)) }
        }
        .fixedSize()
    }

    private var shapePicker: some View {
        Picker("Shape", selection: $export.render.shape.animation(.snappy(duration: 0.25))) {
            ForEach(PictureShape.allCases) { Text($0.title).tag($0) }
        }
        .fixedSize()
    }

    private func sizePicker(_ sides: [Int], selection: Binding<Int>, size: @escaping (Int) -> PixelSize) -> some View {
        Menu {
            Picker("Size", selection: selection) {
                ForEach(sides, id: \.self) { Text(size($0).title).tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                // Hard pixels only fit a whole number of times, so the result can be a little smaller than what was chosen.
                Text(export.outputSize.title).monospacedDigit().foregroundStyle(Color.primary)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).foregroundStyle(.tint)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.trailing, 14)
    }
}

/// A round sample of a background.
private struct Chip: View {
    let colors: [RGBA]
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(LinearGradient(colors: colors.map { Color(cgColor: $0.cgColor) }, startPoint: .top, endPoint: .bottom))
                .overlay { Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
                .padding(isChosen ? 4 : 1)
                .overlay { if isChosen { Circle().strokeBorder(.tint, lineWidth: 2) } }
                .frame(width: 34, height: 34)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct ColorWell: View {
    let title: LocalizedStringKey
    @Binding var color: RGBA

    init(_ title: LocalizedStringKey, color: Binding<RGBA>) {
        self.title = title
        _color = color
    }

    var body: some View {
        ColorPicker(title, selection: Binding { color.cgColor } set: { color = RGBA($0) }, supportsOpacity: false).labelsHidden()
    }
}

private nonisolated extension RGBA {
    init(hex: Int) { self.init(r: UInt8(hex >> 16 & 0xFF), g: UInt8(hex >> 8 & 0xFF), b: UInt8(hex & 0xFF), a: 255) }
}

/// A label with its control at the trailing edge.
private struct OptionRow<Control: View>: View {
    let title: LocalizedStringResource
    var isLast = false
    @ViewBuilder let control: Control

    init(_ title: LocalizedStringResource, isLast: Bool = false, @ViewBuilder control: () -> Control) {
        (self.title, self.isLast) = (title, isLast)
        self.control = control()
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            control.labelsHidden()
        }
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { if !isLast { Divider() } }
    }
}
