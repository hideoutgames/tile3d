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
        ZStack {
            VStack(spacing: 0) {
                Picker("Export", selection: $export.tab.animation(.snappy(duration: 0.25))) {
                    ForEach(ExportTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .top], 14)
                .padding(.bottom, 10)

                VStack(spacing: 0) {
                    switch export.tab {
                    case .model: modelOptions
                    case .render: pictureOptions
                    }
                }
                .padding(.horizontal, 18)

                shareButton
                    .buttonStyle(.glassProminent)
                    .buttonSizing(.flexible)
                    .controlSize(.large)
                    .disabled(editor.project.isEmpty)
                    .padding(14)
            }
            .frame(width: 300)
            .glassPanel()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .onAppear { export.prepare() }
    }

    // MARK: Model

    @ViewBuilder private var modelOptions: some View {
        OptionRow("Format") {
            Picker("Format", selection: $export.format.animation(.snappy(duration: 0.2))) {
                ForEach(ModelFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 140)
        }
        if editor.project.hasRig {
            OptionRow("Rig") { Toggle("Rig", isOn: $export.options.includesRig) }
        }
        if !editor.project.clips.isEmpty {
            OptionRow("Animations") { Toggle("Animations", isOn: $export.options.includesAnimations) }
        }
        // FBX files cannot say this, so the app that opens them decides.
        if export.format == .glb {
            OptionRow("Double Sided") { Toggle("Double Sided", isOn: $export.options.isDoubleSided) }
        }
        OptionRow("Scale") {
            Text(Double(export.options.scale), format: .number.precision(.fractionLength(0...2)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Stepper("Scale", value: $export.options.scale, in: 0.25...16, step: 0.25)
        }
        OptionRow("Triangles", isLast: true) {
            Text(editor.project.layers.filter(\.isVisible).reduce(0) { $0 + $1.mesh.triangleCount }, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Picture

    @ViewBuilder private var pictureOptions: some View {
        OptionRow("Shape") {
            Picker("Shape", selection: $export.shape.animation(.snappy)) {
                ForEach(PictureShape.allCases) { Text($0.title).tag($0) }
            }
        }
        OptionRow("Size") {
            Picker("Size", selection: $export.resolution) {
                ForEach(ExportController.resolutions, id: \.self) { Text("\($0.formatted(.number.grouping(.never))) px").tag($0) }
            }
        }
        if !editor.project.clips.isEmpty {
            OptionRow("Pose") {
                Picker("Pose", selection: $export.pictureClipID.animation(.snappy(duration: 0.2))) {
                    Text("None").tag(UUID?.none)
                    ForEach(editor.project.clips) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if let clip = export.pictureClip {
                OptionRow("Frame") {
                    Slider(value: $export.pictureFrame, in: 0...Double(max(clip.frameCount, 1))) { Text("Frame") }
                        .frame(width: 170)
                }
            }
        }
        OptionRow("Background", isLast: true) {
            if export.hasBackground {
                ColorPicker("Color", selection: $export.background, supportsOpacity: false)
            }
            Toggle("Background", isOn: $export.hasBackground.animation(.snappy(duration: 0.2)))
        }
    }

    // MARK: Sharing

    @ViewBuilder private var shareButton: some View {
        let thumbnail = export.thumbnail ?? Image(systemName: "cube")
        switch export.tab {
        case .model:
            ShareLink(item: export.modelFile(named: name), preview: SharePreview("\(name).\(export.format.rawValue)", image: thumbnail)) {
                Label("Export", systemImage: "square.and.arrow.up")
            }
        case .render:
            ShareLink(item: PictureFile(name: name) { [export] in try await export.picture() }, preview: SharePreview("\(name).png", image: thumbnail)) {
                Label("Export", systemImage: "square.and.arrow.up")
            }
        }
    }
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

/// Dims everything that will not be in the picture.
struct PictureFrame: View {
    let export: ExportController

    var body: some View {
        GeometryReader { proxy in
            let area = area(in: proxy)
            Rectangle()
                .fill(.black.opacity(0.32))
                .reverseMask { Rectangle().frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY) }
                .overlay { Rectangle().strokeBorder(.white, lineWidth: 1.5).frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY) }
                .onChange(of: area, initial: true) {
                    export.pictureArea = area
                    export.canvasSize = proxy.size
                }
                .onAppear { export.fitPicture() }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The largest frame that fits between the floating controls.
    private func area(in proxy: GeometryProxy) -> CGRect {
        let size = proxy.size, isWide = size.width > size.height
        let clear = CGRect(x: 32, y: 110, width: size.width - (isWide ? 380 : 64), height: size.height - (isWide ? 150 : 480))
        guard clear.width > 40, clear.height > 40 else { return .zero }
        let place = isWide ? clear : clear.offsetBy(dx: 0, dy: 320)
        let width = min(place.width, place.height * export.shape.aspect), height = width / export.shape.aspect
        return CGRect(x: place.midX - width / 2, y: place.midY - height / 2, width: width, height: height)
    }
}

private extension View {
    /// Cuts a hole instead of keeping one.
    func reverseMask(@ViewBuilder _ mask: () -> some View) -> some View {
        self.mask {
            Rectangle().overlay { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}
