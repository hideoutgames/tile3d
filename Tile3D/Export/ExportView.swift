import SwiftUI

/// Options for sharing the model and pictures of it.
struct ExportView: View {
    @Bindable private var export: ExportController
    /// Files get the name of the project.
    private let name: String

    init(editor: Editor, name: String = String(localized: "Model")) { (export, self.name) = (editor.export, name) }

    var body: some View {
        FoldingPanel("Export", width: 332) {
            Picker("Export", selection: $export.kind.animation(.snappy(duration: 0.25))) {
                ForEach(ExportKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.leading, 12)
            .padding(.trailing, 46)
            .frame(height: 46)
            .padding(.bottom, 4)

            FittingHeight {
                ScrollView {
                    VStack(spacing: 0) {
                        if export.hasChoice, export.kind != .sheets {
                            OptionRow("Layers") { SubjectChoice(export: export) }
                                // In line with what is below, which is a list for models.
                                .padding(.horizontal, export.kind == .model ? 8 : 0)
                                .padding(.bottom, 6)
                        }
                        switch export.kind {
                        case .model: ModelOptions(export: export)
                        case .sheets: SheetOptions(export: export)
                        case .picture, .video, .sprites: RenderOptions(export: export)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            if export.kind.hasPlace { ExportPlaceRow(editor: export.editor).padding(.horizontal, 22) }
            FindingRows(export: export).padding(.horizontal, 12)
            exportButton
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
        } swatch: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)).padding(.bottom, 2)
                .shareSheet($export.sharedFile)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { export.panelArea = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .onAppear { export.prepare() }
        .onDisappear { export.leavePanel() }
        .task(id: export.timelapseSource) { await export.readTimelapse() }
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
                let place = export.kind.hasPlace ? ExportPlaces.shared.place(export.editor.exportPlace)?.name : nil
                Button { export.start(named: name) } label: {
                    Label { if let place { Text("Export to \(place)").lineLimit(1) } else { Text("Export") } } icon: { Image(systemName: place == nil ? "square.and.arrow.up" : ExportAgainButton.symbol) }.frame(maxWidth: .infinity)
                }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .needs(export.needs)
                    .disabled(export.isWorking || export.isTimelapse && export.timelapse.isReading)
            }
        }
        .frame(height: 50)
        .shareSheet($export.sharedFile)
    }
}

// MARK: Models

/// The app that gets the model. What it gets is chosen to match, and can still be changed.
private struct ModelOptions: View {
    @Bindable var export: ExportController
    @State private var showsDetails = false

    var body: some View {
        VStack(spacing: 2) {
            if showsDetails {
                // One row is enough here, so that there is room for the details.
                Menu {
                    Picker("App", selection: $export.destination) {
                        ForEach(ModelDestination.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    row(export.destination, symbol: "chevron.up.chevron.down")
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            } else {
                ForEach(ModelDestination.allCases) { destination in
                    Button { withAnimation(.snappy(duration: 0.2)) { export.destination = destination } } label: { row(destination, symbol: "checkmark") }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityAddTraits(export.destination == destination ? .isSelected : [])
                }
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

    private func row(_ destination: ModelDestination, symbol: String) -> some View {
        let isChosen = export.destination == destination
        return HStack {
            Text(destination.title).fontWeight(isChosen ? .semibold : .regular)
            Spacer()
            if isChosen { Text(export.model.format.title).font(.footnote).foregroundStyle(.secondary) }
            Image(systemName: symbol)
                .font(symbol == "checkmark" ? .body.weight(.semibold) : .footnote.weight(.semibold))
                .foregroundStyle(.tint)
                .opacity(isChosen ? 1 : 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background { if isChosen { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.14)) } }
        .contentShape(.rect(cornerRadius: 14))
    }

    @ViewBuilder private var details: some View {
        OptionRow("Format") {
            Picker("Format", selection: $export.model.format.animation(.snappy(duration: 0.2))) {
                ForEach(ModelFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 130)
        }
        let objects = export.exportedObjects, pixel = export.project.pixelLength
        if objects.contains(where: \.hasRig) {
            OptionRow("Rig") { Toggle("Rig", isOn: $export.model.includesRig) }
        }
        if objects.contains(where: { !$0.clips.isEmpty }) || !export.plainPlan.tiles.isEmpty {
            OptionRow("Animations") { Toggle("Animations", isOn: $export.model.includesAnimations) }
        }
        if export.project.objects.contains(where: \.hasVisibleCollisions) {
            OptionRow("Collisions") { Toggle("Collisions", isOn: $export.includesCollisions) }
        }
        // FBX files cannot say this, so the app that opens them decides.
        if export.model.format == .glb {
            OptionRow("Double Sided") { Toggle("Double Sided", isOn: $export.model.isDoubleSided) }
        }
        OptionRow("Clean Edges") { Toggle("Clean Edges", isOn: $export.hasCleanEdges) }
        OptionRow("Trim Clear Areas") { Toggle("Trim Clear Areas", isOn: $export.trimsClearAreas) }
        OptionRow("Scale") { ScaleField(scale: $export.model.scale) }
        OptionRow("Triangles", isLast: true) { TriangleCount(layers: objects.flatMap(\.layers).filter(\.isShown).map { $0.finished(pixel: pixel) }, sheets: export.project.sheets, isTrimmed: export.trimsClearAreas) }
    }
}

/// How many triangles the file gets. Where clear areas are trimmed, this has to be tried out first, and the number follows in a moment.
private struct TriangleCount: View {
    let layers: [ModelLayer]
    let sheets: [Sheet]
    let isTrimmed: Bool
    @State private var trimmed: Int?

    private struct Key: Hashable {
        var layers: [Revision]
        var sheets: [[AnyHashable]]
    }

    var body: some View {
        Text(isTrimmed ? trimmed ?? whole : whole, format: .number)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .opacity(isTrimmed && trimmed == nil ? 0.4 : 1)
            .contentTransition(.numericText())
            .task(id: isTrimmed ? Key(layers: layers.map(\.mesh.revision), sheets: sheets.map(\.contentKey)) : nil) {
                trimmed = nil
                guard isTrimmed else { return }
                let count = await Self.trimmed(layers.map(\.mesh), on: sheets)
                if !Task.isCancelled { withAnimation { trimmed = count } }
            }
    }

    private var whole: Int { layers.reduce(0) { $0 + $1.mesh.triangleCount } }

    @concurrent private nonisolated static func trimmed(_ meshes: [Mesh], on sheets: [Sheet]) async -> Int {
        meshes.reduce(0) { sum, mesh in
            guard !Task.isCancelled else { return sum }
            var mesh = mesh
            mesh.trim(Set(mesh.faces.indices), on: sheets)
            return sum + mesh.triangleCount
        }
    }
}

/// How large a model becomes. The number can be typed exactly, or changed in quarters.
private struct ScaleField: View {
    @Binding var scale: Float

    private var written: String { Double(scale).formatted(.number.precision(.significantDigits(1...6)).grouping(.never)) }

    var body: some View {
        HStack(spacing: 10) {
            NumberField("Scale", written: written, allowsFraction: true, box: CGSize(width: 78, height: 34)) { if let typed = ExportScale.read($0) { scale = typed } }
            Stepper("Scale") { scale = ExportScale.larger(scale) } onDecrement: { scale = ExportScale.smaller(scale) }
        }
    }
}

// MARK: Sheets

/// The tile sheets, for going on with them in a drawing app. Each becomes a picture with exactly its pixels.
private struct SheetOptions: View {
    let export: ExportController

    var body: some View {
        let sheets = export.sheets, chosen = Set(export.exportedSheets.map(\.id))
        VStack(spacing: 2) {
            ForEach(sheets) { sheet in
                if sheets.count == 1 {
                    row(sheet, isChosen: nil)
                } else {
                    let isChosen = chosen.contains(sheet.id)
                    Button { withAnimation(.snappy(duration: 0.2)) { export.toggle(sheet) } } label: { row(sheet, isChosen: isChosen) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, -6)
        .padding(.bottom, 6)
    }

    private func row(_ sheet: Sheet, isChosen: Bool?) -> some View {
        HStack(spacing: 12) {
            Image(decorative: sheet.composite.cgImage, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .background { Image(uiImage: Checkerboard.image).resizable(resizingMode: .tile) }
                .clipShape(.rect(cornerRadius: 6))
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(sheet.name).lineLimit(1)
                Text(PixelSize(width: sheet.width, height: sheet.height).title).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let isChosen {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 64)
        .contentShape(.rect(cornerRadius: 14))
    }
}

// MARK: Pictures

/// How renders look, one thing at a time, and what comes out.
private struct RenderOptions: View {
    @Bindable var export: ExportController
    @State private var aspect = Aspect.light

    private var plan: RenderPlan { export.plainPlan }

    private enum Aspect: CaseIterable {
        case light, depth, pixels, outline, background

        var title: LocalizedStringResource {
            switch self {
            case .light: "Light"
            case .depth: "Blur and Fog"
            case .pixels: "Pixel Art"
            case .outline: "Outline"
            case .background: "Background"
            }
        }

        var symbol: String {
            switch self {
            case .light: "sun.max"
            case .depth: "camera.aperture"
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
            case .depth: depth
            case .pixels: pixels
            case .outline: outline
            case .background: background
            }
        }
        // Always as tall as the sun, so that nothing below moves.
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .top)
        Divider()
        switch export.kind {
        case .model, .sheets: EmptyView()
        case .picture: pictureRows
        case .video: videoRows
        case .sprites: spriteRows
        }
    }

    /// Sprites never have a background, and all of them have to look the same.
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
        case .depth: plan.blur > 0 || plan.fog > 0
        case .pixels: export.render.isPixelated
        case .outline: export.render.hasOutline
        case .background: plan.backgroundKind != .none
        }
    }

    // MARK: Look

    private var light: some View {
        HStack(spacing: 18) {
            SunDial(yaw: $export.render.sunYaw, pitch: $export.render.sunPitch, isOn: export.render.isLit, isNight: plan.isNight)
            VStack(spacing: 9) {
                Toggle("Light", isOn: $export.render.isLit)
                Toggle("Shadow", isOn: $export.render.hasShadow).needs(export.render.isLit ? nil : "Turn on Light first")
                Toggle("Night", isOn: $export.render.isNight.animation(.easeInOut(duration: 0.35))).needs(export.render.isLit ? nil : "Turn on Light first")
            }
        }
        .frame(height: 124)
    }

    @ViewBuilder private var depth: some View {
        let width: CGFloat = 206
        OptionRow("Blur") {
            // Whoever changes the blur wants to know what stays sharp.
            Slider(value: $export.render.blur, in: 0...1) { Text("Blur") } onEditingChanged: { isEditing in
                if isEditing { export.showFocus(stays: true) } else { export.hideFocus() }
            }
            .frame(width: width)
        }
        .foregroundStyle(plan.takesBlur ? .primary : .tertiary)
        .needs(plan.takesBlur ? nil : "Turn off Pixel Art to use this")
        OptionRow("Fog", isLast: true) {
            // Without a background, far parts fade into nothing. Otherwise the color has its place from the start, or the slider would move below
            // the finger that drags it.
            let takesColor = plan.backgroundKind != .none, showsColor = takesColor && plan.fog > 0
            HStack(spacing: 8) {
                if showsColor, export.render.fogColor != nil {
                    Button("Color of the Background", systemImage: "arrow.uturn.backward") { export.render.fogColor = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .frame(width: 32, height: 40)
                        .transition(.opacity)
                }
                Slider(value: $export.render.fog, in: 0...1) { Text("Fog") }.frame(width: takesColor ? width - 44 : width)
                if takesColor {
                    // A color well that was disabled once never opens again, so there is none until it is of use.
                    ZStack {
                        if showsColor { ColorWell("Fog", color: Binding { plan.fogColor } set: { export.render.fogColor = $0 }).transition(.opacity) }
                    }
                    .frame(width: 36)
                }
            }
            .animation(.snappy(duration: 0.2), value: [showsColor, export.render.fogColor == nil])
        }
        .foregroundStyle(plan.takesFog ? .primary : .tertiary)
        .needs(plan.takesFog ? nil : export.render.isPixelated ? "Turn off Pixel Art to use this" : "Fog needs a background")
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
        Picker("Background", selection: Binding { plan.backgroundKind } set: { export.setBackground($0) }.animation(.snappy(duration: 0.2))) {
            ForEach(plan.backgroundKinds) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.top, 10)
        if plan.backgroundKind == .picture { BackdropOptions(export: export) } else { colors }
    }

    private var colors: some View {
        HStack(spacing: 10) {
            switch plan.backgroundKind {
            case .none, .picture: EmptyView()
            case .color:
                ForEach(plan.isNight ? Self.plainNights : Self.plainColors, id: \.self) { color in
                    ColorChip(colors: [color], isChosen: export.render.plainColor == color) { export.render.plainColor = color }
                }
                Spacer(minLength: 0)
                ColorWell("Color", color: $export.render.plainColor)
            case .gradient:
                ForEach(plan.isNight ? Self.nights : Self.gradients, id: \.self) { colors in
                    ColorChip(colors: colors, isChosen: [export.render.topColor, export.render.bottomColor] == colors) {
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
    /// The same for the other time of day.
    private static let plainNights = [0x181C30, 0x0C1024, 0x271B36, 0x10262E, 0xFFFFFF].map(RGBA.init(hex:))
    private static let nights = [[0x090E26, 0x2D3C68], [0x120C26, 0x5A3058], [0x07161F, 0x1F5660], [0x16161F, 0x3C3F63]].map { $0.map(RGBA.init(hex:)) }

    // MARK: Result

    @ViewBuilder private var pictureRows: some View {
        animationRow
        if let clip = plan.clip {
            MomentPicker(export: export, clip: clip)
            Divider()
        }
        OptionRow("Size", isLast: true) {
            shapePicker
            sizePicker(RenderSettings.pictureSides, selection: $export.render.pictureSide) { export.render.shape.size(longSide: $0) }
        }
    }

    @ViewBuilder private var videoRows: some View {
        OptionRow("Timelapse") {
            if export.showsTimelapse {
                if export.timelapse.isReading { ProgressView().controlSize(.small).padding(.trailing, 14) } else { timelapseLength }
            }
            Toggle("Timelapse", isOn: $export.showsTimelapse.animation(.snappy(duration: 0.2))).needs(export.hasSteps || export.showsTimelapse ? nil : "No steps yet")
        }
        if export.showsTimelapse {
            timelapseRows
        } else {
            animationRow
            if plan.clip != nil { Divider() }
            OptionRow("Turntable") {
                if plan.isTurning { lengthPicker }
                Toggle("Turntable", isOn: $export.isTurning.animation(.snappy(duration: 0.2)))
            }
            // Only the turn and the animation have a length of their own.
            if plan.isStill, export.render.videoFormat == .mp4 { OptionRow("Length") { lengthPicker } }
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

    @ViewBuilder private var timelapseRows: some View {
        let reel = export.timelapse.reel, isUnknown = export.timelapseCamera == .mine && reel?.hasViews == false
        OptionRow("Camera", isLast: isUnknown) {
            Picker("Camera", selection: $export.timelapseCamera.animation(.snappy(duration: 0.2))) {
                ForEach(TimelapseSettings.Camera.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
        }
        if isUnknown {
            Text("Only works for new steps").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
            Divider()
        }
        if reel?.hasStrokes == true { OptionRow("Show Sheets") { Toggle("Show Sheets", isOn: $export.render.timelapse.showsSheets) } }
    }

    private var timelapseLength: some View {
        Picker("Length", selection: $export.render.timelapse.seconds) {
            ForEach(TimelapseSettings.lengths, id: \.self) { Text(Duration.seconds($0), format: .units(allowed: [.minutes, .seconds], width: .narrow)).tag($0) }
        }
        .fixedSize()
    }

    private var lengthPicker: some View {
        Picker("Length", selection: $export.render.turnSeconds) {
            ForEach(RenderSettings.turnLengths, id: \.self) { Text(Duration.seconds($0), format: .units(allowed: [.seconds], width: .narrow)).tag($0) }
        }
        .fixedSize()
    }

    @ViewBuilder private var spriteRows: some View {
        OptionRow("View") {
            Picker("View", selection: $export.spriteView) {
                if export.spriteView == nil { Text("Custom").tag(SpriteView?.none) }
                ForEach(SpriteView.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .fixedSize()
        }
        OptionRow("Directions") {
            Picker("Directions", selection: $export.render.directions) {
                ForEach(RenderSettings.directionCounts, id: \.self) { Text($0, format: .number).tag($0) }
            }
            .fixedSize()
        }
        animationRow
        if plan.isMoving {
            HStack {
                Text("Frames per Direction")
                Spacer()
                Picker("Frames per Direction", selection: $export.render.spriteFrames) {
                    ForEach(RenderSettings.frameCounts, id: \.self) { Text($0, format: .number).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            // It belongs to the animation above, if there is one.
            .foregroundStyle(plan.clip == nil ? .primary : .secondary)
            .frame(height: plan.clip == nil ? 48 : 40)
            Divider()
        }
        OptionRow("Size", isLast: true) {
            Picker("Size", selection: $export.render.spriteSide) {
                ForEach(RenderSettings.spriteSides, id: \.self) { Text(PixelSize(width: $0, height: $0).title).tag($0) }
            }
            .fixedSize()
        }
    }

    /// What belongs to the chosen animation follows right below, without a line in between.
    @ViewBuilder private var animationRow: some View {
        let moving = export.movingObjects
        if !moving.isEmpty {
            OptionRow("Animation", isLast: plan.clip != nil) {
                if moving.count > 1 {
                    clipMenu(moving)
                } else {
                    Picker("Animation", selection: Binding { export.clipID } set: { export.choose(clip: $0) }.animation(.snappy(duration: 0.2))) {
                        Text("None").tag(UUID?.none)
                        ForEach(export.clips) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .fixedSize()
                }
            }
        }
    }

    /// One animation for every object that has any. They all play together.
    private func clipMenu(_ objects: [SceneObject]) -> some View {
        let clips = plan.clips
        return Menu {
            Toggle("None", isOn: Binding { clips.isEmpty } set: { if $0 { export.choose(clip: nil) } }.animation(.snappy(duration: 0.2)))
            ForEach(objects) { object in
                // The label of an inline picker is the title above it. The row around this menu hides all others.
                Picker(object.name, selection: Binding { clips[object.id]?.id } set: { export.choose(clip: $0, of: object.id) }.animation(.snappy(duration: 0.2))) {
                    ForEach(object.clips) { Text($0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.inline)
                .labelsVisibility(.visible)
            }
        } label: {
            MenuLabel(clips.isEmpty ? String(localized: "None") : objects.compactMap { clips[$0.id] }.names)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .padding(.trailing, 14)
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
            MenuLabel(plan.size.title)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.trailing, 14)
    }
}

/// Looks like the button of a picker.
private struct MenuLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 5) {
            Text(title).monospacedDigit().lineLimit(1).foregroundStyle(Color.primary)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).foregroundStyle(.tint)
        }
    }
}

/// Plays the animation, or drags it to the moment that the picture shows.
private struct MomentPicker: View {
    @Bindable var export: ExportController
    let clip: Clip

    private var time: Duration { .seconds(export.clipFrame / clip.rate) }

    var body: some View {
        HStack(spacing: 8) {
            BarButton(title: export.playsClip ? "Pause" : "Play", symbol: export.playsClip ? "pause.fill" : "play.fill") { export.playsClip.toggle() }
            Slider(value: Binding { export.clipFrame } set: { value in
                export.playsClip = false
                export.clipFrame = value
            }, in: 0...Double(max(clip.frameCount, 1))) { Text("Time") }
            Text(time, format: .units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.leading, -8)
        .padding(.bottom, 6)
    }
}

/// A round sample of a background.
struct Chip<Fill: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let fill: Fill

    var body: some View {
        Button(action: action) {
            Color.clear
                .overlay { fill }
                .clipShape(.circle)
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

private struct ColorChip: View {
    let colors: [RGBA]
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Chip(isChosen: isChosen, action: action) { LinearGradient(colors: colors.map { Color(cgColor: $0.cgColor) }, startPoint: .top, endPoint: .bottom) }
            .accessibilityLabel(colors.map { UIColor(cgColor: $0.cgColor).accessibilityName }.formatted())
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
