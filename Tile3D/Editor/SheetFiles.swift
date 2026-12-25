import CryptoKit
import SwiftUI

/// Remembers on this device which file a sheet has its picture from. A project never says where files of somebody are.
@Observable
final class SheetFiles {
    static let shared = SheetFiles(defaults: .standard, versions: FileVersions(folder: .applicationSupportDirectory.appending(path: "Sheet Files", directoryHint: .isDirectory)))

    private struct Link: Codable {
        var sheet: UUID
        var name: String
        var bookmark: Data
        /// Nil when the whole picture is the sheet.
        var cut: SheetCut?
        /// Nil for a sheet that follows its file.
        var isAlone: Bool?
        /// The file the way it was when somebody looked into it last.
        var seen: Seen?
    }

    private struct Seen: Codable {
        var mark: FileMark
        var version: String
    }

    private static let key = "sheetFiles", most = 200
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let versions: FileVersions
    /// The latest ones come last.
    private var links: [Link] {
        didSet { defaults.set(try? JSONEncoder().encode(links), forKey: Self.key) }
    }

    init(defaults: UserDefaults, versions: FileVersions) {
        (self.defaults, self.versions) = (defaults, versions)
        links = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Link].self, from: $0) } ?? []
    }

    private func index(of sheet: UUID) -> Int? { links.lastIndex { $0.sheet == sheet } }

    /// The name of the file, for people.
    func name(of sheet: UUID) -> String? { index(of: sheet).map { links[$0].name } }
    func cut(of sheet: UUID) -> SheetCut? { index(of: sheet).flatMap { links[$0].cut } }

    func note(_ file: URL, for sheet: UUID, cut: SheetCut? = nil) {
        guard let bookmark = file.scopedBookmark else { return }
        links = (links.filter { $0.sheet != sheet } + [Link(sheet: sheet, name: file.lastPathComponent, bookmark: bookmark, cut: cut)]).suffix(Self.most)
    }

    func forget(_ sheet: UUID) { links.removeAll { $0.sheet == sheet } }

    /// Nil when the file is out of reach, which may only be true for a while.
    func file(of sheet: UUID) -> URL? {
        guard let index = index(of: sheet) else { return nil }
        var isOld = false
        guard let url = try? URL(resolvingBookmarkData: links[index].bookmark, bookmarkDataIsStale: &isOld) else { return nil }
        if isOld, let bookmark = url.scopedBookmark { (links[index].bookmark, links[index].name) = (bookmark, url.lastPathComponent) }
        return url
    }

    // MARK: Following

    /// Whether changes of the file come to the sheet on their own.
    func follows(_ sheet: UUID) -> Bool { index(of: sheet).map { links[$0].isAlone != true } ?? false }

    func setFollows(_ sheet: UUID, _ follows: Bool) { if let index = index(of: sheet) { links[index].isAlone = follows ? nil : true } }

    /// Which version of its file is there right now. Nil when it cannot be read.
    func version(of sheet: UUID) async -> String? {
        guard let file = file(of: sheet), let mark = await file.mark() else { return nil }
        if let index = index(of: sheet), let seen = links[index].seen, seen.mark == mark { return seen.version }
        guard let data = await file.latestContents() else { return nil }
        let version = await versions.keep(data, beside: Set(links.compactMap(\.seen?.version)))
        if let index = index(of: sheet) { links[index].seen = Seen(mark: mark, version: version) }
        return version
    }

    /// The picture of a version, together with the one from before. Nil when it is no picture, such as while the file is still being written.
    func news(for sheet: UUID, _ version: String, since old: String) async -> SheetNews? {
        await SheetNews.read(versions.data(of: version), since: versions.data(of: old), cut: cut(of: sheet))
    }

    /// Goes on once right away, and then whenever one of the files was saved somewhere else.
    func changes(of sheets: Set<UUID>) -> AsyncStream<Void> {
        let files = sheets.compactMap(file)
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watches = files.map { FileWatch($0) { continuation.yield() } }
            continuation.onTermination = { _ in watches.forEach { $0.stop() } }
            continuation.yield()
        }
    }
}

/// How the picture in a file became a sheet, so that it can be done again.
nonisolated struct SheetCut: Codable, Equatable, Sendable {
    /// Some pictures have a square for every pixel.
    var scale = 1
    /// Nil when nothing is between the tiles or around them.
    var grid: TileGrid?

    func callAsFunction(_ image: PixelImage) -> PixelImage {
        let small = scale > 1 && image.width % scale == 0 && image.height % scale == 0 ? image.reduced(by: scale) : image
        return grid?.pack(small) ?? small
    }
}

/// Two versions of the picture of a sheet.
nonisolated struct SheetNews: Sendable {
    var picture: PixelImage
    /// Nil when nobody knows any more what it looked like before.
    var old: PixelImage?
    var isExact: Bool

    @concurrent static func read(_ new: Data?, since old: Data?, cut: SheetCut?) async -> SheetNews? {
        guard let new = try? await PixelImage.forSheet(new) else { return nil }
        let old = try? await PixelImage.forSheet(old)
        return SheetNews(picture: cut?(new.image) ?? new.image, old: old.map { cut?($0.image) ?? $0.image }, isExact: new.isExact && old?.isExact ?? true)
    }
}

/// Tells without reading a file whether it is still the same.
nonisolated struct FileMark: Codable, Equatable, Sendable {
    var date: Date
    var size: Int
}

/// Keeps copies of files, because what is new in one can only be told beside the version from before.
nonisolated struct FileVersions: Sendable {
    let folder: URL
    var most = 200, mostBytes = 100 << 20

    /// Returns the name of the version, which is always the same for the same contents. The oldest copies go when there are too many, apart
    /// from those that somebody still needs.
    @concurrent func keep(_ data: Data, beside needed: Set<String>) async -> String {
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined(), file = folder.appending(path: name), manager = FileManager.default
        if manager.fileExists(atPath: file.path(percentEncoded: false)) {
            try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path(percentEncoded: false))
        } else {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            tidy(without: needed.union([name]))
        }
        return name
    }

    @concurrent func data(of name: String) async -> Data? { try? Data(contentsOf: folder.appending(path: name)) }

    private func tidy(without needed: Set<String>) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let known = files.map { file -> (file: URL, date: Date, size: Int) in
            let values = try? file.resourceValues(forKeys: keys)
            return (file, values?.contentModificationDate ?? .distantPast, values?.fileSize ?? 0)
        }
        var count = 0, bytes = 0
        for entry in known.sorted(by: { $0.date > $1.date }) {
            (count, bytes) = (count + 1, bytes + entry.size)
            if count > most || bytes > mostBytes, !needed.contains(entry.file.lastPathComponent) { try? FileManager.default.removeItem(at: entry.file) }
        }
    }
}

/// Notices when a file is saved somewhere else, such as in an app beside this one.
private nonisolated final class FileWatch: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let access: ScopedAccess
    private let changed: @Sendable () -> Void

    init(_ file: URL, changed: @escaping @Sendable () -> Void) {
        (presentedItemURL, access, self.changed) = (file, ScopedAccess(file), changed)
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func presentedItemDidChange() { changed() }
    func stop() { NSFileCoordinator.removeFilePresenter(self) }
}

nonisolated extension URL {
    /// What is in a file right now, also when it was changed on another device a moment ago.
    @concurrent func latestContents() async -> Data? {
        let access = ScopedAccess(self)
        defer { withExtendedLifetime(access) {} }
        var data: Data?, problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: self, error: &problem) { data = try? Data(contentsOf: $0) }
        return data
    }

    @concurrent fileprivate func mark() async -> FileMark? {
        let access = ScopedAccess(self)
        defer { withExtendedLifetime(access) {} }
        var url = self
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]), let date = values.contentModificationDate else { return nil }
        return FileMark(date: date, size: values.fileSize ?? 0)
    }

    fileprivate var scopedBookmark: Data? {
        let access = ScopedAccess(self)
        defer { withExtendedLifetime(access) {} }
        return try? bookmarkData()
    }
}
