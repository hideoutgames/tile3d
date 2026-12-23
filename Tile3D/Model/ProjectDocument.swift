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
    /// How the tools were left when the project was saved.
    @ObservationIgnored var tools: ToolMemory?
    /// Pictures to build from. They belong to the project, but not to the model.
    var references: [Reference] = []

    init(project: Project) { self.project = project }
}

/// What gets written to disk.
nonisolated struct SavedProject: Sendable {
    var project: Project
    var preview: PixelImage?
    /// A `ToolMemory`, ready to be written.
    var tools: Data?
    var references: [Reference] = []
}

/// The folder that a project is saved as: a JSON file, one PNG per pixel layer, a preview picture, how the tools were left, and pictures
/// to build from.
nonisolated enum ProjectPackage {
    static let projectFile = "Project.json"
    private static let imagesFolder = "Images"
    static let previewFile = "Preview.png"
    static let toolsFile = "Tools.json"
    private static let referencesFolder = "References"
    private static let referencesFile = "References.json"

    static func write(_ project: Project, preview: PixelImage? = nil, tools: Data? = nil, references: [Reference] = []) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var images: [String: FileWrapper] = [:]
        for layer in project.sheets.flatMap(\.bitmaps) {
            images["\(layer.id.uuidString).png"] = FileWrapper(regularFileWithContents: layer.image.pngData)
        }
        var files = [
            projectFile: FileWrapper(regularFileWithContents: try encoder.encode(project)),
            imagesFolder: FileWrapper(directoryWithFileWrappers: images)
        ]
        if let preview { files[previewFile] = FileWrapper(regularFileWithContents: preview.pngData) }
        if let tools { files[toolsFile] = FileWrapper(regularFileWithContents: tools) }
        if !references.isEmpty {
            var pictures = Dictionary(uniqueKeysWithValues: references.map { ($0.id.uuidString, FileWrapper(regularFileWithContents: $0.picture)) })
            pictures[referencesFile] = FileWrapper(regularFileWithContents: try encoder.encode(references))
            files[referencesFolder] = FileWrapper(directoryWithFileWrappers: pictures)
        }
        return FileWrapper(directoryWithFileWrappers: files)
    }

    static func tools(in wrapper: FileWrapper) -> Data? { wrapper.fileWrappers?[toolsFile]?.regularFileContents }

    /// Pictures that cannot be read are no reason to refuse a project.
    static func references(in wrapper: FileWrapper) -> [Reference] {
        guard let files = wrapper.fileWrappers?[referencesFolder]?.fileWrappers, let list = files[referencesFile]?.regularFileContents,
              let references = try? JSONDecoder().decode([Reference].self, from: list) else { return [] }
        return references.compactMap { reference in
            files[reference.id.uuidString]?.regularFileContents.map { picture in
                var reference = reference
                reference.picture = picture
                return reference
            }
        }
    }

    static func read(_ wrapper: FileWrapper) throws -> Project {
        guard let data = wrapper.fileWrappers?[projectFile]?.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var project = try JSONDecoder().decode(Project.self, from: data)
        let images = wrapper.fileWrappers?[imagesFolder]?.fileWrappers ?? [:]
        for sheet in project.sheets.indices {
            let width = project.sheets[sheet].width, height = project.sheets[sheet].height
            project.sheets[sheet].updateBitmaps { layer in
                let file = images["\(layer.id.uuidString).png"]?.regularFileContents
                let image = file.flatMap(PixelImage.init(data:)) ?? PixelImage(width: width, height: height)
                layer.image = image.width == width && image.height == height ? image : image.resized(width: width, height: height)
            }
        }
        return project
    }
}
