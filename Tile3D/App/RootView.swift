import SwiftUI

/// The main menu, with the open project on top of it.
struct RootView: View {
    @State private var session: ProjectSession?
    @State private var isOpening = false
    @State private var failed = false
    /// The project to return to when the system closed the app in the background.
    @SceneStorage("project") private var last: String?
    @Namespace private var namespace
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HomeView(namespace: namespace, open: open, openFile: { open(ProjectStore.shared.add($0)) })
            .environment(\.isCovered, session != nil)
            .fullScreenCover(item: $session) { session in
                EditorScreen(session: session, close: close)
                    .navigationTransition(.zoom(sourceID: session.source, in: namespace))
                    // Drags belong to the canvas.
                    .interactiveDismissDisabled()
            }
            // The system can take the editor away as well, so closing happens here and nowhere else.
            .onChange(of: session) { old, _ in old?.close() }
            .onOpenURL { url in
                close()
                // The main menu turns pictures into new projects, and takes 3D files into the library.
                if !url.isPicture, !ModelImport.isModel(url) { open(ProjectStore.shared.add(url)) }
            }
            .alert("The project can’t be opened.", isPresented: $failed) {}
            .task {
                await ProjectStore.shared.reload()
                if session == nil, let last, let item = (ProjectStore.shared.items + Shelf.objects.items).first(where: { $0.id == last }) { open(item) }
            }
            .onChange(of: phase) {
                if phase == .active {
                    Task {
                        await ProjectStore.shared.reload()
                        await Shelf.objects.reload()
                    }
                } else { session?.save() }
            }
            .preferredColorScheme(CanvasSettings.shared.appearance.scheme)
    }

    private func open(_ item: ProjectItem) {
        guard !isOpening else { return }
        isOpening = true
        Task {
            let file = ProjectFile(item.url)
            if await file.openProject() {
                session = ProjectSession(file: file, item: item)
                last = item.id
            } else {
                failed = true
            }
            isOpening = false
        }
    }

    private func close() {
        session = nil
        last = nil
    }
}

extension EnvironmentValues {
    /// Whether an open project hides the main menu. The menu stays alive below it, so it has to stop moving by itself.
    @Entry var isCovered = false
}

/// The editor with its bar at the top.
private struct EditorScreen: View {
    @Bindable var session: ProjectSession
    let close: () -> Void

    var body: some View {
        NavigationStack {
            EditorView(editor: session.editor, share: session.item.url, close: close)
                .navigationTitle($session.name)
        }
    }
}
