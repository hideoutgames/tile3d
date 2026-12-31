import Observation
import SwiftUI

/// Drawing on tile sheets, either on the flat sheet or right on the model.
///
/// While something is being drawn, the result only lives here. The project changes once, when the drawing is finished.
@Observable
final class PixelController: CanvasController {
    unowned let editor: Editor

    // MARK: Tools

    /// What a finger does. Pixel mode starts with moving around, so that nobody paints by accident.
    var tool = PixelTool.move {
        didSet { if tool != .move { pencilTool = tool } }
    }
    /// What the Pencil draws with. It keeps doing that while fingers only move the view.
    private(set) var pencilTool = PixelTool.pencil
    /// The tools that were used last, newest first. The palette shows the first one of each group.
    var latestTools: [PixelTool] = []
    @ObservationIgnored private var toolBeforeEraser = PixelTool.pencil
    private static let largestBrush = 16
    /// On a fine texture, the same brush needs more pixels.
    var largestBrush: Int { Self.largestBrush * (sheet?.unwrapping?.detail ?? 1) }
    var brushSize = 1
    /// How large the brush was on sheets that are finer or coarser than this one.
    @ObservationIgnored private var brushSizes: [Int: Int] = [:]
    /// How fine the pixels are that the size is meant for.
    @ObservationIgnored private(set) var knownDetail = 1
    /// The size is being dragged, so the canvas shows the tip.
    var isSizing = false
    var isRound = false
    /// A light touch of the Pencil makes the brush smaller.
    var usesPressure = false
    var hasPencil = false
    /// How many of four pixels the dither tool draws.
    var ditherLevel = 2
    var isShapeFilled = false
    var isGradientDithered = true
    /// The color wand only takes pixels that are connected.
    var wandStaysConnected = true
    /// Keeps strokes inside the tile that they start on.
    var staysInTile = false
    /// How bright the glow tool makes things.
    var glowStrength: Float = 1
    /// How they get darker and brighter by themselves.
    var glowMotion: LightMotion?
    /// What was lit last, by sheet. The slider changes this along with the setting.
    @ObservationIgnored var lastGlow: [(sheet: UUID, mask: PixelMask)] = []
    /// Repeats every stroke on the other side of a line. The model has a mirror of its own, which belongs to the editor.
    var sheetMirror = SheetMirror()
    /// The lines of the mirror while a finger moves one of them.
    var movedLines: MirrorLines?
    var showsMirrorPanel = false

    // MARK: Colors

    var color: RGBA
    /// Where gradients end.
    var secondColor: RGBA
    var recentColors: [RGBA] = []
    @ObservationIgnored var knownBlend: (key: [RGBA], blend: PaletteBlend)?
    /// The next touch picks a color instead of drawing.
    var isPicking = false
    var loupe: Loupe?

    // MARK: What is shown

    /// Shows the model instead of the flat sheet as the drawing surface.
    var paintsOnModel = false {
        didSet { if paintsOnModel != oldValue { surfaceChanged() } }
    }
    /// There is not enough room for everything in one row.
    var isNarrow = false
    /// The panel that was switched on beside the colors, in the window.
    var sidePanel: CGRect?
    /// It reaches so far that the bar for the tile gets less room than it needs.
    var isTight: Bool { sidePanel.map { $0.minX < 210 } ?? false }
    var activeLayerID: UUID?
    /// The tile being worked on. Everything else is dimmed and protected.
    var focus: PixelPoint? {
        didSet {
            if let focus, focus != lastTile { lastTile = focus }
            if focus == nil { playsPictures = false }
            focusHome = focus.flatMap { sheet?.home(ofTile: $0) }
            if focus != oldValue { views.forgetTile() }
        }
    }
    /// The tile itself when one of its pictures is in focus.
    @ObservationIgnored private(set) var focusHome: PixelPoint?
    @ObservationIgnored var views = SheetViews()
    /// The tile that was drawn on, selected or picked last.
    var lastTile: PixelPoint?
    /// The same for a texture, which has faces instead of tiles.
    var lastFace: FaceID?
    /// What was chosen in Model mode the last time that somebody came from there.
    @ObservationIgnored var modelChoice: TileArea?
    /// Shows the tile next to itself, and lets strokes continue on the opposite side.
    var isRepeating = false {
        didSet { if isRepeating != oldValue { views.forgetTile() } }
    }
    /// Marks the tiles that the model shows.
    var showsUsedTiles = false
    /// Counts how often the whole sheet was asked for, so that the canvas shows it again after it was moved.
    private(set) var showAllCount = 0
    /// The next tile that is tapped trades places with this one.
    var swapSource: PixelPoint?

    var selection: PixelMask? { didSet { isTileNewer = false } }
    /// A tile was picked after the selection was made, so that is what people mean now.
    private(set) var isTileNewer = false
    /// The freehand loop that is being drawn.
    var lassoPath: [PixelPoint] = []
    @ObservationIgnored var lifts = LiftHistory()
    /// The selected pixels while they are being dragged.
    @ObservationIgnored var shownLift: Lift?
    /// The tile in the middle of the view, where pasted pictures land.
    @ObservationIgnored var visibleTile = PixelPoint(x: 0, y: 0)
    /// Whether any of the tile in focus is in sight.
    @ObservationIgnored var seesFocus = true

    // MARK: Moving tiles

    /// Shows the pictures of the tile in focus one after another, until somebody draws.
    var playsPictures = false
    /// The picture before the one that is being drawn shines through.
    var showsGhosts = UserDefaults.standard.object(forKey: "pixel.ghosts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsGhosts, forKey: "pixel.ghosts") }
    }

    // MARK: Work in progress

    var live: Project?
    var action = PixelAction.none
    /// Whether a finger is drawing on the flat sheet right now.
    var isDrawing: Bool { if case .none = action { false } else { true } }
    var adjustment: ColorAdjustment? {
        didSet { if adjustment != nil { showAdjustment() } }
    }
    /// How large the shape or selection is that is being drawn.
    var dragLabel: String?

    // MARK: Painting on the model

    var surfaceStroke: SurfaceStroke?
    var offer: UniqueOffer?
    /// Gives every face its own tile as soon as it is painted.
    var makesUnique = false
    var hovered: [FaceID: [PixelPoint]] = [:]
    @ObservationIgnored var surface = Surface()
    @ObservationIgnored var modelTouch = ModelTouch()
    /// How often the offer for a tile was passed over.
    @ObservationIgnored var passedOffers: [TileArea: Int] = [:]

    init(editor: Editor) {
        self.editor = editor
        let palette = editor.project.palette
        color = palette.first ?? .black
        secondColor = palette.last ?? .white
    }

    // MARK: Active layer

    /// The project with everything that is being drawn right now.
    var shownProject: Project { surfaceStroke?.project ?? live ?? editor.project }

    /// The active sheet with everything that is being drawn right now, or an earlier one that somebody looks back at.
    var shownSheet: Sheet? {
        let project = editor.history.look?.project ?? shownProject
        return project.sheetIndex(editor.activeSheet?.id).map { project.sheets[$0] }
    }

    var sheet: Sheet? { editor.activeSheet }
    var layer: PixelLayer? { sheet.flatMap { $0.drawingLayer(activeLayerID) } }
    var isDrawable: Bool { layer.map { $0.isVisible && !$0.isLocked } ?? false }

    /// Where the active layer is in the project.
    var place: (sheet: Int, layer: Int)? {
        guard let sheet = editor.project.sheetIndex(sheet?.id), let layer = editor.project.sheets[sheet].layerIndex(layer?.id) else { return nil }
        return (sheet, layer)
    }

    func validate() {
        dropDrawing()
        offer = nil
        hovered = [:]
        guard let sheet else { return }
        leaveLostPicture()
        if let focus, !sheet.contains(tile: focus) { self.focus = nil }
        if drawingTool.selects, let lift = layer.flatMap({ lifts[$0.image.revision] }) {
            selection = lift.selection
        } else {
            selection = selection.flatMap { $0.intersection(sheet.bounds) }
        }
    }

    func finish() {
        playsPictures = false
        if adjustment != nil { finishAdjusting(keeping: true) }
        cancel()
        selection = nil
        offer = nil
        swapSource = nil
        isPicking = false
        hovered = [:]
    }

    func showAll() {
        focus = nil
        if let sheet { views[sheet.id, nil] = nil }
        showAllCount += 1
    }

    /// Says why nothing can be drawn. Returns whether there is a layer to draw on.
    func checkLayer(_ layer: PixelLayer?) -> Bool {
        guard let layer, layer.isLocked || !layer.isVisible else { return layer != nil }
        editor.notice = layer.isLocked ? Editor.Notice(text: "This layer is locked", symbol: "lock") : Editor.Notice(text: "This layer is hidden", symbol: "eye.slash")
        return false
    }

    /// Every kind of sheet has a brush size of its own. A new one begins with the size that looks the same on the model.
    func followDetail() {
        let detail = sheet?.unwrapping?.detail ?? 1
        guard detail != knownDetail else { return }
        let size = brushSize(forDetail: detail)
        brushSizes[knownDetail] = brushSize
        (brushSize, knownDetail) = (size, detail)
    }

    private func brushSize(forDetail detail: Int) -> Int {
        // While somebody changes the size, it shows on all pixels.
        guard detail != knownDetail else { return brushSize }
        return min(max(isSizing ? brushSize * detail / knownDetail : brushSizes[detail] ?? brushSize * detail / knownDetail, 1), Self.largestBrush * detail)
    }

    /// How large the brush would be for a stroke that begins on some sheet.
    func brushSize(on sheet: UUID) -> Int { brushSize(forDetail: editor.project.sheet(sheet)?.unwrapping?.detail ?? 1) }

    /// Remembers what somebody works on, so that the side in the corner can point it out.
    func note(_ point: PixelPoint, on sheet: Sheet) {
        if sheet.isUnwrapped {
            let face = shownProject.face(showing: point, of: sheet.id)
            if face != lastFace { lastFace = face }
        } else if case let tile = sheet.tile(at: point), tile != lastTile {
            lastTile = tile
        }
    }

    /// Picks a tile, even next to a selection.
    func pick(_ tile: PixelPoint) {
        lastTile = tile
        isTileNewer = true
    }

    private func surfaceChanged() {
        finish()
        if paintsOnModel, !tool.worksOnModel { tool = .move }
    }

    // MARK: Choosing tools

    /// The tool behind everything that is being drawn.
    var drawingTool: PixelTool {
        let tool = tool == .move ? pencilTool : tool
        return paintsOnModel && !tool.worksOnModel ? .pencil : tool
    }

    /// The tool whose options show. With the move tool they belong to the Pencil, which still draws.
    var shownTool: PixelTool { tool == .move && hasPencil ? drawingTool : tool }

    /// Whether the tool draws with a brush. Filled shapes have no line that could be thicker.
    var usesBrush: Bool { shownTool.isFreehand || shownTool == .line || shownTool.shape != nil && !isShapeFilled }

    /// Whether the selection can be moved and scaled right now.
    var isSelecting: Bool { tool.selects || tool == .move && hasPencil && pencilTool.selects }

    /// Goes to the eraser, or back to the tool used before it. While fingers move the view, only the Pencil changes.
    func switchEraser() {
        let next = drawingTool == .eraser ? toolBeforeEraser : .eraser
        toolBeforeEraser = drawingTool
        if tool == .move {
            pencilTool = next
            editor.notice = Editor.Notice(text: next.title, symbol: next.symbol)
        } else {
            tool = next
        }
    }

    // MARK: Changing pictures

    /// Shows a new picture for the active layer without changing the project yet.
    func show(_ image: PixelImage) {
        guard let place else { return }
        if live == nil { live = editor.project }
        live?.sheets[place.sheet].layers[place.layer].image = image
    }

    /// Makes everything drawn so far a part of the project.
    @discardableResult
    func commit(_ name: StepName? = nil) -> Bool {
        guard var result = surfaceStroke?.project ?? live else { return false }
        surfaceStroke = nil
        live = nil
        for index in result.sheets.indices { result.sheets[index].dropLostGlow() }
        guard editor.project.hasDifferentPictures(from: result) else { return false }
        editor.change(name ?? drawingTool.stepName) { $0 = result }
        return true
    }

    func dropDrawing() {
        action = .none
        live = nil
        surfaceStroke = nil
        lassoPath = []
        shownLift = nil
        loupe = nil
        dragLabel = nil
        if adjustment != nil { adjustment = nil }
    }

    func setImage(_ image: PixelImage, _ name: StepName? = nil) {
        guard let place else { return }
        editor.change(name) { project in
            project.sheets[place.sheet].layers[place.layer].image = image
            project.sheets[place.sheet].dropLostGlow()
        }
    }

    /// Changes the active layer in one step.
    func editImage(_ name: StepName? = nil, _ body: (inout PixelImage) -> Void) {
        guard var image = layer?.image, isDrawable else { return }
        body(&image)
        setImage(image, name)
    }
}

nonisolated extension Sheet {
    /// The layer that is drawn on: the active one, or the topmost.
    func drawingLayer(_ active: UUID?) -> PixelLayer? { layerIndex(active).map { layers[$0] } ?? layers.last }
}

private nonisolated extension Project {
    func hasDifferentPictures(from other: Project) -> Bool {
        guard sheets.count == other.sheets.count else { return true }
        return zip(sheets, other.sheets).contains { a, b in
            a.width != b.width || a.height != b.height || a.bitmaps.count != b.bitmaps.count || zip(a.bitmaps, b.bitmaps).contains {
                $0.image.revision != $1.image.revision && !$0.image.difference(from: $1.image).isEmpty
            }
        }
    }
}
