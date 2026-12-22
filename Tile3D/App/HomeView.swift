import SwiftUI

/// All projects, and the way to a new one.
struct HomeView: View {
    let namespace: Namespace.ID
    let open: (ProjectItem) -> Void
    let openFile: (URL) -> Void
    @State private var store = ProjectStore.shared
    @State private var isChoosing = false
    @State private var isImporting = false
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 24)], spacing: 28) {
                    ForEach(store.items) { item in
                        Button { open(item) } label: {
                            ModelCard(title: Text(item.name)) { SavedPicture(image: store.picture(of: item)) }
                        }
                        .buttonStyle(CardButtonStyle())
                        .matchedTransitionSource(id: item.id, in: namespace)
                        .contextMenu {
                            Button("Duplicate", systemImage: "plus.square.on.square") { _ = try? store.duplicate(item) }
                            ShareLink(item: item.url)
                            Button("Delete", systemImage: "trash", role: .destructive) { try? store.delete(item) }
                        }
                    }
                }
                .padding(28)
            }
            .navigationTitle("Tile3D")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Open", systemImage: "folder") { isImporting = true }
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Project", systemImage: "plus") { isChoosing = true }.buttonStyle(.glassProminent)
                }
            }
        }
        .sheet(isPresented: $isChoosing) {
            TemplatePicker { project in
                if let project, let item = try? store.create(project, name: String(localized: "Untitled")) { open(item) }
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.tile3DProject]) { result in
            if let url = try? result.get() { openFile(url) }
        }
    }
}
