import Foundation
import Metal

/// Draws everything that a plan asks for and writes it into a file, without holding up the interface.
struct RenderWriter {
    let plan: RenderPlan
    /// The model as the frame on the canvas shows it.
    let scene: SceneFrame
    /// Where the images of a timelapse come from.
    var states: TimelapseStates?
    /// Gets the share that is done.
    let report: (Double) -> Void

    func write(to folder: URL, name: String) async throws -> URL {
        defer { Renderer.pictures?.forgetBlur() }
        switch plan.kind {
        case .model, .sheets, .picture:
            let url = folder.appending(path: "\(name).png")
            try await Self.write(Renderer.pngData(from: draw(plan.still, scale: plan.scale)), to: url)
            return url
        case .video where plan.settings.videoFormat == .mp4:
            let url = folder.appending(path: "\(name).mp4")
            try await writeVideo(to: url)
            return url
        case .video:
            let url = folder.appending(path: "\(name).gif")
            try await writeGIF(to: url)
            return url
        case .sprites:
            let grid = plan.spriteGrid, url = folder.appending(path: "\(name) \(grid.columns)x\(grid.rows).png")
            try await writeSprites(to: url)
            return url
        }
    }

    private func draw(_ shot: RenderPlan.Shot, scale: Int = 1) async throws -> any MTLTexture {
        try Task.checkCancellation()
        guard let renderer = Renderer.pictures else { throw CocoaError(.fileWriteUnknown) }
        var frame = scene
        if let states, let cut = plan.cut, let image = shot.image, let project = await states.scene(at: cut.images[image].state) { frame.project = project }
        plan.apply(shot, to: &frame)
        return try await renderer.texture(of: frame, style: plan.style, width: plan.drawnSize.width, height: plan.drawnSize.height, scale: scale)
    }

    private func writeVideo(to url: URL) async throws {
        let writer = try VideoWriter(url: url, size: plan.size, framesPerSecond: Int(plan.framesPerSecond))
        do {
            for index in 0..<plan.count {
                try await writer.append(draw(plan.shot(index), scale: plan.scale))
                report(Double(index + 1) / Double(plan.count))
            }
            try await writer.finish()
        } catch {
            await writer.cancel()
            throw error
        }
    }

    private func writeGIF(to url: URL) async throws {
        // A first look at some of the frames finds the colors for all of them.
        let looks = min(plan.count, 12), total = Double(looks + plan.count)
        var samples: [PixelImage] = []
        for look in 0..<looks {
            samples.append(await Self.image(from: try await draw(plan.shot(look * plan.count / looks))))
            report(Double(look + 1) / total)
        }
        let animation = await GIFAnimation(size: plan.drawnSize, scale: plan.scale, samples: samples, hasClearPixels: plan.backgroundKind == .none)
        for index in 0..<plan.count {
            await animation.add(try await draw(plan.shot(index)), hundredths: Int((100 / plan.framesPerSecond).rounded()))
            report(Double(looks + index + 1) / total)
        }
        try await Self.write(animation.finish(), to: url)
    }

    private func writeSprites(to url: URL) async throws {
        let grid = plan.spriteGrid, side = plan.drawnSize.width
        var sheet = PixelImage(width: grid.columns * side, height: grid.rows * side)
        for index in 0..<plan.count {
            let sprite = await Self.image(from: try await draw(plan.shot(index)))
            sheet.place(sprite, x: index % grid.columns * side, y: index / grid.columns * side)
            report(Double(index + 1) / Double(plan.count))
        }
        try await Self.write(Self.pngData(sheet), to: url)
    }

    @concurrent private nonisolated static func image(from texture: sending any MTLTexture) async -> PixelImage { Renderer.image(from: texture) }
    @concurrent private nonisolated static func pngData(_ image: PixelImage) async -> Data { image.pngData }
    @concurrent private nonisolated static func write(_ data: Data, to url: URL) async throws { try data.write(to: url, options: .atomic) }
}

/// Collects the frames of a GIF away from the interface.
private actor GIFAnimation {
    private var writer: GIFWriter

    init(size: PixelSize, scale: Int, samples: [PixelImage], hasClearPixels: Bool) async {
        writer = GIFWriter(size: size, scale: scale, palette: GIFPalette(samples: samples), hasClearPixels: hasClearPixels)
    }

    func add(_ picture: sending any MTLTexture, hundredths: Int) { writer.add(Renderer.image(from: picture), hundredths: hundredths) }

    func finish() -> Data { writer.finish() }
}

private nonisolated extension PixelImage {
    mutating func place(_ image: PixelImage, x: Int, y: Int) {
        let width = width
        edit { pixels in
            for row in 0..<image.height {
                let start = (y + row) * width + x
                pixels.replaceSubrange(start..<start + image.width, with: image.pixels[row * image.width..<(row + 1) * image.width])
            }
        }
    }
}
