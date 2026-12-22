import SwiftUI
import simd

/// Names the side of Pixel mode that waits in the corner, and shows that a tap brings it forward.
///
/// The picture itself belongs to the stage below the tools, which also takes the touches.
struct CornerBadge: View {
    let pixels: PixelController

    var body: some View {
        ZStack {
            Label {
                Text(pixels.paintsOnModel ? "Sheet" : "Model")
            } icon: {
                Image(systemName: pixels.paintsOnModel ? "square.grid.3x3.fill" : "cube.fill")
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.regularMaterial, in: .capsule)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)

            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.footnote.weight(.bold))
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: .circle)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .padding(14)
        .frame(width: PixelStage.cornerSize.width, height: PixelStage.cornerSize.height)
        .id(pixels.paintsOnModel)
        .transition(.opacity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pixels.paintsOnModel ? "Draw on the Sheet" : "Paint on the Model")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { pixels.paint(onModel: !pixels.paintsOnModel) }
    }
}

extension PixelController {
    /// Brings the model or the sheet forward. The other one goes to the corner.
    func paint(onModel: Bool) {
        guard onModel != paintsOnModel else { return }
        withAnimation(.snappy) { paintsOnModel = onModel }
    }

    /// The tile that the side in the corner points out.
    var markedTile: PixelPoint? {
        if paintsOnModel, let (id, pixels) = hovered.first, let pixel = pixels.first, let face = shownProject.face(id), face.sheet == sheet?.id {
            return sheet?.tile(at: pixel)
        }
        return focus ?? lastTile
    }

    /// Outlines every face that shows the tile in focus, or the one that was picked with the move tool.
    func decoratePreview(_ frame: inout SceneFrame, size: CGSize) {
        guard editor.mode == .pixel, let sheet, let tile = focus ?? (tool == .move ? lastTile : nil) else { return }
        // The whole picture is shown smaller, so lines have to start out wider.
        let width = 2 / Float(PixelStage.cornerScale(for: size))
        for id in editor.project.faces(showing: sheet.area(ofTile: tile), of: sheet.id, limit: 300) {
            guard let layer = frame.project.layerIndex(id.layer), frame.project.layers[layer].isVisible else { continue }
            frame.overlay.outline(frame.project.layers[layer].mesh.positions(of: id.face), frame.colors.accent, width: width)
        }
    }

    /// Turns the model in the corner until a face with the tile that is being drawn is in sight.
    func turnPreview() {
        guard !paintsOnModel, let sheet, let lastTile else { return }
        let project = editor.project, back = editor.camera.back
        let normals = project.faces(showing: sheet.area(ofTile: lastTile), of: sheet.id, limit: 300).compactMap { id in
            project.layerIndex(id.layer).map { project.layers[$0].mesh.normal(of: id.face) }
        }
        guard let best = normals.max(by: { dot($0, back) < dot($1, back) }), dot(best, back) < 0.35 else { return }
        editor.withCameraAnimation { camera in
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
