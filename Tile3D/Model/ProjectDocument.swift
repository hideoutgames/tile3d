import Observation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let tile3DProject = UTType(exportedAs: "no.hideout.tile3d.project", conformingTo: .package)
}

@Observable
final class ProjectDocument: Document {
    nonisolated static let readableContentTypes: [UTType] = [.tile3DProject]
    nonisolated static let writableContentTypes: [UTType] = [.tile3DProject]

    var project: Project

    init(project: Project = .starter()) {
        self.project = project
    }

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<Project> {
        FileWrapperDocumentReader(configuration) { try ProjectPackage.read($0) }
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<SavedProject> {
        FileWrapperDocumentWriter(configuration) { saved, _ in try ProjectPackage.write(saved.project, preview: saved.preview) }
    }

    func snapshot(contentType: UTType) async throws -> sending SavedProject {
        SavedProject(project: project, preview: Renderer.thumbnail(of: project))
    }

    func apply(snapshot: sending Project, previous: sending Project?) async throws { project = snapshot }
}

/// What gets written to disk.
nonisolated struct SavedProject: Sendable {
    var project: Project
    var preview: PixelImage?
}

/// The folder that a project is saved as: a JSON file, one PNG per pixel layer and a preview picture.
nonisolated enum ProjectPackage {
    private static let projectFile = "Project.json"
    private static let imagesFolder = "Images"
    static let previewFile = "Preview.png"

    static func write(_ project: Project, preview: PixelImage? = nil) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var images: [String: FileWrapper] = [:]
        for layer in project.sheets.flatMap(\.layers) {
            images["\(layer.id.uuidString).png"] = FileWrapper(regularFileWithContents: layer.image.pngData)
        }
        var files = [
            projectFile: FileWrapper(regularFileWithContents: try encoder.encode(project)),
            imagesFolder: FileWrapper(directoryWithFileWrappers: images)
        ]
        if let preview { files[previewFile] = FileWrapper(regularFileWithContents: preview.pngData) }
        return FileWrapper(directoryWithFileWrappers: files)
    }

    static func read(_ wrapper: FileWrapper) throws -> Project {
        guard let data = wrapper.fileWrappers?[projectFile]?.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var project = try JSONDecoder().decode(Project.self, from: data)
        guard project.version <= Project.currentVersion else { throw CocoaError(.fileReadUnknown) }
        let images = wrapper.fileWrappers?[imagesFolder]?.fileWrappers ?? [:]
        for sheet in project.sheets.indices {
            let size = project.sheets[sheet]
            for layer in size.layers.indices {
                let file = images["\(size.layers[layer].id.uuidString).png"]?.regularFileContents
                let image = file.flatMap(PixelImage.init(data:)) ?? PixelImage(width: size.width, height: size.height)
                project.sheets[sheet].layers[layer].image = image.width == size.width && image.height == size.height
                    ? image : image.resized(width: size.width, height: size.height)
            }
        }
        return project
    }
}
