import SwiftUI

/// The active sheet. Chooses the tile that gets drawn, or moves the texture of selected tiles.
struct TilePanel: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        if let sheet = editor.activeSheet {
            FoldingPanel("Tiles") {
                SheetMenu(editor: editor)
                    .padding(.leading, 8)
                    .padding(.trailing, 44)
                tiles(of: sheet)
                    // Very long or very tall sheets scroll instead of getting tiny.
                    .aspectRatio(min(max(CGFloat(sheet.width) / CGFloat(sheet.height), 0.75), 1.35), contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 14))
                    .padding(.horizontal, 12)
                if modeling.editsTexture {
                    textureControls
                } else {
                    if modeling.recentTiles.count > 1 { RecentTiles(editor: editor, modeling: modeling) }
                    brushControls(sheet)
                }
            } swatch: {
                BrushPreview(sheet: sheet, brush: modeling.brush)
            }
        }
    }

    private func tiles(of sheet: Sheet) -> some View {
        let isEditing = modeling.editsTexture
        return TileSheet(
            sheet: sheet, area: modeling.brush.area,
            texture: isEditing ? modeling.textureArea : nil,
            outlines: isEditing ? modeling.textureOutlines : [],
            pick: { modeling.brush.area = $0 },
            endPicking: { if modeling.editsTexture { modeling.paintSelection() } },
            beginDrag: { modeling.beginTextureDrag() },
            drag: { modeling.dragTexture(from: $0, to: $1) },
            endDrag: { modeling.endTextureDrag() })
    }

    /// How the chosen tile gets drawn.
    private func brushControls(_ sheet: Sheet) -> some View {
        HStack(spacing: 2) {
            BarButton(title: "Turn", symbol: "rotate.right") { modeling.brush.turn() }
            BarButton(title: "Flip Horizontally", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", isOn: modeling.brush.isFlippedX) {
                modeling.brush.flipHorizontally()
            }
            BarButton(title: "Flip Vertically", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", isOn: modeling.brush.isFlippedY) {
                modeling.brush.flipVertically()
            }
            Menu {
                Toggle("Turn Randomly", systemImage: "arrow.trianglehead.2.clockwise.rotate.90", isOn: $modeling.brush.turnsRandomly)
                Toggle("Mix Chosen Tiles", systemImage: "square.grid.2x2", isOn: $modeling.brush.mixesTiles)
            } label: {
                BarSymbol(symbol: "dice", isOn: modeling.brush.isRandom)
            }
            .buttonStyle(.plain)
            .menuActionDismissBehavior(.disabled)
            .accessibilityLabel("Random")
            Spacer(minLength: 0)
            BrushPreview(sheet: sheet, brush: modeling.brush)
                .frame(width: 32, height: 32)
                .padding(.trailing, 6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    /// What can be done with the texture of the selected tiles.
    private var textureControls: some View {
        HStack(spacing: 0) {
            BarButton(title: "Turn", symbol: "rotate.right") { modeling.turnTexture() }
            BarButton(title: "Flip Horizontally", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                modeling.mirrorTexture(vertically: false)
            }
            BarButton(title: "Flip Vertically", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down") {
                modeling.mirrorTexture(vertically: true)
            }
            Spacer(minLength: 0)
            BarButton(title: "Fit Whole Tiles", symbol: "arrow.up.left.and.arrow.down.right") { modeling.fitTexture() }
            BarButton(title: "Match Pixel Size", symbol: "squareshape.split.3x3") { modeling.matchTexture() }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// Tiles that were drawn with a moment ago.
private struct RecentTiles: View {
    let editor: Editor
    let modeling: ModelingController

    var body: some View {
        HStack(spacing: 6) {
            ForEach(modeling.recentTiles, id: \.self) { tile in
                if let sheet = editor.project.sheet(tile.sheet), tile.area.maxX <= sheet.columns, tile.area.maxY <= sheet.rows {
                    let isActive = tile.sheet == editor.activeSheet?.id && tile.area == modeling.brush.area
                    Button { modeling.use(tile) } label: {
                        BrushPreview(sheet: sheet, brush: TileBrush(area: tile.area))
                            .frame(width: 31, height: 31)
                            .overlay { if isActive { RoundedRectangle(cornerRadius: 7).strokeBorder(.tint, lineWidth: 2) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Recent Tile")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.top, 10)
        .animation(.snappy(duration: 0.25), value: modeling.recentTiles)
    }
}

/// A tile the way it will be placed.
struct BrushPreview: View {
    let sheet: Sheet
    let brush: TileBrush

    var body: some View {
        let area = PixelRect(
            x: brush.area.x * sheet.tileSize, y: brush.area.y * sheet.tileSize,
            width: brush.area.width * sheet.tileSize, height: brush.area.height * sheet.tileSize)
        Image(decorative: sheet.composite.cropped(to: area).cgImage, scale: 1)
            .interpolation(.none)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .rotationEffect(.degrees(Double(brush.turns) * 90))
            .scaleEffect(x: brush.isFlippedX ? -1 : 1, y: brush.isFlippedY ? -1 : 1)
            .clipShape(.rect(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}
