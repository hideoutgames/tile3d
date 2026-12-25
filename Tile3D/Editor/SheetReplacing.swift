import PhotosUI
import SwiftUI

extension Editor {
    /// Shows pictures from files on the sheets. One goes onto the active sheet, and several find theirs by their names.
    func replaceSheets(with files: [URL], links: SheetFiles? = nil) async {
        let ways = files.count == 1 ? activeSheet.map { [(file: 0, sheet: $0.id)] } ?? [] : project.sheets(named: files.map { $0.deletingPathExtension().lastPathComponent })
        guard !ways.isEmpty else { return refuse(SheetUpdateError.unknownNames) }
        var pictures: [(sheet: UUID, data: Data?)] = []
        for way in ways { pictures.append((way.sheet, await files[way.file].latestContents())) }
        guard await replacePictures(pictures) else { return }
        for way in ways {
            (links ?? .shared).note(files[way.file], for: way.sheet)
            sheetVersions[way.sheet] = await (links ?? .shared).version(of: way.sheet)
        }
    }

    /// Reads the file again that the active sheet has its picture from, and shows all of it.
    func reloadSheet(links: SheetFiles? = nil) async {
        guard let sheet = activeSheet?.id else { return }
        let links = links ?? .shared
        guard let file = links.file(of: sheet), let data = await file.latestContents() else { return refuse(SheetUpdateError.fileIsGone) }
        guard await replacePictures([(sheet, data)], cut: links.cut(of: sheet)) else { return }
        sheetVersions[sheet] = await links.version(of: sheet)
    }

    /// Takes over what somebody has changed in the files of the sheets since the project saw them last. All of it is one step, and whatever was
    /// painted here meanwhile stays.
    func followFiles(links: SheetFiles? = nil) async {
        let links = links ?? .shared
        var news: [(sheet: UUID, version: String, news: SheetNews)] = []
        for sheet in project.sheets.map(\.id) where links.follows(sheet) {
            guard let version = await links.version(of: sheet), version != sheetVersions[sheet] else { continue }
            // After the first look, there is something to compare the next one with.
            guard let old = sheetVersions[sheet] else { sheetVersions[sheet] = version; continue }
            if let found = await links.news(for: sheet, version, since: old) { news.append((sheet, version, found)) }
        }
        guard !news.isEmpty else { return }
        // Nothing changes below a finger.
        while isBusy { do { try await Task.sleep(for: .milliseconds(200)) } catch { return } }
        var next = project, names: [String] = []
        for (sheet, version, news) in news {
            sheetVersions[sheet] = version
            if let index = next.sheetIndex(sheet), next.sheets[index].take(news) { names.append(next.sheets[index].name) }
        }
        guard let name = names.first else { return }
        endMoment()
        change(StepName("Reload", "arrow.clockwise")) { $0 = next }
        notice = Notice(text: names.count == 1 ? "“\(name)” Updated" : "\(names.count) Sheets Updated", symbol: "arrow.clockwise", seconds: 2)
    }

    /// All of them together are one step. Returns whether every picture could be read.
    @discardableResult
    func replacePictures(_ pictures: [(sheet: UUID, data: Data?)], cut: SheetCut? = nil) async -> Bool {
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
            if next.sheets[index].take(cut?(picture.image) ?? picture.image, isExact: picture.isExact) { isNew = true }
        }
        if isNew { change(StepName("Replace Picture", "photo.badge.arrow.down")) { $0 = next } }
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
                Task {
                    // From now on, it has nothing to do with the file from before.
                    if await editor.replacePictures([(sheet, try? await item.loadTransferable(type: Data.self))]) { SheetFiles.shared.forget(sheet) }
                }
            }
    }
}

/// Follows the files of all sheets for as long as the project can be seen.
struct FileFollowing: ViewModifier {
    let editor: Editor
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let sheets = phase == .active ? Set(editor.project.sheets.map(\.id).filter(SheetFiles.shared.follows)) : []
        content.task(id: sheets) {
            guard !sheets.isEmpty else { return }
            var isFirst = true
            for await _ in SheetFiles.shared.changes(of: sheets) {
                // Some apps save in several steps.
                if !isFirst { try? await Task.sleep(for: .milliseconds(300)) }
                isFirst = false
                await editor.followFiles()
            }
        }
    }
}
