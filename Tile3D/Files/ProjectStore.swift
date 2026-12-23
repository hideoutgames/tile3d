import Observation
import UIKit

/// A project that can be opened.
nonisolated struct ProjectItem: Identifiable, Hashable, Sendable {
    let url: URL
    let modified: Date
    /// Lives outside the folder of the app, for example in iCloud Drive.
    let isElsewhere: Bool
    /// Lists of hundreds ask for these again and again, and working them out takes a while.
    let id: String
    let name: String

    init(url: URL, modified: Date, isElsewhere: Bool = false) {
        (self.url, self.modified, self.isElsewhere) = (url, modified, isElsewhere)
        id = url.standardizedFileURL.path(percentEncoded: false)
        name = url.deletingPathExtension().lastPathComponent
    }
}

/// One of several versions of a file. The system only has them for files in iCloud.
protocol FileVersion: AnyObject {
    var url: URL { get }
    /// The device that has saved it.
    var localizedNameOfSavingComputer: String? { get }
    var isResolved: Bool { get set }
}

extension NSFileVersion: FileVersion {}

/// The projects in a folder that is visible in Files. The main one also knows projects that were opened from elsewhere.
@Observable
final class ProjectStore {
    static let shared = ProjectStore(folder: .documentsDirectory, defaults: .standard)

    /// The one changed last comes first.
    private(set) var items: [ProjectItem] = [] {
        didSet {
            (itemsByName, names) = (nil, nil)
            revision += 1
        }
    }

    @ObservationIgnored let folder: URL
    /// Where projects from elsewhere are remembered. Nil when there are none.
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let pictureSize: CGFloat
    @ObservationIgnored private var pictures: [String: Picture] = [:]
    @ObservationIgnored private var pictureUses = 0
    @ObservationIgnored private var itemsByName: [ProjectItem]?
    @ObservationIgnored private var names: [String: ProjectItem]?
    @ObservationIgnored private var revision = 0

    /// `pictureSize` is how many pixels the pictures on the cards need.
    init(folder: URL, defaults: UserDefaults? = nil, pictureSize: CGFloat = 512) {
        (self.folder, self.defaults, self.pictureSize) = (folder, defaults, pictureSize)
        items = Self.sorted(Self.projects(in: folder))
    }

    /// Comparing hundreds of names takes longer than an image may take, so it only happens when something has changed.
    func items(in order: ProjectOrder) -> [ProjectItem] {
        let items = items
        guard order == .name else { return items }
        let sorted = itemsByName ?? items.map { ($0, $0.name) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
        itemsByName = sorted
        return sorted
    }

    /// Finds something in a folder by its name, which only exists once there.
    func item(named name: String) -> ProjectItem? {
        let items = items, names = names ?? Dictionary(items.map { ($0.name, $0) }) { first, _ in first }
        self.names = names
        return names[name]
    }

    /// Looks for projects that came, went or changed outside the app.
    func reload() async {
        let bookmarks = self.bookmarks, revision = revision
        let (found, valid) = await Self.scan(folder, bookmarks)
        // Something has come in or gone meanwhile, so what was found is out of date.
        guard revision == self.revision else { return await reload() }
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

    nonisolated static func setModificationDate(_ date: Date, of url: URL) {
        for file in [url, url.appending(path: ProjectPackage.projectFile)] {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path(percentEncoded: false))
        }
    }

    private nonisolated static func sorted(_ items: [ProjectItem]) -> [ProjectItem] { items.sorted { $0.modified > $1.modified } }

    // MARK: Changes

    /// A picture that is known already is saved right away. Projects that nobody changes would never get one otherwise.
    func create(_ project: Project, name: String, preview: PixelImage? = nil) throws -> ProjectItem {
        let url = freeURL(for: name)
        try ProjectPackage.write(project, preview: preview).write(to: url, options: .atomic, originalContentsURL: nil)
        let item = insert(url)
        if let preview { show(UIImage(cgImage: preview.cgImage), for: item) }
        return item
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
            // On an iPad, a file that moves to where it is already stands in its own way.
            guard old.standardizedFileURL != new.standardizedFileURL else { return }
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
        // It would be as old as its original otherwise, and go back to it.
        Self.setModificationDate(.now, of: url)
        return insert(url)
    }

    /// Deletes projects of the app. Those from elsewhere only leave the list.
    func delete(_ projects: [ProjectItem]) throws {
        // Removing hundreds of small files takes seconds. Moving them away does not, and the rest happens in the background.
        let trash = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        var gone: Set<ProjectItem.ID> = []
        defer {
            if projects.contains(where: \.isElsewhere) {
                bookmarks = bookmarks.filter { bookmark in Self.resolve(bookmark).map { !gone.contains(ProjectItem(url: $0, modified: .now).id) } ?? false }
            }
            for id in gone { pictures[id] = nil }
            items.removeAll { gone.contains($0.id) }
            Task { await Self.remove(trash) }
        }
        for item in projects {
            if !item.isElsewhere { try FileManager.default.moveItem(at: item.url, to: trash.appending(path: item.url.lastPathComponent)) }
            gone.insert(item.id)
        }
    }

    func delete(_ item: ProjectItem) throws { try delete([item]) }

    @concurrent private nonisolated static func remove(_ url: URL) async { try? FileManager.default.removeItem(at: url) }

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

    // MARK: Adding

    /// Takes projects in that are in the folder already.
    func insert(_ urls: [URL]) -> [ProjectItem] {
        let new = urls.map { ProjectItem(url: $0, modified: Self.modificationDate(of: $0) ?? .now) }, ids = Set(new.map(\.id))
        // Somebody may have looked into the folder in the meantime.
        items = Self.sorted(new + items.filter { !ids.contains($0.id) })
        return new
    }

    private func insert(_ url: URL) -> ProjectItem { insert([url])[0] }

    // MARK: Names

    private static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-").replacing(":", with: "-")
    }

    /// Where a project with a name can go in the folder of the app. People can delete that folder in Files, so it comes back first.
    func newPlace(for name: String) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return freeURL(for: name)
    }

    /// A place that is not taken yet.
    func freeURL(for name: String, in place: URL? = nil) -> URL {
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
        get { defaults?.array(forKey: "projects.elsewhere") as? [Data] ?? [] }
        set { defaults?.set(newValue, forKey: "projects.elsewhere") }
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
        @ObservationIgnored fileprivate var lastUse = 0
    }

    /// The picture that was saved with a project. Answers at once, and loads a missing or outdated one in the background.
    func picture(of item: ProjectItem) -> UIImage? {
        let picture = entry(for: item)
        if picture.date != item.modified {
            picture.date = item.modified
            Task {
                var image = await Self.loadPicture(item.url, size: pictureSize)
                if image == nil { image = await Self.drawPicture(item.url) }
                guard picture.date == item.modified else { return }
                if let image { picture.image = image }
                picture.isLoaded = true
            }
        }
        return picture.image
    }

    /// Whether a project is known to be empty, and not only waiting for its picture.
    func isEmpty(_ item: ProjectItem) -> Bool { pictures[item.id].map { $0.isLoaded && $0.image == nil } ?? false }

    private func show(_ image: UIImage, for item: ProjectItem) {
        let picture = entry(for: item)
        (picture.image, picture.isLoaded, picture.date) = (image, true, item.modified)
    }

    private func entry(for item: ProjectItem) -> Picture {
        let picture = pictures[item.id] ?? Picture()
        pictureUses += 1
        picture.lastUse = pictureUses
        pictures[item.id] = picture
        // Hundreds of pictures need a lot of memory, so the ones that nobody has seen for the longest time make room for others.
        let limit = Int(64_000_000 / (pictureSize * pictureSize * 4))
        if pictures.count > limit {
            for (id, _) in pictures.sorted(by: { $0.value.lastUse < $1.value.lastUse }).prefix(limit / 4) { pictures[id] = nil }
        }
        return picture
    }

    /// For projects that were saved without a picture.
    private static func drawPicture(_ url: URL) async -> UIImage? {
        guard let project = try? await ProjectPackage.load(url), !project.isSceneEmpty else { return nil }
        return await Renderer.picture(of: project).map { UIImage(cgImage: $0.cgImage) }
    }

    @concurrent private nonisolated static func loadPicture(_ url: URL, size: CGFloat) async -> UIImage? {
        let access = ScopedAccess(url)
        defer { withExtendedLifetime(access) {} }
        guard let image = UIImage(contentsOfFile: url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)) else { return nil }
        return image.size.width > size ? image.preparingThumbnail(of: CGSize(width: size, height: size * image.size.height / image.size.width)) : image.preparingForDisplay()
    }
}
