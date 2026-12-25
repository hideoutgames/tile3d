import PhotosUI
import SwiftUI

/// Remembers on this device which file a sheet has its picture from. A project never says where files of somebody are.
@Observable
final class SheetFiles {
    static let shared = SheetFiles(defaults: .standard)

    private struct Link: Codable {
        var sheet: UUID
        var name: String
        var bookmark: Data
    }

    private static let key = "sheetFiles", most = 200
    @ObservationIgnored private let defaults: UserDefaults
    /// The latest ones come last.
    private var links: [Link] {
        didSet { defaults.set(try? JSONEncoder().encode(links), forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        links = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Link].self, from: $0) } ?? []
    }

    /// The name of the file, for people.
    func name(of sheet: UUID) -> String? { links.last { $0.sheet == sheet }?.name }

    func note(_ file: URL, for sheet: UUID) {
        let access = ScopedAccess(file)
        defer { withExtendedLifetime(access) {} }
        guard let bookmark = try? file.bookmarkData() else { return }
        links = (links.filter { $0.sheet != sheet } + [Link(sheet: sheet, name: file.lastPathComponent, bookmark: bookmark)]).suffix(Self.most)
    }

    /// Nil when the file is gone. It is forgotten then.
    func file(of sheet: UUID) -> URL? {
        guard let link = links.last(where: { $0.sheet == sheet }) else { return nil }
        var isOld = false
        guard let url = try? URL(resolvingBookmarkData: link.bookmark, bookmarkDataIsStale: &isOld) else {
            links.removeAll { $0.sheet == sheet }
            return nil
        }
        if isOld { note(url, for: sheet) }
        return url
    }
}

private nonisolated extension URL {
    /// What is in a file right now, also when it was changed on another device a moment ago.
    @concurrent func latestContents() async -> Data? {
        let access = ScopedAccess(self)
        defer { withExtendedLifetime(access) {} }
        var data: Data?, problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: self, error: &problem) { data = try? Data(contentsOf: $0) }
        return data
    }
}

extension Editor {
    /// Shows pictures from files on the sheets. One goes onto the active sheet, and several find theirs by their names.
    func replaceSheets(with files: [URL], links: SheetFiles? = nil) async {
        let ways = files.count == 1 ? activeSheet.map { [(file: 0, sheet: $0.id)] } ?? [] : project.sheets(named: files.map { $0.deletingPathExtension().lastPathComponent })
        guard !ways.isEmpty else { return refuse(SheetUpdateError.unknownNames) }
        var pictures: [(sheet: UUID, data: Data?)] = []
        for way in ways { pictures.append((way.sheet, await files[way.file].latestContents())) }
        guard await replacePictures(pictures) else { return }
        for way in ways { (links ?? .shared).note(files[way.file], for: way.sheet) }
    }

    /// Reads the file again that the active sheet has its picture from.
    func reloadSheet(links: SheetFiles? = nil) async {
        guard let sheet = activeSheet?.id else { return }
        guard let file = (links ?? .shared).file(of: sheet), let data = await file.latestContents() else { return refuse(SheetUpdateError.fileIsGone) }
        await replacePictures([(sheet, data)])
    }

    /// All of them together are one step. Returns whether every picture could be read.
    @discardableResult
    func replacePictures(_ pictures: [(sheet: UUID, data: Data?)]) async -> Bool {
        var images: [(sheet: UUID, picture: (image: PixelImage, isExact: Bool))] = []
        do {
            for picture in pictures { images.append((picture.sheet, try await PixelImage.forSheet(picture.data))) }
        } catch {
            refuse(error)
            return false
        }
        pixels.cancel()
        var next = project, isNew = false
        for (id, picture) in images {
            guard let index = next.sheetIndex(id) else { continue }
            if next.sheets[index].take(picture.image, isExact: picture.isExact) { isNew = true }
        }
        if isNew { change(StepName("Replace Picture", "photo")) { $0 = next } }
        notice = isNew ? Notice(text: "Updated", symbol: "checkmark") : Notice(text: "Nothing Has Changed", symbol: "equal")
        return true
    }

    private func refuse(_ error: any Error) { problem = Problem(title: "The picture can’t be used.", error) }
}

/// Asks where the new picture of a sheet should come from, for the menu of that sheet.
struct SheetReplacing: ViewModifier {
    let editor: Editor
    @Binding var asksForFiles: Bool
    @Binding var asksForPhoto: Bool
    @State private var photo: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $asksForFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                if let files = try? result.get(), !files.isEmpty { Task { await editor.replaceSheets(with: files) } }
            }
            .photosPicker(isPresented: $asksForPhoto, selection: $photo, matching: .images, preferredItemEncoding: .current)
            .onChange(of: photo) { _, item in
                guard let item, let sheet = editor.activeSheet?.id else { return }
                photo = nil
                Task { await editor.replacePictures([(sheet, try? await item.loadTransferable(type: Data.self))]) }
            }
    }
}
