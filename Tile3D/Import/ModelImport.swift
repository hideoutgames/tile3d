import Foundation
import UniformTypeIdentifiers

/// A 3D file from another app, together with whatever it needs besides itself, such as its textures.
nonisolated struct ModelSource: Identifiable, Sendable {
    let id = UUID()
    var file: URL
    /// What was chosen along with it, or lies in the same folder.
    var companions: [URL] = []
    /// Keeps the files readable for as long as somebody holds on to this.
    var access: [any AnyObject & Sendable] = []
    /// What it shares with all others that were chosen together.
    var kit: ImportScale?
    /// Says more than the name of the file.
    var title: String?

    var name: String { title ?? file.deletingPathExtension().lastPathComponent }
}

/// What a 3D file has become: a project of its own, ready for the library.
nonisolated struct ImportedModel: Sendable {
    var name: String
    var project: Project
    /// Files that this one speaks of, but that were not there. Models have plain colors instead of their textures, and maps leave out some tiles.
    var missing: [String] = []

    /// Tells how to bring them along. Nil when nothing is missing.
    var note: String? { missing.first.flatMap { ImportError.missing($0).errorDescription } }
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
    /// A ZIP file that asks for a password.
    case locked
    /// A ZIP file that was packed in a rare way, or is larger than any kit.
    case unpackFirst
    /// A map that is not seen straight from above.
    case tiltedMap
    /// The cells of a map are wider than high, or the other way around.
    case stretchedMap
    /// The tiles of a map are compressed in a way that the system does not know.
    case packedMap
    /// There is nothing on a map but notes for a game.
    case emptyMap
    case largeMap

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "The file can’t be read.")
        case .empty: String(localized: "There is no model in the file.")
        case .tooLarge: String(localized: "The model has too many triangles.")
        case .compressed: String(localized: "The model is compressed. Export it again without compression.")
        case .missing(let name) where ImportFiles.isPicture(name): String(localized: "The texture “\(name)” is missing. Choose the whole folder to bring it along.")
        case .missing(let name) where ImportFiles.isUseful(name): String(localized: "The file “\(name)” is missing. Choose the whole folder to bring it along.")
        // Something that only a drawing app understands.
        case .missing(let name): String(localized: "The picture “\(name)” can’t be read. Put a PNG with the same name beside it.")
        case .locked: String(localized: "The ZIP file has a password.")
        case .unpackFirst: String(localized: "The ZIP file can’t be opened here. Unpack it in Files first.")
        case .tiltedMap: String(localized: "Isometric and hexagonal maps can’t be opened, only those with square cells.")
        case .stretchedMap: String(localized: "The cells of the map are not square.")
        case .packedMap: String(localized: "The compression of the map is not supported. Save it with the tile layer format CSV.")
        case .emptyMap: String(localized: "There are no tiles on the map.")
        case .largeMap: String(localized: "The map is too large.")
        }
    }
}

/// Turns 3D files into projects.
nonisolated enum ModelImport {
    /// Every kind of file that can become a model. When a folder has the same model in several of them, the first one wins.
    private static let formats = ["glb", "gltf", "fbx", "usdz", "usd", "usdc", "usda", "vox", "obj", "ply", "stl"] + MapImport.formats

    /// Everything that can be chosen in a file picker. Folders and ZIP files bring the textures along.
    static let contentTypes: [UTType] = formats.compactMap { UTType(filenameExtension: $0) } + [.folder, .zip]

    static func isModel(_ url: URL) -> Bool { formats.contains(url.pathExtension.lowercased()) }

    /// Whether a file is a model or may bring some.
    static func canImport(_ url: URL) -> Bool { isModel(url) || ZipArchive.isArchive(url) }

    /// Whether something in a ZIP file is a model or may belong to one.
    static func isUseful(_ path: [String]) -> Bool {
        let name = path.last ?? "", type = (name as NSString).pathExtension.lowercased()
        return formats.contains(type) || ImportFiles.isUseful(name) || path.contains { $0.hasSuffix(".tile3d") }
    }

    /// Finds all models among files and folders that were chosen together.
    @concurrent static func sources(in urls: [URL]) async -> [ModelSource] {
        let access = urls.map(ScopedAccess.init)
        var models: [(file: URL, title: String?)] = [], others: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, files = isFolder ? files(in: url) : [url]
            let found = files.filter { isModel($0) && !(isFolder && MapImport.isBackup($0)) }
            models += isFolder ? best(of: found, in: url).map { ($0, title(of: $0, in: url)) } : found.map { ($0, nil) }
            others += files.filter { !isModel($0) }
        }
        var seen: Set<URL> = []
        var result = models.filter { seen.insert($0.file).inserted }.map { ModelSource(file: $0.file, companions: others, access: access, title: $0.title) }
        if let kit = await kit(of: result) { for index in result.indices { result[index].kit = kit } }
        return result
    }

    /// Looks at some of the models, spread over all of them, and finds the scale at which their parts fit together.
    private static func kit(of all: [ModelSource]) async -> ImportScale? {
        // Maps say themselves how large they are.
        let sources = all.filter { !MapImport.isMap($0.file) }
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

    /// Whether the name of a folder only says which app or format its files are for.
    private static func isTechnical(_ folder: String) -> Bool {
        !technicalNames.isDisjoint(with: folder.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static let technicalNames = Set(formats + ["dae", "blend", "blends", "unity", "unreal", "godot"])

    /// The folders that lead to a file, from the one that was chosen on.
    private static func folders(of file: URL, in folder: URL) -> [String] {
        Array(file.standardizedFileURL.pathComponents.dropFirst(folder.standardizedFileURL.pathComponents.count).dropLast())
    }

    /// Downloads from the web often have the same name for every model. The folder then tells what it is.
    private static func title(of model: URL, in folder: URL) -> String? {
        let empty: Set = ["scene", "model", "mesh", "object", "source", "export", "untitled"]
        guard empty.contains(model.deletingPathExtension().lastPathComponent.lowercased()) else { return nil }
        return ([folder.lastPathComponent] + folders(of: model, in: folder)).last { !empty.contains($0.lowercased()) && !isTechnical($0) }
    }

    /// Kits often bring every model in several formats, with a folder for each. Nobody wants to have them all.
    private static func best(of models: [URL], in folder: URL) -> [URL] {
        func key(_ model: URL) -> String {
            let folders = folders(of: model, in: folder).filter { !isTechnical($0) }
            return (folders + [model.deletingPathExtension().lastPathComponent]).joined(separator: "/").lowercased()
        }
        func rank(_ model: URL) -> Int { formats.firstIndex(of: model.pathExtension.lowercased()) ?? formats.count }
        let sorted = models.sorted { a, b in rank(a) == rank(b) ? a.path().localizedStandardCompare(b.path()) == .orderedAscending : rank(a) < rank(b) }
        var seen: Set<String> = []
        return sorted.filter { seen.insert(key($0)).inserted }.sorted { $0.path().localizedStandardCompare($1.path()) == .orderedAscending }
    }

    @concurrent static func read(_ source: ModelSource) async throws -> ImportedModel {
        guard !MapImport.isMap(source.file) else { return try MapImport.read(source) }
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
