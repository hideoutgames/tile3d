import SwiftUI
import UniformTypeIdentifiers

/// A folder that goes away with the last one who holds on to it.
nonisolated final class TemporaryFolder: Sendable {
    /// All of them are in here. Whatever was left when the app was closed in the middle of something is gone as soon as somebody asks.
    static let home = {
        let home = URL.temporaryDirectory.appending(path: "Folders", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: home)
        return home
    }()

    let url = TemporaryFolder.home.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    /// Moves a file into the folder, next to others that may have the same name.
    func take(_ file: URL) throws -> URL {
        var room = url
        if FileManager.default.fileExists(atPath: room.appending(path: file.lastPathComponent).path(percentEncoded: false)) {
            room = url.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        }
        try FileManager.default.moveItem(at: file, to: room.appending(path: file.lastPathComponent))
        // It may be a folder itself.
        return room.appending(path: file.lastPathComponent, directoryHint: .checkFileSystem)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Takes 3D files, folders and objects that are dragged over from another app, together with whatever comes with them, such as textures.
/// Drags without any model are left to others.
struct ModelDrop: DropDelegate {
    /// What a model can be in. Something that only belongs to one, such as a texture, is no reason to take a drag.
    static let types = ModelImport.contentTypes.filter { type in
        type == .folder || type.preferredFilenameExtension.map { ModelImport.canImport(URL(filePath: "/model.\($0)")) } ?? false
    } + [.tile3DProject]
    /// What can be chosen for an import, together with everything that may belong to it.
    static let choices = Array(Set(ModelImport.contentTypes + [.tile3DProject, .image] + ImportFiles.companionTypes.compactMap { UTType(filenameExtension: $0) }))

    /// Whether somebody holds files over the view.
    var isTargeted: Binding<Bool> = .constant(false)
    /// Hears right away where something was dropped, and gives back what to do with the files when they arrive.
    let receive: (CGPoint) -> ([URL], TemporaryFolder) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Self.types) }

    func dropEntered(info: DropInfo) { isTargeted.wrappedValue = true }

    func dropExited(info: DropInfo) { isTargeted.wrappedValue = false }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted.wrappedValue = false
        let folder = TemporaryFolder(), use = receive(info.location)
        // The files can only be asked for right now. They arrive later.
        let files = info.itemProviders(for: [.item]).map { provider in
            (name: provider.suggestedName ?? "", task: Task.immediate { try await Self.file(from: provider, into: folder) })
        }
        Task {
            var urls: [URL] = [], failures: [LibraryImport.Failure] = []
            for (name, task) in files {
                do { urls.append(try await task.value) } catch { failures.append(LibraryImport.Failure(file: name, reason: error.localizedDescription)) }
            }
            LibraryImport.shared.report(failures)
            use(urls, folder)
        }
        return true
    }

    private static func file(from provider: NSItemProvider, into folder: TemporaryFolder) async throws -> URL {
        guard let type = provider.registeredContentTypes.first else { throw ImportError.unreadable }
        return try await withCheckedThrowingContinuation { answer in
            _ = provider.loadFileRepresentation(for: type) { @Sendable file, _, error in
                // What the system hands over is gone as soon as this ends.
                answer.resume(with: Result {
                    guard let file else { throw error ?? ImportError.unreadable }
                    return try folder.take(file)
                })
            }
        }
    }
}
