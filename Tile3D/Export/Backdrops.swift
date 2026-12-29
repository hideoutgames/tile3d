import Metal
import simd
import SwiftUI

/// A picture that somebody has put behind their renders, ready for the graphics chip.
nonisolated final class BackdropPicture: Equatable, @unchecked Sendable {
    let id: UUID
    /// In pixels.
    let size: SIMD2<Float>
    /// Small drawings keep sharp pixels, however large they get.
    let hasHardPixels: Bool
    /// All of its colors in one, for choosing others that go with it.
    let color: RGBA
    let texture: any MTLTexture

    private init(id: UUID, _ picture: ReferencePicture, _ texture: any MTLTexture) {
        (self.id, self.texture, hasHardPixels) = (id, texture, picture.hasHardPixels)
        size = SIMD2(Float(picture.width), Float(picture.height))
        let color = picture.colors(around: Double(picture.width) / 2, Double(picture.height) / 2, step: Double(max(picture.width, picture.height)), count: 1)[0]
        self.color = RGBA(r: color.r, g: color.g, b: color.b, a: 255)
    }

    @concurrent static func open(_ data: Data, id: UUID, on device: any MTLDevice) async -> BackdropPicture? {
        guard let picture = await ReferencePicture.open(data, longest: Backdrops.longest), let texture = await picture.texture(on: device) else { return nil }
        return BackdropPicture(id: id, picture, texture)
    }

    static func == (a: BackdropPicture, b: BackdropPicture) -> Bool { a === b }
}

/// A picture behind the model, and how it is laid out.
nonisolated struct BackdropLayout: Equatable, Sendable {
    var picture: BackdropPicture
    /// Whether it repeats. Otherwise it fills everything, and what does not fit is cut off on both sides.
    var isTiled = false
    /// The longer side of a tile, as a share of the shorter side of what is made.
    var share: Float = 0.25
    /// Shows where the picture is see-through.
    var color = RGBA.white

    /// Where the picture is in a render of some size, in pixels of that. With hard pixels in the render, those of a tile fit in a whole number of times.
    func place(width: Float, height: Float, isPixelated: Bool) -> (origin: SIMD2<Float>, size: SIMD2<Float>) {
        let whole = SIMD2(width, height)
        var scale = (whole / picture.size).max()
        if isTiled {
            scale = share * whole.min() / picture.size.max()
            if isPixelated, picture.hasHardPixels { scale = scale > 1 ? scale.rounded() : 1 / (1 / scale).rounded() }
        }
        let size = picture.size * scale, origin = (whole - size) / 2
        return (isTiled ? origin.rounded(.toNearestOrAwayFromZero) : origin, size)
    }
}

/// The pictures for the background of renders. Like all settings of renders, they belong to this device and not to a project.
@Observable
final class Backdrops {
    static let shared = Backdrops(folder: .applicationSupportDirectory.appending(path: "Backgrounds", directoryHint: .isDirectory))
    /// This is no library, but nobody has to look for a picture again after trying another one.
    static let most = 4
    /// In pixels. Renders can be large, so this is more than anyone needs while building.
    nonisolated static let longest = 4096

    /// The newest first.
    private(set) var all: [UUID] = []
    /// Small copies for the panel.
    private(set) var samples: [UUID: UIImage] = [:]
    /// Only one is ever behind a render, and they are large.
    private var current: BackdropPicture?
    @ObservationIgnored private var opening: (id: UUID, task: Task<BackdropPicture?, Never>)?
    @ObservationIgnored private let folder: URL

    init(folder: URL) {
        self.folder = folder
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated = files.compactMap { file in UUID(uuidString: file.lastPathComponent).map { (id: $0, date: (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) } }
        all = dated.sorted { $0.date > $1.date }.map(\.id)
        // Whoever still draws it gets it again.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.current != nil { self?.current = nil } }
        }
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .notDirectory) }

    /// Nil while the picture is still on its way, and when there is none. Whoever draws it hears when it has arrived.
    func picture(_ id: UUID?) -> BackdropPicture? {
        guard let id, all.contains(id) else { return nil }
        if current?.id == id { return current }
        if opening?.id != id { _ = open(id) }
        return nil
    }

    /// Waits for a picture, for whoever needs it to be there.
    func opened(_ id: UUID) async -> BackdropPicture? {
        guard all.contains(id) else { return nil }
        return current?.id == id ? current : await (opening?.id == id ? opening!.task : open(id)).value
    }

    private func open(_ id: UUID) -> Task<BackdropPicture?, Never> {
        let file = file(id), task = Task { () -> BackdropPicture? in
            guard let device = Renderer.pictures?.device, let data = await file.contents() else { return nil }
            let picture = await BackdropPicture.open(data, id: id, on: device)
            // Somebody may have chosen another one meanwhile.
            let isWanted = opening?.id == id
            if isWanted { opening = nil }
            // One that cannot be read is left alone, or every image would try it again.
            guard let picture else { return forget(id) }
            if isWanted { current = picture }
            return picture
        }
        opening = (id, task)
        return task
    }

    /// Keeps a picture in any format. Returns nil when it is none. The oldest one makes room, unless it is in use.
    func add(_ data: Data, inUse: UUID?) async -> (id: UUID, isSmall: Bool)? {
        guard let made = await Reference.make(from: data, longest: Self.longest) else { return nil }
        let id = made.reference.id
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try made.reference.picture.write(to: file(id), options: .atomic)
        } catch { return nil }
        all.insert(id, at: 0)
        while all.count > Self.most, let oldest = all.last(where: { $0 != id && $0 != inUse }) { remove(oldest) }
        return (id, max(made.picture.width, made.picture.height) <= 256)
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(id))
        _ = forget(id)
    }

    private func forget(_ id: UUID) -> BackdropPicture? {
        all.removeAll { $0 == id }
        samples[id] = nil
        if current?.id == id { current = nil }
        return nil
    }

    /// Reads a small copy of a picture, once.
    func readSample(of id: UUID) async {
        guard samples[id] == nil, let data = await file(id).contents(), let picture = await ReferencePicture.open(data, longest: 128) else { return }
        samples[id] = UIImage(cgImage: picture.image)
    }
}
