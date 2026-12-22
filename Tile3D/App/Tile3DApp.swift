import SwiftUI
import TipKit

@main
struct Tile3DApp: App {
    @State private var templates = TemplateChooser()

    init() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    var body: some Scene {
        DocumentGroup { (document: ProjectDocument) in
            EditorView(document: document)
        } makeDocument: { [templates] _, context in
            guard context.creationSource == .template else { return ProjectDocument(project: .tileSet()) }
            return ProjectDocument(project: try await templates.choose())
        }
        .commands { EditorCommands() }
        DocumentGroupLaunchScene("Tile3D") {
            NewDocumentButton("New Model")
            NewDocumentButton("Templates", source: .template)
                .sheet(isPresented: $templates.isChoosing, onDismiss: { templates.finish(with: nil) }) {
                    TemplatePicker { templates.finish(with: $0.project) }
                }
        } background: {
            Backdrop()
        } backgroundAccessoryView: { geometry in
            LaunchStage(geometry: geometry)
        }
    }
}

private extension DocumentCreationSource {
    static let template = DocumentCreationSource(id: "template")
}

/// Asks for a template while the system waits for a new document.
@Observable
final class TemplateChooser {
    var isChoosing = false
    @ObservationIgnored private var answer: CheckedContinuation<Project, any Error>?

    func choose() async throws -> Project {
        answer?.resume(throwing: CancellationError())
        return try await withCheckedThrowingContinuation { continuation in
            answer = continuation
            isChoosing = true
        }
    }

    /// Nil cancels, and no document gets made.
    func finish(with project: Project?) {
        guard let answer else { return }
        self.answer = nil
        if let project { answer.resume(returning: project) } else { answer.resume(throwing: CancellationError()) }
    }
}
