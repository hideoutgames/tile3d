import Observation
import UIKit

/// A project that can be opened.
nonisolated struct ProjectItem: Identifiable, Hashable, Sendable {
    var url: URL
    var modified: Date
    /// Lives outside the folder of the app, for example in iCloud Drive.
    var isElsewhere = false

    var id: String { url.standardizedFileURL.path(percentEncoded: false) }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// One of several versions of a file. The system only has them for files in iCloud.
protocol FileVersion: AnyObject {
    var url: URL { get }
    /// The device that has saved it.
    var localizedNameOfSavingComputer: String? { get }
    var isResolved: Bool { get set }
}

extension NSFileVersion: FileVersion {}

/// All projects: those in the folder of the app, which is visible in Files, and those opened from elsewhere.
@Observable
final class ProjectStore {
    static let shared = ProjectStore(folder: .documentsDirectory, defaults: .standard)

    /// The one changed last comes first.
    private(set) var items: [ProjectItem] = []

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pictures: [String: Picture] = [:]

    init(folder: URL, defaults: UserDefaults) {
        (self.folder, self.defaults) = (folder, defaults)
        items = Self.sorted(Self.projects(in: folder))
    }

    /// Looks for projects that came, went or changed outside the app.
    func reload() async {
        let bookmarks = self.bookmarks
        let (found, valid) = await Self.scan(folder, bookmarks)
        if valid != bookmarks { self.bookmarks = valid }
        if found != items { items = found }
    }

    @concurrent private nonisolated static func scan(_ folder: URL, _ bookmarks: [Data]) async -> (items: [ProjectItem], bookmarks: [Data]) {
        var items = projects(in: folder), valid: [Data] = []
        for bookmark in bookmarks {
            guard let url = resolve(bookmark), !items.contains(where: { $0.id == ProjectItem(url: url, modified: .now).id }) else { continue }
            let access = ScopedAccess(url)
            defer { withExtendedLifetime(access) {} }
            guard let date = modificationDate(of: url) else { continue }
            items.append(ProjectItem(url: url, modified: date, isElsewhere: true))
            valid.append(bookmark)
        }
        return (sorted(items), valid)
    }

    private nonisolated static func projects(in folder: URL) -> [ProjectItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "tile3d" }.map { ProjectItem(url: $0, modified: modificationDate(of: $0) ?? .distantPast) }
    }

    /// Saving replaces the files inside a project, which does not always touch the folder around them.
    private nonisolated static func modificationDate(of url: URL) -> Date? {
        [url, url.appending(path: ProjectPackage.projectFile)]
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    private nonisolated static func sorted(_ items: [ProjectItem]) -> [ProjectItem] { items.sorted { $0.modified > $1.modified } }

    // MARK: Changes

    /// A picture that is known already is saved right away. Projects that nobody changes would never get one otherwise.
    func create(_ project: Project, name: String, preview: PixelImage? = nil) throws -> ProjectItem {
        let url = freeURL(for: name)
        try ProjectPackage.write(project, preview: preview).write(to: url, options: .atomic, originalContentsURL: nil)
        return insert(url)
    }

    /// Works for the project that is open right now, too.
    @discardableResult
    func rename(_ item: ProjectItem, to name: String) async throws -> ProjectItem {
        let clean = Self.clean(name)
        guard !clean.isEmpty, clean != item.name else { return item }
        let next = freeURL(for: clean, in: item.url.deletingLastPathComponent())
        try await Self.move(item.url, to: next)
        if item.isElsewhere { bookmarks = bookmarks.filter { Self.resolve($0) != nil } }
        pictures[ProjectItem(url: next, modified: item.modified).id] = pictures.removeValue(forKey: item.id)
        let renamed = ProjectItem(url: next, modified: item.modified, isElsewhere: item.isElsewhere)
        items = items.map { $0.id == item.id ? renamed : $0 }
        return renamed
    }

    /// An open project hears about the move on the main thread, so waiting for it there would never end.
    @concurrent private nonisolated static func move(_ url: URL, to next: URL) async throws {
        let access = ScopedAccess(url)
        defer { withExtendedLifetime(access) {} }
        var problem: NSError?, moved: Result<Void, any Error> = .success(())
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forMoving, writingItemAt: next, options: .forReplacing, error: &problem) { old, new in
            moved = Result {
                try FileManager.default.moveItem(at: old, to: new)
                coordinator.item(at: old, didMoveTo: new)
            }
        }
        if let problem { throw problem }
        try moved.get()
    }

    /// The copy always goes to the folder of the app.
    @discardableResult
    func duplicate(_ item: ProjectItem) throws -> ProjectItem {
        let access = ScopedAccess(item.url)
        defer { withExtendedLifetime(access) {} }
        let url = freeURL(for: item.name)
        try FileManager.default.copyItem(at: item.url, to: url)
        return insert(url)
    }

    /// Deletes a project of the app. One from elsewhere only leaves the list.
    func delete(_ item: ProjectItem) throws {
        if item.isElsewhere {
            bookmarks = bookmarks.filter { bookmark in Self.resolve(bookmark).map { ProjectItem(url: $0, modified: .now).id != item.id } ?? false }
        } else {
            try FileManager.default.removeItem(at: item.url)
        }
        pictures[item.id] = nil
        items.removeAll { $0.id == item.id }
    }

    /// Remembers a file that was opened from Files, so that it is easy to find again.
    func add(_ url: URL) -> ProjectItem {
        if let known = items.first(where: { $0.id == ProjectItem(url: url, modified: .now).id }) { return known }
        let access = ScopedAccess(url)
        defer { withExtendedLifetime(access) {} }
        let item = ProjectItem(url: url, modified: Self.modificationDate(of: url) ?? .now, isElsewhere: true)
        if let bookmark = try? url.bookmarkData() { bookmarks.append(bookmark) }
        items = Self.sorted(items + [item])
        return item
    }

    // MARK: Versions from other devices

    /// Makes a project out of every version that another device has saved at the same time.
    func keepOtherVersions(of url: URL) async -> [SavedConflict] {
        await keep(NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [], of: url)
    }

    func keep(_ versions: [any FileVersion], of url: URL) async -> [SavedConflict] {
        let name = ProjectItem(url: url, modified: .now).name
        var result: [SavedConflict] = []
        for version in versions {
            let device = version.localizedNameOfSavingComputer
            let place = freeURL(for: device.map { "\(name) (\($0))" } ?? name)
            // A version that cannot be read right now stays where it is, and gets another chance the next time.
            guard (try? await Self.copy(version.url, to: place)) != nil else { continue }
            version.isResolved = true
            result.append(SavedConflict(device: device, copy: insert(place)))
        }
        return result
    }

    @concurrent private nonisolated static func copy(_ url: URL, to place: URL) async throws {
        var problem: NSError?, copied: Result<Void, any Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &problem) { source in
            copied = Result { try FileManager.default.copyItem(at: source, to: place) }
        }
        if let problem { throw problem }
        try copied.get()
    }

    private func insert(_ url: URL) -> ProjectItem {
        let item = ProjectItem(url: url, modified: .now)
        items.insert(item, at: 0)
        return item
    }

    // MARK: Names

    private static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-").replacing(":", with: "-")
    }

    /// Where a project with a name can go in the folder of the app.
    func newPlace(for name: String) -> URL { freeURL(for: name) }

    /// A place that is not taken yet.
    private func freeURL(for name: String, in place: URL? = nil) -> URL {
        let clean = Self.clean(name), base = clean.isEmpty ? String(localized: "Untitled") : clean
        // A copy of "Tower 2" is called "Tower 3", not "Tower 2 2".
        let parts = base.split(separator: " "), last = parts.last.flatMap { Int($0) }
        let stem = parts.count > 1 && last != nil ? parts.dropLast().joined(separator: " ") : base
        var number = max(last ?? 1, 1)
        func url(_ name: String) -> URL { (place ?? folder).appending(path: "\(name).tile3d", directoryHint: .isDirectory) }
        var result = url(base)
        while FileManager.default.fileExists(atPath: result.path(percentEncoded: false)) {
            number += 1
            result = url("\(stem) \(number)")
        }
        return result
    }

    // MARK: Files from elsewhere

    private var bookmarks: [Data] {
        get { defaults.array(forKey: "projects.elsewhere") as? [Data] ?? [] }
        set { defaults.set(newValue, forKey: "projects.elsewhere") }
    }

    private nonisolated static func resolve(_ bookmark: Data) -> URL? {
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
    }

    // MARK: Pictures

    @Observable
    final class Picture {
        fileprivate(set) var image: UIImage?
        /// Whether a missing picture means that there is nothing to see.
        fileprivate(set) var isLoaded = false
        @ObservationIgnored fileprivate var date: Date?
    }

    /// The picture that was saved with a project. Answers at once, and loads a missing or outdated one in the background.
    func picture(of item: ProjectItem) -> UIImage? {
        let picture = pictures[item.id] ?? Picture()
        pictures[item.id] = picture
        if picture.date != item.modified {
            picture.date = item.modified
            Task {
                var image = await Self.loadPicture(item.url)
                if image == nil { image = await Self.drawPicture(item.url) }
                if let image { picture.image = image }
                picture.isLoaded = true
            }
        }
        return picture.image
    }

    /// Whether a project is known to be empty, and not only waiting for its picture.
    func isEmpty(_ item: ProjectItem) -> Bool { pictures[item.id].map { $0.isLoaded && $0.image == nil } ?? false }

    /// For projects that were saved without a picture.
    private static func drawPicture(_ url: URL) async -> UIImage? {
        guard let project = try? await ProjectPackage.load(url), !project.isSceneEmpty else { return nil }
        return Renderer.thumbnail(of: project).map { UIImage(cgImage: $0.cgImage) }
    }

    @concurrent private nonisolated static func loadPicture(_ url: URL) async -> UIImage? {
        let access = ScopedAccess(url)
        defer { withExtendedLifetime(access) {} }
        let file = url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)
        return UIImage(contentsOfFile: file)?.preparingForDisplay()
    }
}
