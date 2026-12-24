import Foundation

/// Finds and reads what a model needs besides its own file, such as its textures.
nonisolated struct ImportFiles: Sendable {
    let file: URL
    private let companions: [URL]

    init(_ source: ModelSource) { (file, companions) = (source.file, source.companions) }

    /// Waits for files that are still on their way from iCloud.
    static func read(_ url: URL) -> Data? {
        var result: Data?, problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &problem) { result = try? Data(contentsOf: $0, options: .mappedIfSafe) }
        return result ?? (try? Data(contentsOf: url, options: .mappedIfSafe))
    }

    func data(_ path: String) -> Data? { url(for: path).flatMap(Self.read) }

    /// The name that a path ends with. Paths come from any system, and some are written the way web addresses are.
    static func name(of path: String) -> String {
        let path = path.removingPercentEncoding ?? path
        return path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? path
    }

    /// Looks for a file by its name, because paths often lead to a folder on somebody else's computer. When several have
    /// that name, the one that shares most of its path wins.
    func url(for path: String) -> URL? {
        let name = Self.name(of: path).lowercased()
        guard !name.isEmpty else { return nil }
        let folders = (path.removingPercentEncoding ?? path).lowercased().split { $0 == "/" || $0 == "\\" }.dropLast().reversed()
        let home = file.deletingLastPathComponent().pathComponents
        func closeness(_ url: URL) -> Int {
            let place = url.deletingLastPathComponent().pathComponents
            let shared = zip(home, place).prefix { $0 == $1 }.count
            let named = zip(folders, place.reversed()).prefix { $0 == $1.lowercased() }.count
            return named * 100 + shared * 2 - place.count
        }
        func best(_ urls: [URL], _ fits: (URL) -> Bool) -> URL? { urls.filter(fits).max { closeness($0) < closeness($1) } }
        let isSame = { (url: URL) in url.lastPathComponent.lowercased() == name }
        if let known = best(companions, isSame) ?? best(neighbors, isSame) { return known }
        // Artists save their textures in one format and share them in another.
        let stem = (name as NSString).deletingPathExtension
        guard Self.isPicture(name) else { return nil }
        return best(pictures) { $0.deletingPathExtension().lastPathComponent.lowercased() == stem }
    }

    static func isPicture(_ name: String) -> Bool { pictureTypes.contains((name as NSString).pathExtension.lowercased()) }

    /// What models and maps may need besides pictures.
    static let companionTypes = ["mtl", "bin"] + MapImport.companions

    /// Whether a file may belong to a model or a map.
    static func isUseful(_ name: String) -> Bool { isPicture(name) || companionTypes.contains((name as NSString).pathExtension.lowercased()) }

    private static let pictureTypes: Set<String> = [
        "png", "jpg", "jpeg", "tga", "bmp", "gif", "webp", "tif", "tiff", "heic", "psd", "dds", "ktx", "ktx2", "exr", "hdr"
    ]

    var pictures: [URL] {
        (companions.isEmpty ? neighbors : companions).filter { Self.pictureTypes.subtracting(["dds", "ktx", "ktx2"]).contains($0.pathExtension.lowercased()) }
    }

    /// The only picture that was chosen, or one with a name that fits.
    func picture(named names: [String]) -> URL? {
        /// Without capitals, signs, and the word that says what kind of picture it is.
        func plain(_ name: String) -> String {
            let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
            return words.filter { !["texture", "tex", "diffuse", "albedo", "basecolor", "color", "col", "mat", "material"].contains($0) }.joined()
        }
        let pictures = pictures, wanted = Set(names.map(plain)).subtracting([""])
        if companions.count < 4, pictures.count == 1, !companions.isEmpty { return pictures[0] }
        return pictures.first { wanted.contains(plain($0.deletingPathExtension().lastPathComponent)) }
    }

    /// Whatever lies in the same folder or one below, as far as the system lets the app look there.
    private var neighbors: [URL] {
        func content(_ folder: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        }
        let files = content(file.deletingLastPathComponent())
        let folders = files.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return files + folders.prefix(20).flatMap(content)
    }
}
