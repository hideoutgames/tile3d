import CryptoKit
import Observation
import Synchronization
import UIKit

/// The pictures on the cards of a folder with projects.
///
/// They come from the disk in the background. That begins as soon as the app starts, so they are there before the main menu has put its cards in
/// their places.
final class ProjectPictures {
    @Observable
    final class Picture {
        fileprivate(set) var image: UIImage?
        /// Whether a missing picture means that there is nothing to see.
        fileprivate(set) var isLoaded = false
        @ObservationIgnored fileprivate var date: Date?
        @ObservationIgnored fileprivate var lastUse = 0
        @ObservationIgnored fileprivate var reading: PictureReading?
    }

    /// How many pixels a picture needs.
    private let size: CGFloat
    private var pictures: [ProjectItem.ID: Picture] = [:]
    private var uses = 0
    /// Hundreds of pictures need a lot of memory.
    private var limit: Int { Int(64_000_000 / (size * size * 4)) }
    /// About as many cards as a screen shows.
    private static let screen = 24

    init(size: CGFloat) { self.size = size }

    // MARK: Looking

    /// Answers at once. A picture that is missing or out of date comes in the background, and an old one stays until then.
    func picture(of item: ProjectItem) -> UIImage? {
        let picture = entry(for: item)
        uses += 1
        picture.lastUse = uses
        load(picture, of: item, .userInitiated)
        // Whoever asks has to hear when it changes. It can be there before the main thread has had time to notice.
        let known = picture.image
        return picture.reading?.image ?? known
    }

    /// Whether a project is known to be empty, and not only waiting for its picture.
    func isEmpty(_ item: ProjectItem) -> Bool {
        guard let picture = pictures[item.id] else { return false }
        return picture.isLoaded && picture.image == nil || picture.reading?.isNothing == true
    }

    /// Gets pictures that somebody will see soon.
    func prepare(_ items: some Sequence<ProjectItem>, _ priority: TaskPriority = .utility) {
        for item in items.prefix(max(limit - Self.screen, Self.screen)) {
            let picture = entry(for: item)
            // Those on screen matter more.
            picture.lastUse = max(picture.lastUse, uses - Self.screen)
            load(picture, of: item, priority)
        }
    }

    /// Shows a picture that has just been drawn, before the project is on disk with it.
    func show(_ image: UIImage, for item: ProjectItem) {
        let picture = entry(for: item)
        // The project may have been saved in the meantime, and then its file knows better.
        guard picture.date == nil || picture.date == item.modified else { return }
        picture.date = item.modified
        finish(picture, image)
    }

    // MARK: Changes

    func move(_ old: ProjectItem.ID, to new: ProjectItem.ID) { pictures[new] = pictures.removeValue(forKey: old) }
    func forget(_ ids: Set<ProjectItem.ID>) { for id in ids { pictures[id] = nil } }

    private func entry(for item: ProjectItem) -> Picture {
        if let known = pictures[item.id] { return known }
        // The ones that nobody has seen for the longest time make room for others.
        if pictures.count >= limit {
            let old = pictures.filter { $0.value.lastUse <= uses - Self.screen }.sorted { $0.value.lastUse < $1.value.lastUse }
            for (id, _) in old.prefix(limit / 4) { pictures[id] = nil }
        }
        let picture = Picture()
        pictures[item.id] = picture
        return picture
    }

    // MARK: Loading

    private func load(_ picture: Picture, of item: ProjectItem, _ priority: TaskPriority) {
        guard picture.date != item.modified else {
            // Somebody waits for it now.
            picture.reading?.hurry(priority)
            return
        }
        picture.date = item.modified
        let reading = PictureReading(item, size: size, priority)
        picture.reading = reading
        Task(priority: priority) {
            let found = await reading.found
            guard picture.date == item.modified else { return }
            switch found {
            case .image(let image): finish(picture, image)
            case .nothing: finish(picture, nil)
            case .missing: draw(picture, of: item)
            }
        }
    }

    private func finish(_ picture: Picture, _ image: UIImage?) {
        if picture.image !== image { picture.image = image }
        if !picture.isLoaded { picture.isLoaded = true }
        picture.reading = nil
    }

    /// Projects that were saved without a picture wait in line. Drawing one takes as long as reading many.
    private static var line: Task<Void, Never>?

    private func draw(_ picture: Picture, of item: ProjectItem) {
        Self.line = Task(priority: .utility) { [before = Self.line] in
            await before?.value
            guard picture.date == item.modified, let project = try? await ProjectPackage.load(item.url) else { return }
            // Without these, everything else would have to wait until they are ready.
            await RenderPipelines.prepare()
            let drawn = project.isSceneEmpty ? nil : await Renderer.picture(of: project)
            guard picture.date == item.modified else { return }
            finish(picture, drawn.map { UIImage(cgImage: $0.cgImage) })
            if project.isSceneEmpty || drawn != nil { await DrawnPictures.keep(drawn, of: item) }
        }
    }
}

/// A picture on its way from the disk.
nonisolated final class PictureReading: Sendable {
    enum Found: Sendable {
        case image(UIImage)
        /// The project is empty.
        case nothing
        /// The project was saved without a picture.
        case missing
    }

    private let task: Task<Found, Never>
    private let result: Result
    private let priority: Mutex<TaskPriority>

    private final class Result: Sendable { let found = Mutex<Found?>(nil) }

    /// Files somewhere else, such as in iCloud Drive, can take very long. They wait for each other, and never keep anything else from being read.
    private static let elsewhere = Mutex<Task<Found, Never>?>(nil)

    init(_ item: ProjectItem, size: CGFloat, _ priority: TaskPriority) {
        let result = Result()
        func start(after before: Task<Found, Never>?) -> Task<Found, Never> {
            Task.detached(priority: priority) {
                _ = await before?.value
                let found = Self.read(item, size: size)
                result.found.withLock { $0 = found }
                return found
            }
        }
        if item.isElsewhere {
            task = Self.elsewhere.withLock { last in
                let next = start(after: last)
                last = next
                return next
            }
        } else {
            task = start(after: nil)
        }
        self.result = result
        self.priority = Mutex(priority)
    }

    /// The picture as soon as it is there, without waiting for it.
    var image: UIImage? { if case .image(let image) = result.found.withLock({ $0 }) { image } else { nil } }
    var isNothing: Bool { if case .nothing = result.found.withLock({ $0 }) { true } else { false } }
    var found: Found { get async { await task.value } }

    /// Lets it come sooner. A task is as urgent as the most urgent one that waits for it.
    func hurry(_ priority: TaskPriority) {
        let isMoreUrgent = self.priority.withLock { known in
            guard priority > known else { return false }
            known = priority
            return true
        }
        if isMoreUrgent { Task.detached(priority: priority) { [task] in _ = await task.value } }
    }

    private static func read(_ item: ProjectItem, size: CGFloat) -> Found {
        let access = ScopedAccess(item.url)
        defer { withExtendedLifetime(access) {} }
        guard let image = UIImage(contentsOfFile: item.url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)) else { return DrawnPictures.find(item) }
        let ready = image.size.width > size ? image.preparingThumbnail(of: CGSize(width: size, height: size * image.size.height / image.size.width)) : image.preparingForDisplay()
        return .image(ready ?? image)
    }
}

/// Pictures of projects that were saved without one, for example because the app was gone before people had left the project. The app draws them
/// itself, and keeps them so that it only has to do that once. The system may take them away when it needs the room.
nonisolated enum DrawnPictures {
    private static let folder = URL.cachesDirectory.appending(path: "Pictures", directoryHint: .isDirectory)
    private static let most = 200

    /// Every version of a project has a place of its own. The folder of the app is somewhere else after every update, so that part is left out.
    private static func place(of item: ProjectItem) -> URL {
        let path = item.id.replacing(URL.homeDirectory.standardizedFileURL.path(percentEncoded: false), with: "~/")
        let name = SHA256.hash(data: Data("\(path) \(item.modified.timeIntervalSinceReferenceDate)".utf8)).map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
        return folder.appending(path: name)
    }

    /// An empty file stands for an empty project.
    static func find(_ item: ProjectItem) -> PictureReading.Found {
        guard let data = try? Data(contentsOf: place(of: item)) else { return .missing }
        if data.isEmpty { return .nothing }
        return UIImage(data: data).map { .image($0.preparingForDisplay() ?? $0) } ?? .missing
    }

    @concurrent static func keep(_ picture: PixelImage?, of item: ProjectItem) async {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (picture?.pngData ?? Data()).write(to: place(of: item), options: .atomic)
        guard let all = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]), all.count > most else { return }
        let dates = all.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (old, _) in dates.sorted(by: { $0.1 < $1.1 }).prefix(all.count - most * 3 / 4) { try? files.removeItem(at: old) }
    }
}
