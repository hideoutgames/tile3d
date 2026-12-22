import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers
import simd

enum ExportTab: String, CaseIterable, Identifiable {
    case model, render

    var id: Self { self }
    var title: LocalizedStringResource { self == .model ? "Model" : "Render" }
}

enum ModelFormat: String, CaseIterable, Identifiable {
    case glb, fbx

    var id: Self { self }
    var title: String { rawValue.uppercased() }

    nonisolated var type: UTType { UTType(filenameExtension: rawValue) ?? .data }
}

enum PictureShape: String, CaseIterable, Identifiable {
    case square, landscape, wide, portrait

    var id: Self { self }

    var title: String {
        switch self {
        case .square: "1:1"
        case .landscape: "4:3"
        case .wide: "16:9"
        case .portrait: "9:16"
        }
    }

    /// Width divided by height.
    var aspect: CGFloat {
        switch self {
        case .square: 1
        case .landscape: 4 / 3
        case .wide: 16 / 9
        case .portrait: 9 / 16
        }
    }
}

/// Settings for exporting, and the canvas while they are being chosen.
@Observable
final class ExportController: CanvasController {
    private unowned let editor: Editor

    var tab = ExportTab.model
    var format = ModelFormat.glb
    /// Both sides show by default, the same as on the canvas.
    var options = ExportOptions(isDoubleSided: true)

    var shape = PictureShape.square
    /// Pixels along the longer side.
    var resolution = 2048
    /// The clip whose pose is shown, or nil for the model at rest.
    var pictureClipID: UUID?
    var pictureFrame = 0.0
    var hasBackground = false
    var background = Color.white
    /// The part of the canvas that ends up in the picture.
    var pictureArea = CGRect.zero
    var canvasSize = CGSize.zero
    private(set) var thumbnail: Image?

    static let resolutions = [1024, 2048, 4096, 8192]

    init(editor: Editor) { self.editor = editor }

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        frame.overlay = SceneOverlay()
        if tab == .render, let clip = pictureClip { frame.apply { clip.pose(of: $0, at: pictureFrame) } }
    }

    /// Starts with the pose that was last shown while animating.
    func prepare() {
        thumbnail = Renderer.thumbnail(of: editor.project, size: 256).map { Image(decorative: $0.cgImage, scale: 2) }
        pictureClipID = editor.animation.clip?.id
        pictureFrame = editor.animation.time
    }

    // MARK: Model

    func modelFile(named name: String) -> ModelFile {
        ModelFile(project: editor.project, name: name, format: format, options: options)
    }

    // MARK: Picture

    /// Puts the whole model in the middle of the picture.
    func fitPicture() {
        guard let bounds = editor.project.bounds, pictureArea.width > 1 else { return }
        let area = pictureArea, size = canvasSize
        editor.withCameraAnimation { camera in
            camera.frame(bounds)
            camera.distance *= Float(min(size.width, size.height) / min(area.width, area.height)) * 0.9
            camera.pan(by: CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2), in: size)
        }
    }

    var pictureClip: Clip? { editor.project.clipIndex(pictureClipID).map { editor.project.clips[$0] } }

    var pictureSize: (width: Int, height: Int) {
        let aspect = shape.aspect, long = CGFloat(resolution)
        return aspect >= 1 ? (resolution, Int((long / aspect).rounded())) : (Int((long * aspect).rounded()), resolution)
    }

    /// Draws exactly what the frame on the canvas shows.
    func picture() async throws -> Data {
        var frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: canvasSize, isPreview: false)
        frame.window = SceneWindow(area: pictureArea, in: canvasSize)
        let size = pictureSize, fill = hasBackground ? RGBA(background.resolve(in: EnvironmentValues()).cgColor) : nil
        guard let texture = try await Renderer.pictures?.texture(
            of: frame, style: PictureStyle(background: fill.map { .color($0) } ?? .clear), width: size.width, height: size.height) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return await Renderer.pngData(from: texture)
    }
}

/// A model that is only written when someone really shares it.
struct ModelFile: Transferable {
    let project: Project
    let name: String
    let format: ModelFormat
    let options: ExportOptions

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: ModelFormat.glb.type) { try await $0.write() }
            .exportingCondition { $0.format == .glb }
        FileRepresentation(exportedContentType: ModelFormat.fbx.type) { try await $0.write() }
            .exportingCondition { $0.format == .fbx }
    }

    @concurrent private func write() async throws -> SentTransferredFile {
        let data = switch format {
        case .glb: try GLBExporter.data(for: project, name: name, options: options)
        case .fbx: try FBXExporter.data(for: project, name: name, options: options)
        }
        let url = URL.temporaryDirectory.appending(path: "\(name).\(format.rawValue)")
        try data.write(to: url, options: .atomic)
        return SentTransferredFile(url)
    }
}

/// A picture that is only drawn when someone really shares it.
struct PictureFile: Transferable {
    let name: String
    let render: @MainActor @Sendable () async throws -> Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try await $0.render() }
            .suggestedFileName { "\($0.name).png" }
    }
}
