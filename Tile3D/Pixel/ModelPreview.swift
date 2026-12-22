import SwiftUI
import simd

/// The model next to the flat sheet. It turns to the tile that is being drawn, and a tap on it goes to the tile there.
struct ModelPreview: View {
    let editor: Editor
    @Bindable var pixels: PixelController
    @State private var size = CGSize.zero

    var body: some View {
        if pixels.showsPreview {
            SceneCanvas(editor: editor, isPreview: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .simultaneousGesture(SpatialTapGesture().onEnded { pixels.openTile(at: $0.location, in: size) })
                .clipShape(.rect(cornerRadius: Metrics.panelRadius - 6))
                .padding(6)
                .frame(width: Metrics.panelWidth, height: 210)
                .glassPanel()
                .overlay(alignment: .topTrailing) {
                    BarButton(title: "Paint on Model", symbol: "arrow.up.left.and.arrow.down.right") { pixels.paint(onModel: true) }
                        .padding(6)
                }
                .overlay(alignment: .topLeading) {
                    BarButton(title: "Hide Preview", symbol: "xmark") { withAnimation(.snappy) { pixels.showsPreview = false } }
                        .padding(6)
                }
                .onChange(of: pixels.focus) { pixels.turnPreviewToFocus() }
        } else {
            BarButton(title: "Show Preview", symbol: "cube") { withAnimation(.snappy) { pixels.showsPreview = true } }
                .frame(width: 50, height: 50)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

extension PixelController {
    /// Switches between the flat sheet and the model, and looks at the model from the same side as before.
    func paint(onModel: Bool) {
        guard onModel != paintsOnModel else { return }
        if onModel { editor.camera = editor.previewCamera } else { editor.previewCamera = editor.camera }
        withAnimation(.snappy) { paintsOnModel = onModel }
    }

    /// Goes to the tile that a face of the model shows.
    func openTile(at point: CGPoint, in size: CGSize) {
        surface.update(editor.project)
        guard let spot = surface.spot(editor.previewCamera.ray(through: point, in: size)), let sheet = editor.project.sheet(spot.sheet) else { return }
        if editor.activeSheet?.id != sheet.id { editor.activeSheetID = sheet.id }
        focus(on: sheet.tile(at: spot.at.pixel))
    }

    /// Outlines every face that shows the tile in focus.
    func decoratePreview(_ frame: inout SceneFrame) {
        guard editor.mode == .pixel, let sheet, let focus else { return }
        for id in editor.project.faces(showing: sheet.area(ofTile: focus), of: sheet.id, limit: 300) {
            guard let layer = frame.project.layerIndex(id.layer), frame.project.layers[layer].isVisible else { continue }
            frame.overlay.outline(frame.project.layers[layer].mesh.positions(of: id.face), frame.colors.accent, width: 2)
        }
    }

    /// Turns the preview until a face with the tile in focus is in sight.
    func turnPreviewToFocus() {
        guard let sheet, let focus else { return }
        let project = editor.project, back = editor.previewCamera.back
        let normals = project.faces(showing: sheet.area(ofTile: focus), of: sheet.id, limit: 300).compactMap { id in
            project.layerIndex(id.layer).map { project.layers[$0].mesh.normal(of: id.face) }
        }
        guard let best = normals.max(by: { dot($0, back) < dot($1, back) }), dot(best, back) < 0.35 else { return }
        editor.withCameraAnimation(\.previewCamera) { camera in
            // Slightly from the side and from above, which is easier to read than looking at it head on.
            if abs(best.y) < 0.9 { camera.yaw = atan2(best.x, best.z) + 0.45 }
            camera.pitch = best.y < -0.5 ? -0.6 : best.y > 0.5 ? 0.8 : 0.35
        }
    }
}

nonisolated extension Project {
    /// Faces that show some of the pixels in an area of a sheet.
    func faces(showing area: PixelRect, of sheet: UUID, limit: Int) -> [FaceID] {
        var result: [FaceID] = []
        for layer in layers {
            for (index, face) in layer.mesh.faces.enumerated() where face.sheet == sheet && !face.pixelArea.intersection(area).isEmpty {
                result.append(FaceID(layer: layer.id, face: index))
                if result.count == limit { return result }
            }
        }
        return result
    }
}
