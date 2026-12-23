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

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "The file can’t be read.")
        case .empty: String(localized: "There is no model in the file.")
        case .tooLarge: String(localized: "The model has too many triangles.")
        }
    }
}

/// Turns 3D files into projects.
nonisolated enum ModelImport {
    /// Everything that can be chosen in a file picker. Folders are fine too, for files that lie next to their textures.
    static let contentTypes: [UTType] = ["glb", "gltf", "obj", "fbx", "usdz", "stl"].compactMap { UTType(filenameExtension: $0) } + [.folder]

    static func isModel(_ url: URL) -> Bool { ["glb", "gltf", "obj", "fbx", "usdz", "stl"].contains(url.pathExtension.lowercased()) }

    /// Finds all models among files and folders that were chosen together.
    @concurrent static func sources(in urls: [URL]) async -> [ModelSource] {
        urls.filter(isModel).map { ModelSource(file: $0, companions: urls.filter { !isModel($0) }, access: urls.map(ScopedAccess.init)) }
    }

    @concurrent static func read(_ source: ModelSource) async throws -> ImportedModel { throw ImportError.unreadable }
}
