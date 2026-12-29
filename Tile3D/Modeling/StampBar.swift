import SwiftUI

/// What the object brush paints with, and how much the copies differ.
struct StampBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    @State private var showsVariation = false

    var body: some View {
        sourceButton
        HStack(spacing: 2) {
            BarButton(title: "Variation", symbol: "dice", isOn: showsVariation || modeling.stamp.varies) { showsVariation.toggle() }
                .popover(isPresented: $showsVariation) { StampVariation(modeling: modeling).presentationCompactAdaptation(.popover) }
            BarButton(title: "Linked Copies", symbol: "link", isOn: modeling.stamp.isLinked) { modeling.stamp.isLinked.toggle() }
            BarButton(title: "Erase", symbol: "eraser", isOn: modeling.isErasingStamps) { modeling.isErasingStamps.toggle() }
        }
        .glassBar()
    }

    private var sourceButton: some View {
        let sources = modeling.stampSources
        return Button { modeling.showsStampSources.toggle() } label: {
            HStack(spacing: 6) {
                if sources.isEmpty {
                    Image(systemName: "tree").font(.system(size: 17, weight: .medium)).frame(width: 36, height: 36)
                } else {
                    HStack(spacing: -12) {
                        ForEach(sources.prefix(3), id: \.self) { StampPicture(editor: editor, source: $0).frame(width: 36, height: 36) }
                    }
                }
                title(sources).font(.callout.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.leading, 10)
            .padding(.trailing, 16)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Paint with")
        .popover(isPresented: $modeling.showsStampSources) { StampGallery(editor: editor, modeling: modeling).presentationCompactAdaptation(.popover) }
        .onAppear { if sources.isEmpty { modeling.showsStampSources = true } }
    }

    private func title(_ sources: [ObjectStamp.Source]) -> Text {
        switch sources.count {
        case 0: Text("Choose an Object")
        case 1: Text(verbatim: editor.stampName(sources[0]))
        default: Text("\(sources.count) Objects")
        }
    }
}

extension Editor {
    fileprivate func stampName(_ source: ObjectStamp.Source) -> String {
        switch source {
        case .object(let id): project.objects.first { $0.id == id }?.name ?? project.folder(id)?.name ?? ""
        case .library(let name): name
        }
    }
}

/// Everything that can be painted with: what stands in the scene, and what is in the library.
private struct StampGallery: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    private let shelf = Shelf.objects
    /// The same as in the main menu, where it can be changed.
    @AppStorage("library.order") private var order = ProjectOrder.date

    /// Folders as a whole, and then everything by itself. Linked copies all look the same, so one of them is enough.
    private var things: [ObjectStamp.Source] {
        let project = editor.project, folders = project.folders.map(\.id).filter { id in
            let inside = project.contents(ofFolder: id)
            return project.objects.count { inside.contains($0.id) && !$0.isEmpty } > 1 && project.canJoin([.folder(id)])
        }
        var groups: Set<UUID> = []
        let objects = project.objects.filter { object in
            guard !object.isEmpty else { return false }
            return object.link.map { groups.insert($0.group).inserted } ?? true
        }
        return (folders + objects.map(\.id)).map { .object($0) }
    }

    var body: some View {
        let scene = things, library = shelf.items(in: order).map { ObjectStamp.Source.library($0.name) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Paint with").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Toggle("Mix", systemImage: "shuffle", isOn: $modeling.stamp.mixes)
                    .toggleStyle(.button)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
            if scene.isEmpty, library.isEmpty {
                Text("Build something first, or save models to the library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !scene.isEmpty { section("Scene", scene) }
                        if !library.isEmpty { section("Library", library) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 380)
            }
        }
        .padding(16)
        .frame(width: 344)
        .task { await shelf.reload() }
    }

    private func section(_ title: LocalizedStringKey, _ sources: [ObjectStamp.Source]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(72), spacing: 8), count: 4), spacing: 8) {
                ForEach(sources, id: \.self) { source in card(source) }
            }
        }
    }

    private func card(_ source: ObjectStamp.Source) -> some View {
        let isChosen = modeling.stampSources.contains(source), name = editor.stampName(source)
        return Button { modeling.chooseStampSource(source) } label: {
            VStack(spacing: 3) {
                StampPicture(editor: editor, source: source).frame(width: 52, height: 52)
                Text(verbatim: name).font(.caption2).lineLimit(1).foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            .frame(width: 72, height: 78)
            .background { if isChosen { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.15)) } }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A small picture of something to paint with.
private struct StampPicture: View {
    let editor: Editor
    let source: ObjectStamp.Source
    @State private var image: UIImage?

    private var layers: [ModelLayer] {
        guard case .object(let id) = source else { return [] }
        let inside = editor.project.contents(ofFolder: id)
        return editor.project.objects.filter { $0.id == id || inside.contains($0.id) }.flatMap(\.layers)
    }

    private var key: [AnyHashable] { [source] + layers.flatMap { [$0.mesh.revision, $0.isVisible] as [AnyHashable] } }

    /// Files have one already.
    private var savedImage: UIImage? {
        guard case .library(let name) = source, let item = Shelf.objects.item(named: name) else { return nil }
        return Shelf.objects.picture(of: item)
    }

    var body: some View {
        ZStack {
            if let image = image ?? savedImage { Image(uiImage: image).resizable().scaledToFit() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) {
            guard case .object(let id) = source else { return }
            if image != nil { try? await Task.sleep(for: .milliseconds(400)) } else { await Task.yield() }
            guard !Task.isCancelled, let piece = editor.project.piece(id), let picture = await Renderer.picture(of: piece, size: 144) else { return }
            image = UIImage(cgImage: picture.cgImage)
        }
        .accessibilityHidden(true)
    }
}

/// How much chance there is in every copy.
private struct StampVariation: View {
    @Bindable var modeling: ModelingController

    var body: some View {
        VStack(spacing: 16) {
            row("Turn") {
                Picker("Turn", selection: $modeling.stamp.turn) {
                    ForEach(ObjectStamp.Turn.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            row("Size") {
                Slider(value: $modeling.stamp.variation, in: ObjectStamp.variations) { Text("Size") } minimumValueLabel: {
                    Image(systemName: "equal")
                } maximumValueLabel: {
                    Image(systemName: "plusminus")
                }
            }
            row("Distance") {
                Slider(value: $modeling.stamp.spacing, in: ObjectStamp.spacings) { Text("Distance") } minimumValueLabel: {
                    Image(systemName: "circle.grid.3x3.fill")
                } maximumValueLabel: {
                    Image(systemName: "circle.grid.2x2")
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(20)
        .frame(width: 340)
    }

    private func row(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 14) {
            Text(title).font(.callout).frame(width: 76, alignment: .leading).accessibilityHidden(true)
            content().imageScale(.small)
        }
        .frame(minHeight: 34)
    }
}
