import SwiftUI

/// All ready made shapes as pictures of themselves, made of the chosen tile.
struct ShapeGallery: View {
    let editor: Editor
    let modeling: ModelingController

    private static let cell = CGSize(width: 76, height: 82), spacing: CGFloat = 6

    var body: some View {
        ViewThatFits(in: .horizontal) {
            gallery(columns: 6)
            gallery(columns: 4)
        }
        .padding(14)
    }

    /// The tile itself takes as much room as four other shapes, because it is the only one where details of the picture matter. Collisions have no
    /// picture, so they get along without it.
    @ViewBuilder private func gallery(columns: Int) -> some View {
        let others = ModelTool.shapes.dropFirst(), beside = (columns - 2) * 2, large = CGSize(width: 2 * Self.cell.width + Self.spacing, height: 2 * Self.cell.height + Self.spacing)
        if modeling.editsCollision {
            grid(others, columns: columns)
        } else {
            VStack(spacing: Self.spacing) {
                HStack(spacing: Self.spacing) {
                    button(ModelTool.shapes[0], large, picture: large.width - 20)
                    grid(others.prefix(beside), columns: columns - 2)
                }
                grid(others.dropFirst(beside), columns: columns)
            }
        }
    }

    private func grid(_ tools: ArraySlice<ModelTool>, columns: Int) -> some View {
        Grid(horizontalSpacing: Self.spacing, verticalSpacing: Self.spacing) {
            ForEach(Array(stride(from: tools.startIndex, to: tools.endIndex, by: columns)), id: \.self) { start in
                GridRow { ForEach(tools[start..<min(start + columns, tools.endIndex)], id: \.self) { button($0, Self.cell, picture: 56) } }
            }
        }
    }

    private func button(_ tool: ModelTool, _ size: CGSize, picture: CGFloat) -> some View {
        let isSelected = modeling.tool == tool
        return Button {
            modeling.showsShapes = false
            modeling.tool = tool
        } label: {
            VStack(spacing: 3) {
                ShapePicture(tool: tool, editor: editor).frame(width: picture, height: picture)
                Text(tool.title)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: size.width, height: size.height)
            .background { if isSelected { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.15)) } }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
        let modeling = editor.modeling!
        if let sheet = editor.activeSheet {
            // Only a sprite looks different when the tile is turned, and it has a depth of its own.
            let brush = tool == .solid(.sprite) ? modeling.brush.whole : TileBrush(area: modeling.brush.area)
            let depth = tool == .solid(.sprite) ? modeling.options(for: .sprite).detail : 0
            if let picture = ShapePictures.picture(of: tool, sheet: sheet, brush: brush, depth: depth) {
                Image(uiImage: picture).resizable().accessibilityHidden(true)
            } else {
                Image(systemName: tool.symbol).font(.title2).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
    }
}

/// Small pictures of shapes, drawn by the same renderer as the model.
private enum ShapePictures {
    private struct Key: Hashable {
        var tool: ModelTool
        var sheet: [AnyHashable]
        var brush: TileBrush
        var depth: Int
    }

    private static var known: [Key: UIImage] = [:]

    static func picture(of tool: ModelTool, sheet: Sheet, brush: TileBrush, depth: Int) -> UIImage? {
        let key = Key(tool: tool, sheet: sheet.contentKey, brush: brush, depth: depth)
        if let picture = known[key] { return picture }
        var layer = ModelLayer(name: "")
        if tool == .solid(.sprite) {
            layer.mesh = sheet.body(of: brush, depth: Float(depth) / Float(sheet.tileSize))
            if layer.mesh.isEmpty { return nil }
        } else if let kind = tool.solid {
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
