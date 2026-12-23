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
    /// What it shares with all others that were chosen together.
    var kit: ImportScale?

    var name: String { file.deletingPathExtension().lastPathComponent }
}

/// What a 3D file has become: a project of its own, ready for the library.
nonisolated struct ImportedModel: Sendable {
    var name: String
    var project: Project
    /// Textures that the file speaks of, but that were not there. The model has plain colors instead.
    var missing: [String] = []

    /// Tells how to bring them along. Nil when nothing is missing.
    var note: String? { missing.first.map { String(localized: "The texture “\($0)” is missing. Choose the whole folder to bring it along.") } }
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
        let access = urls.map(ScopedAccess.init)
        var models: [URL] = [], others: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, files = isFolder ? files(in: url) : [url]
            let found = files.filter(isModel)
            models += isFolder ? best(of: found, in: url) : found
            others += files.filter { !isModel($0) }
        }
        var seen: Set<URL> = [], result = models.filter { seen.insert($0).inserted }.map { ModelSource(file: $0, companions: others, access: access) }
        if let kit = await kit(of: result) { for index in result.indices { result[index].kit = kit } }
        return result
    }

    /// Looks at some of the models, spread over all of them, and finds the scale at which their parts fit together.
    private static func kit(of sources: [ModelSource]) async -> ImportScale? {
        guard sources.count > 1 else { return nil }
        let some = Set((0..<32).map { $0 * sources.count / 32 }).map { sources[$0] }.filter { source in
            // Large ones take their time, and do not come in kits.
            ((try? source.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 6 << 20
        }
        let measures = await withTaskGroup(of: ImportScale.Measure?.self) { group in
            for source in some { group.addTask { (try? scene(of: source)).flatMap { ImportBuilder.measure($0) } } }
            return await group.reduce(into: []) { $0 += $1.map { [$0] } ?? [] }
        }
        return ImportScale(kit: measures)
    }

    /// Everything in a folder and the folders in it, up to a number that no kit of models has.
    private static func files(in folder: URL) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let content = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: options) else { return [] }
        var result: [URL] = []
        for case let url as URL in content where result.count < 50_000 {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { result.append(url) }
        }
        return result
    }

    /// Kits often bring every model in several formats, with a folder for each. Nobody wants to have them all.
    private static func best(of models: [URL], in folder: URL) -> [URL] {
        let words = Set(formats + ["dae", "blend", "blends", "unity", "unreal", "godot"]), start = folder.standardizedFileURL.pathComponents.count
        func key(_ model: URL) -> String {
            let folders = model.standardizedFileURL.pathComponents.dropFirst(start).dropLast().map { $0.lowercased() }.filter { name in
                words.isDisjoint(with: name.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            }
            return (folders + [model.deletingPathExtension().lastPathComponent.lowercased()]).joined(separator: "/")
        }
        func rank(_ model: URL) -> Int { formats.firstIndex(of: model.pathExtension.lowercased()) ?? formats.count }
        let sorted = models.sorted { a, b in rank(a) == rank(b) ? a.path().localizedStandardCompare(b.path()) == .orderedAscending : rank(a) < rank(b) }
        var seen: Set<String> = []
        return sorted.filter { seen.insert(key($0)).inserted }.sorted { $0.path().localizedStandardCompare($1.path()) == .orderedAscending }
    }

    @concurrent static func read(_ source: ModelSource) async throws -> ImportedModel {
        let scene = try scene(of: source)
        return ImportedModel(name: source.name, project: try ImportBuilder.project(from: scene, named: source.name, kit: source.kit), missing: scene.missingPictures)
    }

    private static func scene(of source: ModelSource) throws -> ImportScene {
        let files = ImportFiles(source)
        guard let data = ImportFiles.read(source.file) else { throw ImportError.unreadable }
        var scene = switch source.file.pathExtension.lowercased() {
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
        scene.addLoosePictures(from: files)
        scene.restoreSheets()
        return scene
    }
}
