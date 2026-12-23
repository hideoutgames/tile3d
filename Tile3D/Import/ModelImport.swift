import Foundation
import UniformTypeIdentifiers

/// A 3D file from another app, together with whatever it needs besides itself, such as its textures.
nonisolated struct ModelSource: Identifiable, Sendable {
    let id = UUID()
    var file: URL
    /// What was chosen along with it, or lies in the same folder.
    var companions: [URL] = []
    /// Keeps the files readable for as long as somebody holds on to this.
    var access: [ScopedAccess] = []

    var name: String { file.deletingPathExtension().lastPathComponent }
}

/// What a 3D file has become: a project of its own, ready for the library.
nonisolated struct ImportedModel: Sendable {
    var name: String
    var project: Project
}

/// Says in plain words why a file did not become a model.
nonisolated enum ImportError: LocalizedError, Equatable {
    case unreadable
    /// There is no surface in the file, only things such as cameras.
    case empty
    /// More triangles than the app can work with.
    case tooLarge
    /// The triangles are packed in a way that only some apps can read.
    case compressed
    /// A model is of no use without this file.
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "The file can’t be read.")
        case .empty: String(localized: "There is no model in the file.")
        case .tooLarge: String(localized: "The model has too many triangles.")
        case .compressed: String(localized: "The model is compressed. Export it again without compression.")
        case .missing(let name): String(localized: "The model needs the file “\(name)”. Choose both together.")
        }
    }
}

/// Turns 3D files into projects.
nonisolated enum ModelImport {
    /// Every kind of file that can become a model. When a folder has the same model in several of them, the first one wins.
    private static let formats = ["glb", "gltf", "fbx", "usdz", "usd", "usdc", "usda", "vox", "obj", "ply", "stl"]

    /// Everything that can be chosen in a file picker. Folders are fine too, for files that lie next to their textures.
    static let contentTypes: [UTType] = formats.compactMap { UTType(filenameExtension: $0) } + [.folder]

    static func isModel(_ url: URL) -> Bool { formats.contains(url.pathExtension.lowercased()) }

    /// Finds all models among files and folders that were chosen together.
    @concurrent static func sources(in urls: [URL]) async -> [ModelSource] {
        urls.filter(isModel).map { ModelSource(file: $0, companions: urls.filter { !isModel($0) }, access: urls.map(ScopedAccess.init)) }
    }

    @concurrent static func read(_ source: ModelSource) async throws -> ImportedModel {
        let files = ImportFiles(source)
        guard let data = ImportFiles.read(source.file) else { throw ImportError.unreadable }
        let scene = switch source.file.pathExtension.lowercased() {
        case "glb", "gltf": try GLTFReader.read(data, files: files)
        case "fbx": try FBXReader.read(data, files: files)
        case "usdz", "usd", "usdc", "usda": try USDReader.read(source.file)
        case "obj": try OBJReader.read(data, files: files)
        case "stl": try STLReader.read(data)
        case "ply": try PLYReader.read(data, files: files)
        case "vox": try VOXReader.read(data)
        default: throw ImportError.unreadable
        }
        try Task.checkCancellation()
        return ImportedModel(name: source.name, project: try ImportBuilder.project(from: scene, named: source.name))
    }
}
