import SwiftUI

/// The active sheet. Chooses the tile that gets drawn, or moves the texture of selected tiles.
struct TilePanel: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    /// How tall the sheet may get before it scrolls.
    var maxHeight: CGFloat = 400

    var body: some View {
        if let sheet = editor.activeSheet {
            FoldingPanel("Tiles") {
                SheetMenu(editor: editor)
                    .padding(.leading, 8)
                    .padding(.trailing, 44)
                let fit = SheetFit(sheet, width: Metrics.panelWidth, maxHeight: maxHeight)
                tiles(of: sheet, fit).frame(height: fit.height)
                if modeling.tool == .select {
                    // The same with nothing selected, so that the panels below stay where they are.
                    textureControls.needs(modeling.editsTexture ? nil : "Select faces first")
                } else {
                    if modeling.showsRecentTiles {
                        RecentTiles(editor: editor, tiles: modeling.recentTiles, chosen: RecentTile(sheet: sheet.id, area: modeling.brush.area), use: modeling.use)
                    }
                    brushControls(sheet)
                }
            } swatch: {
                BrushPreview(sheet: sheet, brush: modeling.brush)
            }
        }
    }

    private func tiles(of sheet: Sheet, _ fit: SheetFit) -> some View {
        let isEditing = modeling.editsTexture
        return TileSheet(
            sheet: sheet, fit: fit, area: modeling.brush.area,
            texture: isEditing ? modeling.textureArea : nil,
            outlines: isEditing ? modeling.textureOutlines : [],
            pieces: sheet.isUnwrapped ? editor.textureLooks.lines(of: sheet, in: editor.project) : nil,
            movesCorners: modeling.movesCorners,
            movesTiles: CanvasSettings.shared.movesTiles,
            pick: { modeling.brush.area = sheet.tiles(chosenBy: $0) },
            endPicking: { if modeling.editsTexture { modeling.paintSelection() } },
            beginDrag: { modeling.beginTextureDrag() },
            drag: { modeling.dragTexture(from: $0, to: $1) },
            dragCorner: { modeling.dragTextureCorner(from: $0, to: $1) },
            endDrag: { modeling.endTextureDrag() })
    }

    /// How the chosen tile gets drawn.
    private func brushControls(_ sheet: Sheet) -> some View { BrushControls(editor: editor, sheet: sheet, brush: modeling.brush) { $0(&modeling.brush) } }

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
            let isTexture = editor.activeSheet?.isUnwrapped == true
            if !isTexture { TileMotionButton(editor: editor, area: modeling.textureTiles) }
            Spacer(minLength: 0)
            if !isTexture { BarButton(title: "Corners", symbol: "skew", isOn: modeling.movesCorners) { modeling.movesCorners.toggle() } }
            Menu {
                if let subject = modeling.unwrapSubject { UnwrapMenu(editor: editor, subject: subject) }
                if !isTexture {
                    MenuItem(title: "Unfold", symbol: "rectangle.split.3x1", needs: modeling.elementKind == .face && modeling.selection.faces.count < 2 ? "Select at least two tiles" : nil) { modeling.unfoldTexture() }
                    Button("Fit Whole Tiles", systemImage: "arrow.up.left.and.arrow.down.right") { modeling.fitTexture() }
                    Button("Match Pixel Size", systemImage: "squareshape.split.3x3") { modeling.matchTexture() }
                }
            } label: {
                BarSymbol(symbol: "ellipsis")
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Texture Options")
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

/// Turns the chosen tile before it is drawn.
struct BrushControls: View {
    let editor: Editor
    let sheet: Sheet
    let brush: TileBrush
    var canMix = true
    /// Changes the brush.
    let update: ((inout TileBrush) -> Void) -> Void

    private func toggle(_ path: WritableKeyPath<TileBrush, Bool>) -> Binding<Bool> {
        Binding { brush[keyPath: path] } set: { value in update { $0[keyPath: path] = value } }
    }

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: "Turn", symbol: "rotate.right") { update { $0.turn() } }
            BarButton(title: "Flip Horizontally", symbol: Symbols.flipHorizontally, isOn: brush.isFlippedX) { update { $0.flipHorizontally() } }
            BarButton(title: "Flip Vertically", symbol: Symbols.flipVertically, isOn: brush.isFlippedY) { update { $0.flipVertically() } }
            if canMix {
                Menu {
                    Toggle("Turn Randomly", systemImage: "arrow.trianglehead.2.clockwise.rotate.90", isOn: toggle(\.turnsRandomly))
                    Toggle("Mix Chosen Tiles", systemImage: "square.grid.2x2", isOn: toggle(\.mixesTiles))
                } label: {
                    BarSymbol(symbol: "dice", isOn: brush.isRandom)
                }
                .buttonStyle(.plain)
                .menuActionDismissBehavior(.disabled)
                .accessibilityLabel("Random")
            }
            TileMotionButton(editor: editor, area: sheet.area(ofTiles: brush.area))
            Spacer(minLength: 0)
            BrushPreview(sheet: sheet, brush: brush)
                .frame(width: 32, height: 32)
                .padding(.trailing, 6)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

/// Tiles that were drawn with a moment ago.
struct RecentTiles: View {
    let editor: Editor
    let tiles: [RecentTile]
    /// The one that is chosen right now.
    let chosen: RecentTile?
    let use: (RecentTile) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tiles, id: \.self) { tile in
                if let sheet = editor.project.sheet(tile.sheet), tile.area.maxX <= sheet.columns, tile.area.maxY <= sheet.rows {
                    Button { use(tile) } label: {
                        BrushPreview(sheet: sheet, brush: TileBrush(area: tile.area))
                            .frame(width: 31, height: 31)
                            .overlay { if tile == chosen { RoundedRectangle(cornerRadius: 7).strokeBorder(.tint, lineWidth: 2) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Recent Tile")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .animation(.snappy(duration: 0.25), value: tiles)
    }
}

/// A tile the way it will be placed.
struct BrushPreview: View {
    let sheet: Sheet
    let brush: TileBrush

    var body: some View {
        let brush = sheet.isUnwrapped ? TileBrush() : brush
        BrushPicture(sheet: sheet, area: brush.area)
            .rotationEffect(.degrees(Double(brush.turns) * 90))
            .scaleEffect(x: brush.isFlippedX ? -1 : 1, y: brush.isFlippedY ? -1 : 1)
            .clipShape(.rect(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}

/// Some tiles cut out of their sheet. Nobody can choose a part of a texture, so that one shows as a whole.
struct BrushPicture: View {
    let sheet: Sheet
    /// In tiles, counted from the top left.
    let area: PixelRect

    var body: some View {
        let pixels = PixelRect(
            x: area.x * sheet.tileSize, y: area.y * sheet.tileSize, width: area.width * sheet.tileSize, height: area.height * sheet.tileSize)
        let picture = SheetPictures.picture(of: sheet)
        Image(decorative: (sheet.isUnwrapped ? picture : picture.cropped(to: pixels)).cgImage, scale: 1)
            .interpolation(sheet.isUnwrapped ? .medium : .none)
            .resizable()
            .aspectRatio(contentMode: .fit)
    }
}

/// Keeps the merged layers of each sheet, because many small previews are cut from them.
private enum SheetPictures {
    private static var known: [UUID: (key: [AnyHashable], picture: PixelImage)] = [:]

    static func picture(of sheet: Sheet) -> PixelImage {
        if let known = known[sheet.id], known.key == sheet.contentKey { return known.picture }
        if known.count > 16 { known = [:] }
        let picture = sheet.composite
        known[sheet.id] = (sheet.contentKey, picture)
        return picture
    }
}
