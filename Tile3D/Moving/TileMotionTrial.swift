import Observation
import SwiftUI

/// The motion of a tile while somebody tries out what suits it. Everything until the end is one step for undo.
@Observable
final class TileMotionTrial {
    enum Choice: Hashable {
        case none
        /// The chosen tiles are the pictures of one tile.
        case turns
        case ready(TileMotion)
        /// Pictures that somebody has drawn.
        case own
    }

    @ObservationIgnored let editor: Editor
    @ObservationIgnored private let sheetID: UUID
    /// The piece of the sheet that moves, in pixels.
    @ObservationIgnored let area: PixelRect
    /// Chosen tiles in a row, which may be pictures of one tile.
    @ObservationIgnored let row: [PixelRect]
    /// What the tile looks like in every motion.
    private(set) var pictures: [Choice: [PixelImage]] = [:]
    /// The pictures that somebody had drawn before.
    @ObservationIgnored let own: MovingTile?
    @ObservationIgnored let isWhole: Bool

    private var way: TileWay
    @ObservationIgnored private var rates: [Choice: Double] = [:]
    @ObservationIgnored private var isOpen = false

    /// An area counts in pixels. Any picture of a moving tile stands for that tile.
    init?(_ editor: Editor, area: PixelRect) {
        guard let sheet = editor.activeSheet, !area.isEmpty else { return nil }
        let known = sheet.picture(at: area).map { sheet.moving[$0.tile] }, area = known?.area ?? area, tile = sheet.composite.cropped(to: area)
        (self.editor, sheetID, self.area) = (editor, sheet.id, area)
        // Selected tiles of the model show these places side by side, and that is how they should stay.
        row = known == nil && !(editor.mode == .model && editor.modeling.editsTexture) ? sheet.row(in: area) : []
        own = known.flatMap { $0.motion == nil ? $0 : nil }
        isWhole = TileShape(tile).isWhole
        way = known?.way ?? .right
        for choice in [.none] + TileMotion.allCases.map(Choice.ready) { pictures[choice] = [tile] }
        if let own { pictures[.own] = own.areas.map(sheet.composite.cropped) }
        if !row.isEmpty { pictures[.turns] = row.map(sheet.composite.cropped) }
        if let tile = self.tile { rates[choice] = tile.rate }
    }

    // MARK: State

    private var sheet: Sheet? { editor.project.sheet(sheetID) }

    /// The tile the way it moves right now, or nil when it stands still.
    var tile: MovingTile? {
        sheet?.moving.first { $0.area == area || !row.isEmpty && $0.areas == row }
    }

    var choice: Choice {
        guard let tile else { return .none }
        if !row.isEmpty, tile.areas == row { return .turns }
        return tile.motion.map(Choice.ready) ?? .own
    }

    static func rate(_ choice: Choice) -> Double {
        if case .ready(let motion) = choice { motion.rate } else { MovingTile.usualRate }
    }

    /// How fast a choice plays in the gallery.
    func rate(of choice: Choice) -> Double { choice == self.choice ? tile?.rate ?? Self.rate(choice) : rates[choice] ?? Self.rate(choice) }

    /// Draws every motion. Large tiles take a moment.
    func load() async {
        guard let tile = pictures[.none]?.first else { return }
        let palette = editor.project.palette
        for (motion, result) in await Self.draw(tile, way: way, palette: palette) { pictures[.ready(motion)] = result }
    }

    @concurrent private nonisolated static func draw(_ tile: PixelImage, way: TileWay, palette: [RGBA]) async -> [TileMotion: [PixelImage]] {
        Dictionary(uniqueKeysWithValues: TileMotion.allCases.map { ($0, $0.pictures(of: tile, way: way, palette: palette)) })
    }

    // MARK: Trying

    func choose(_ choice: Choice) {
        if choice != self.choice { apply(choice) }
    }

    /// Every try starts from how things were at first.
    private func apply(_ choice: Choice) {
        begin()
        let before = editor.projectBeforeChange
        var hasRoom = true
        editor.change(.movingTile) { project in
            project = before
            guard let index = project.sheetIndex(sheetID) else { return }
            switch choice {
            case .none: project.settle(area, onSheet: index)
            case .turns: project.play(row, onSheet: index, rate: rates[choice] ?? MovingTile.usualRate)
            case .ready(let motion): hasRoom = project.animate(area, onSheet: index, with: motion, way: way, rate: rates[choice])
            case .own: break
            }
        }
        if !hasRoom { editor.notice = .sheetIsFull }
        editor.pixels.leaveLostPicture()
    }

    private func begin() {
        isOpen = true
        editor.beginChange(.movingTile)
    }

    private func update(_ body: (inout MovingTile) -> Void) {
        guard let id = tile?.id, let index = editor.project.sheetIndex(sheetID),
              let place = editor.project.sheets[index].moving.firstIndex(where: { $0.id == id }) else { return }
        begin()
        editor.change { body(&$0.sheets[index].moving[place]) }
    }

    /// 1 is the usual speed.
    var speed: Double {
        get { (tile?.rate ?? Self.rate(choice)) / Self.rate(choice) }
        set {
            let rate = min(max(newValue * Self.rate(choice), MovingTile.rates.lowerBound), MovingTile.rates.upperBound)
            guard rate != tile?.rate else { return }
            rates[choice] = rate
            update { $0.rate = rate }
        }
    }

    var swings: Bool {
        get { tile?.swings ?? false }
        set { update { $0.swings = newValue } }
    }

    var flow: TileWay {
        get { way }
        set {
            guard newValue != way, let tile = pictures[.none]?.first else { return }
            way = newValue
            pictures[.ready(.flow)] = TileMotion.flow.pictures(of: tile, way: way, palette: editor.project.palette)
            apply(.ready(.flow))
        }
    }

    /// Closes the step. Whoever ends up where they began has changed nothing.
    func finish() {
        guard isOpen else { return }
        isOpen = false
        let before = editor.projectBeforeChange.sheet(sheetID)?.moving ?? [], after = sheet?.moving ?? []
        if before.elementsEqual(after, by: { $0.isSame(as: $1) }) { editor.cancelChange() } else { editor.endChange() }
        // From now on, the first tile stands for all of them.
        guard choice == .turns, let sheet, let first = row.first else { return }
        editor.modeling.brush.area = sheet.tiles(touching: first)
        (editor.pixels.selection, editor.pixels.lastTile) = (nil, sheet.tile(at: first.corner))
    }

    // MARK: Drawing

    /// Goes on in Pixel mode, where every picture can be drawn. A tile that stands still gets a second picture for that.
    func draw() {
        if tile == nil {
            begin()
            var hasRoom = true
            editor.change(.movingTile) { project in
                if let index = project.sheetIndex(sheetID) { hasRoom = project.addPictures(to: area, onSheet: index) }
            }
            if !hasRoom { editor.notice = .sheetIsFull }
        }
        // The new picture is the one to draw on.
        let first = tile?.area ?? area, next = tile.flatMap { $0.motion == nil && own == nil && $0.frames.count == 2 ? $0.area(of: 1) : nil }
        finish()
        editor.activeSheetID = sheetID
        editor.mode = .pixel
        editor.pixels.paintsOnModel = false
        guard let sheet else { return }
        editor.pixels.focus(on: sheet.tile(at: (next ?? first).corner))
    }
}

nonisolated extension Sheet {
    /// Tiles in a row or a column, for sheets that bring their pictures along. Two or three tiles below each other are more likely the top, the
    /// side and the bottom of a block, unless they look alike.
    func row(in area: PixelRect) -> [PixelRect] {
        let tiles = tiles(touching: area), size = tileSize
        if tiles.width > 1, tiles.width > tiles.height {
            return (0..<tiles.width).map { PixelRect(x: (tiles.x + $0) * size, y: tiles.y * size, width: size, height: tiles.height * size) }
        }
        guard tiles.width == 1, tiles.height > 1 else { return [] }
        let column = (0..<tiles.height).map { PixelRect(x: tiles.x * size, y: (tiles.y + $0) * size, width: size, height: size) }
        return tiles.height > 3 || areAlike(column) ? column : []
    }

    /// Whether at least a third of the pixels stays the same from picture to picture.
    private func areAlike(_ areas: [PixelRect]) -> Bool {
        let pictures = areas.map(composite.cropped)
        return zip(pictures, pictures.dropFirst()).allSatisfy { a, b in zip(a.pixels, b.pixels).count { $0 == $1 } * 3 > a.pixels.count }
    }
}
