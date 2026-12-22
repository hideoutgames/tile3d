import Foundation
import Observation
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let tile3DProject = UTType(exportedAs: "no.hideout.tile3d.project", conformingTo: .package)
}

/// Holds the project that a window shows.
@Observable
final class ProjectDocument {
    var project: Project

    init(project: Project) { self.project = project }
}

/// What gets written to disk.
nonisolated struct SavedProject: Sendable {
    enum Preview {
        /// Keeps the picture that is on disk already.
        case same
        case new(PixelImage?)
    }

    var project: Project
    var preview: Preview
}

/// The folder that a project is saved as: a JSON file, one PNG per pixel layer and a preview picture.
nonisolated enum ProjectPackage {
    static let projectFile = "Project.json"
    private static let imagesFolder = "Images"
    static let previewFile = "Preview.png"

    static func write(_ project: Project, preview: PixelImage? = nil) throws -> FileWrapper {
        try write(project, picture: preview?.pngData)
    }

    static func write(_ project: Project, picture: Data?) throws -> FileWrapper {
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
        if let picture { files[previewFile] = FileWrapper(regularFileWithContents: picture) }
        return FileWrapper(directoryWithFileWrappers: files)
    }

    static func read(_ wrapper: FileWrapper) throws -> Project {
        guard let data = wrapper.fileWrappers?[projectFile]?.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var project = try JSONDecoder().decode(Project.self, from: data)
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
