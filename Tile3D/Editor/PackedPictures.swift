import ImageIO
import SwiftUI

/// The pictures in a ZIP file. Any of them can become a sheet.
nonisolated struct PackedPictures: Sendable {
    struct Picture: Identifiable, Equatable, Sendable {
        let file: URL
        /// The number of pixels on the longer side.
        let length: Int

        var id: URL { file }
        var name: String { file.deletingPathExtension().lastPathComponent }
    }

    /// The name of the archive.
    let name: String

    /// Whole sheets come first. Pictures that only show what a kit looks like come last.
    let all: [Picture]
    /// Keeps the files on disk for as long as somebody can choose one of them.
    private let room: TemporaryFolder

    @concurrent init(in archive: URL) async throws {
        let (folder, room) = try await ZipArchive.unpack(archive) { ImportFiles.isPicture($0.last ?? "") }
        name = folder.lastPathComponent
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
        // Kits often have the same textures in several places.
        var seen: Set<String> = []
        let pictures = files.compactMap { file -> Picture? in
            guard ImportFiles.isPicture(file.lastPathComponent), let length = Self.length(of: file), length <= Project.largestSheet else { return nil }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return seen.insert("\(file.lastPathComponent.lowercased())/\(size)").inserted ? Picture(file: file, length: length) : nil
        }
        all = pictures.sorted { a, b in
            let first = (Self.rank(a), -a.length), second = (Self.rank(b), -b.length)
            return first == second ? a.name.localizedStandardCompare(b.name) == .orderedAscending : first < second
        }
        self.room = room
    }

    /// What a sheet from a picture is called. Every kit has a "tilemap", so the kit itself says more.
    func title(of picture: Picture) -> String {
        let words = picture.name.lowercased().split { !$0.isLetter && !$0.isNumber }
        return words.allSatisfy { ["tile", "tiles", "tilemap", "tilesheet", "tileset", "spritesheet", "sheet", "atlas", "packed", "colormap", "texture", "transparent"].contains($0) } ? name : picture.name
    }

    private static func rank(_ picture: Picture) -> Int {
        let name = picture.name.lowercased()
        if ["preview", "sample", "cover", "screenshot", "thumbnail"].contains(where: name.contains) { return 2 }
        return ["sheet", "tilemap", "tileset", "atlas", "packed"].contains(where: name.contains) ? 0 : 1
    }

    /// Only reads the first bytes of the file.
    private static func length(of file: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = values[kCGImagePropertyPixelWidth] as? Int, let height = values[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    @concurrent static func thumbnail(of picture: Picture) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(picture.file as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Shows the pictures next to each other. A tap takes one.
struct PackedPictureRow: View {
    let pictures: [PackedPictures.Picture]
    let chosen: PackedPictures.Picture?
    let choose: (PackedPictures.Picture) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(pictures) { picture in
                    Button { choose(picture) } label: { PackedPictureCard(picture: picture, isChosen: picture == chosen) }
                        .buttonStyle(CardButtonStyle())
                        .containerRelativeFrame(.horizontal, count: 5, spacing: 10)
                        .accessibilityLabel(picture.name)
                        .accessibilityAddTraits(picture == chosen ? .isSelected : [])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct PackedPictureCard: View {
    let picture: PackedPictures.Picture
    let isChosen: Bool
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            Color(uiColor: .secondarySystemGroupedBackground)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .interpolation(max(image.width, image.height) < 256 ? .none : .medium)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(8)
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                .overlay { if isChosen { RoundedRectangle(cornerRadius: 14).strokeBorder(.tint, lineWidth: 3) } }
            Text(picture.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(.rect(cornerRadius: 14))
        .task { image = await PackedPictures.thumbnail(of: picture) }
    }
}
