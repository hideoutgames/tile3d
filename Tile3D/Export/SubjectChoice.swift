import SwiftUI

/// Which objects of the scene are exported. A few of them fit into a menu. Many get a list where people can search, which only makes the rows that
/// are in sight, because a menu with hundreds of entries would hold up the whole panel.
struct SubjectChoice: View {
    @Bindable var export: ExportController
    /// More than these are too many for a menu.
    static let most = 20

    var body: some View {
        let objects = export.objects
        if objects.count > Self.most {
            SubjectButton(export: export)
        } else {
            Picker("Objects", selection: $export.subject) {
                Text("All Together").tag(ExportSubject.scene)
                if export.kind == .model { Text("One File Each").tag(ExportSubject.each) }
                Divider()
                ForEach(objects) { Text($0.name).tag(ExportSubject.object($0.id)) }
            }
            .fixedSize()
        }
    }
}

private struct SubjectButton: View {
    let export: ExportController
    @State private var isOpen = false

    private var title: Text {
        switch export.subject {
        case .scene: Text("All Together")
        case .each: Text("One File Each")
        case .object(let id): Text(verbatim: export.objects.first { $0.id == id }?.name ?? "")
        }
    }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 5) {
                title.lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tint)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 180, minHeight: 44, alignment: .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen, arrowEdge: .trailing) {
            SubjectList(export: export) { isOpen = false }.presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel("Objects")
        .accessibilityValue(title)
    }
}

private struct SubjectList: View {
    let export: ExportController
    let close: () -> Void
    @State private var search = ""

    var body: some View {
        let objects = search.isEmpty ? export.objects : export.objects.filter { $0.name.localizedStandardContains(search) }, chosen = export.subject
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search", text: $search).autocorrectionDisabled().submitLabel(.search)
                if !search.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(.fill.tertiary, in: .capsule)
            .padding(12)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if search.isEmpty {
                            row(Text("All Together"), .scene, chosen)
                            if export.kind == .model { row(Text("One File Each"), .each, chosen) }
                            Divider().padding(.horizontal, 16).padding(.vertical, 4)
                        }
                        ForEach(objects) { row(Text(verbatim: $0.name), .object($0.id), chosen) }
                    }
                    .padding(.bottom, 8)
                }
                .overlay { if objects.isEmpty { Text("No Results").foregroundStyle(.secondary) } }
                .onAppear { if case .object = chosen { reader.scrollTo(chosen, anchor: .center) } }
            }
        }
        .frame(width: 290, height: 420)
    }

    private func row(_ title: Text, _ subject: ExportSubject, _ chosen: ExportSubject) -> some View {
        Button {
            export.subject = subject
            close()
        } label: {
            HStack {
                title.lineLimit(1)
                Spacer(minLength: 8)
                if subject == chosen { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .id(subject)
        .accessibilityAddTraits(subject == chosen ? .isSelected : [])
    }
}
