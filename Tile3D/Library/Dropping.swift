import SwiftUI
import UniformTypeIdentifiers

/// A folder that goes away with the last one who holds on to it.
nonisolated final class TemporaryFolder: Sendable {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Takes 3D files, folders and objects that are dragged over from another app, together with whatever comes with them, such as textures.
/// Drags without any model are left to others.
struct ModelDrop: DropDelegate {
    /// What a model can be in. Something that only belongs to one, such as a texture, is no reason to take a drag.
    static let types = ModelImport.contentTypes.filter { type in
        type == .folder || type.preferredFilenameExtension.map { ModelImport.isModel(URL(filePath: "/model.\($0)")) } ?? false
    } + [.tile3DProject]
    /// What can be chosen for an import, together with everything that may belong to it.
    static let choices = Array(Set(ModelImport.contentTypes + [.tile3DProject, .image] + ["mtl", "bin"].compactMap { UTType(filenameExtension: $0) }))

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
        let files = info.itemProviders(for: [.item]).map { provider in Task.immediate { await Self.file(from: provider, into: folder) } }
        Task {
            var urls: [URL] = []
            for file in files { if let url = await file.value { urls.append(url) } }
            use(urls, folder)
        }
        return true
    }

    private static func file(from provider: NSItemProvider, into folder: TemporaryFolder) async -> URL? {
        guard let type = provider.registeredContentTypes.first else { return nil }
        return await withCheckedContinuation { answer in
            _ = provider.loadFileRepresentation(for: type) { @Sendable file, _, _ in
                // What the system hands over is gone as soon as this ends.
                let place = file.map { folder.url.appending(path: $0.lastPathComponent) }
                guard let file, let place, (try? FileManager.default.moveItem(at: file, to: place)) != nil else { return answer.resume(returning: nil) }
                answer.resume(returning: place)
            }
        }
    }
}
