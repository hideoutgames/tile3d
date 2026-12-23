import SwiftUI

/// All ready made shapes as pictures of themselves, made of the chosen tile.
struct ShapeGallery: View {
    let editor: Editor
    let modeling: ModelingController

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 6), count: 5), spacing: 6) {
            ForEach(ModelTool.shapes, id: \.self) { tool in
                let isSelected = modeling.tool == tool
                Button {
                    modeling.showsShapes = false
                    modeling.tool = tool
                } label: {
                    VStack(spacing: 3) {
                        ShapePicture(tool: tool, editor: editor).frame(width: 56, height: 56)
                        Text(tool.title)
                            .font(.caption2)
                            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(width: 76, height: 82)
                    .background { if isSelected { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.15)) } }
                    .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(14)
    }
}

/// The active shape in the bar, which opens the gallery.
struct ShapeButton: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        Button { modeling.showsShapes.toggle() } label: {
            HStack(spacing: 6) {
                ShapePicture(tool: modeling.tool, editor: editor).frame(width: 36, height: 36)
                Text(modeling.tool.title).font(.callout.weight(.medium))
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.leading, 10)
            .padding(.trailing, 16)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Shapes")
        .accessibilityValue(Text(modeling.tool.title))
        .popover(isPresented: $modeling.showsShapes) { ShapeGallery(editor: editor, modeling: modeling).presentationCompactAdaptation(.popover) }
    }
}

struct ShapePicture: View {
    let tool: ModelTool
    let editor: Editor

    var body: some View {
        if let sheet = editor.activeSheet, let picture = ShapePictures.picture(of: tool, sheet: sheet, area: editor.modeling.brush.area) {
            Image(uiImage: picture).resizable().accessibilityHidden(true)
        }
    }
}

/// Small pictures of shapes, drawn by the same renderer as the model.
private enum ShapePictures {
    private struct Key: Hashable {
        var tool: ModelTool
        var sheet: [AnyHashable]
        var area: PixelRect
    }

    private static var known: [Key: UIImage] = [:]

    static func picture(of tool: ModelTool, sheet: Sheet, area: PixelRect) -> UIImage? {
        let key = Key(tool: tool, sheet: sheet.contentKey, area: area)
        if let picture = known[key] { return picture }
        var layer = ModelLayer(name: ""), brush = TileBrush()
        brush.area = area
        if let kind = tool.solid {
            var size = kind.standardSize
            switch kind {
            case .plane, .wall, .stairs: size *= 2
            case .gem: size = SIMD3(2, 3, 2)
            case .arch, .frame: size = SIMD3(4, 3, 1)
            default: break
            }
            layer.mesh = Solid(kind: kind, origin: .zero, size: size, detail: kind.standardDetail).mesh(brush: brush, sheet: sheet, tileLength: 1)
        } else {
            for cell in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)] {
                layer.mesh.addBlock(at: cell, size: 1, uv: { brush.corners(for: $0, tileSize: sheet.tileSize) }, sheet: sheet.id)
            }
        }
        var project = Project(layers: [layer], sheets: [sheet], palette: [])
        project.pixelsPerUnit = sheet.tileSize
        guard let picture = Renderer.thumbnail(of: project, size: 168) else { return nil }
        if known.count > 200 { known = [:] }
        let image = UIImage(cgImage: picture.cgImage)
        known[key] = image
        return image
    }
}
