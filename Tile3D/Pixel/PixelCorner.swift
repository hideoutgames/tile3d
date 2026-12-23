import SwiftUI
import simd

/// The title of the card in the corner. It names the side that waits there, and shows that a tap brings it forward.
///
/// The card and its picture belong to the stage below the tools, which also takes the touches.
struct CornerCardTitle: View {
    let title: LocalizedStringResource
    let symbol: String
    /// What a tap does.
    let hint: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 16)
        .frame(height: PixelStage.titleHeight)
        .frame(width: PixelStage.cornerSize.width, height: PixelStage.cornerSize.height, alignment: .top)
        .transition(.opacity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(hint))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
    }
}

struct CornerTitle: View {
    let pixels: PixelController

    var body: some View {
        let isSheet = pixels.paintsOnModel
        CornerCardTitle(title: isSheet ? "Sheet" : "Model", symbol: isSheet ? "square.grid.3x3.fill" : "cube.fill", hint: isSheet ? "Draw on the Sheet" : "Paint on the Model") {
            pixels.paint(onModel: !isSheet)
        }
        .id(isSheet)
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
        return chosenTile
    }

    /// The tile that everything means that is about a single one. On the model, that is the last one touched there, whatever is in
    /// focus on the sheet.
    var chosenTile: PixelPoint? { paintsOnModel ? lastTile : focus ?? lastTile }

    /// Outlines every face that shows the tile in focus, or the one that was picked with the move tool.
    func decoratePreview(_ frame: inout SceneFrame, size: CGSize) {
        guard editor.mode == .pixel, let sheet, let tile = focus ?? (tool == .move ? lastTile : nil) else { return }
        // The whole picture is shown smaller, so lines have to start out wider.
        let width = 2 / Float(PixelStage.cornerScale(for: size))
        for (mesh, face) in editor.visibleProject.faces(showing: sheet.home(of: sheet.area(ofTile: tile)), of: sheet.id, limit: 300) {
            frame.overlay.outline(mesh.positions(of: face), frame.colors.accent, width: width)
        }
    }

    /// Turns the model in the corner until a face with the tile that is being drawn is in sight.
    func turnPreview() {
        guard !paintsOnModel, let sheet, let lastTile else { return }
        let back = editor.camera.back
        let normals = editor.visibleProject.faces(showing: sheet.home(of: sheet.area(ofTile: lastTile)), of: sheet.id, limit: 300).map { $0.mesh.normal(of: $0.face) }
        guard let best = normals.max(by: { dot($0, back) < dot($1, back) }), dot(best, back) < 0.35 else { return }
        editor.withCameraAnimation { camera in
            // Slightly from the side and from above, which is easier to read than looking at it head on.
            if abs(best.y) < 0.9 { camera.yaw = atan2(best.x, best.z) + 0.45 }
            camera.pitch = best.y < -0.5 ? -0.6 : best.y > 0.5 ? 0.8 : 0.35
        }
    }
}

nonisolated extension Project {
    /// Visible faces that show some of the pixels in an area of a sheet.
    func faces(showing area: PixelRect, of sheet: UUID, limit: Int) -> [(mesh: Mesh, face: Int)] {
        var result: [(mesh: Mesh, face: Int)] = []
        for (_, layer) in shownLayers {
            for (index, face) in layer.mesh.faces.enumerated() where face.sheet == sheet && !face.pixelArea.intersection(area).isEmpty {
                result.append((layer.mesh, index))
                if result.count == limit { return result }
            }
        }
        return result
    }
}
