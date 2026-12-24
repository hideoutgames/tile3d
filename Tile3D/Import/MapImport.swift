import Foundation
import simd

/// Opens the maps of other editors as levels. Their files are found, unpacked and handed over like all others, see `ModelImport`.
nonisolated enum MapImport {
    static let formats = ["tmx", "tmj", "ldtk"]
    /// What a map may need besides pictures: tilesets, templates and levels in files of their own.
    static let companions = ["tsx", "tsj", "tx", "tj", "ldtkl"]

    static func isMap(_ url: URL) -> Bool { formats.contains(url.pathExtension.lowercased()) }

    /// Whether a file is only an older version that LDtk has kept. It puts them into folders with the time in their name.
    static func isBackup(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "ldtk" && url.deletingLastPathComponent().lastPathComponent.wholeMatch(of: /.*_\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d(_crash)?/) != nil
    }

    static func read(_ source: ModelSource) throws -> ImportedModel {
        let files = ImportFiles(source)
        guard let data = ImportFiles.read(source.file) else { throw ImportError.unreadable }
        let scene = try source.file.pathExtension.lowercased() == "ldtk" ? LDtkReader.read(data, files: files) : TiledReader.read(data, files: files)
        try Task.checkCancellation()
        return try MapBuilder.model(from: scene, files: files, named: source.name)
    }
}

/// What a file says about its maps, in the same words for every editor. A reader only translates its file into this, and `MapBuilder` makes
/// levels from it.
nonisolated struct MapScene: Sendable {
    /// Tiles that belong together: a picture with a grid of them, or a picture for each.
    nonisolated struct Tileset: Sendable {
        var name = ""
        /// The one with the grid.
        var picture: Picture?
        var tileSize = SIMD2(16, 16)
        /// Around all tiles of the grid, and between them.
        var margin = 0
        var spacing = 0
        /// How many tiles are in a row. The picture has to tell when nobody else does.
        var columns: Int?
        /// Tiles of the grid take up a multiple of this, with clear pixels around them.
        var unit = 1
        /// What does not come from the grid, by the number of its tile.
        var pieces: [Int: Piece] = [:]
        var motions: [Int: [Frame]] = [:]
        /// Where somebody bumps into a tile, in pixels from its upper left corner.
        var shapes: [Int: [[SIMD2<Double>]]] = [:]
        /// Tiles that nobody can walk through.
        var solid: Set<Int> = []
        /// Whether every tile fills one cell, whatever its size is.
        var fillsCells = false
        /// Which part of a tile and of the cells that it needs are at the same place, across and down. Usually that is the lower left corner.
        var anchor = SIMD2(0.0, 1)
    }

    nonisolated struct Picture: Sendable {
        /// Leads there from the file of the map.
        var path = ""
        /// Set when it is a part of the file.
        var data: Data?
        var image: PixelImage?
        /// The color that stands for nothing.
        var clearColor: RGBA?
    }

    nonisolated struct Piece: Sendable {
        var picture: Picture
        /// Nil for all of the picture.
        var area: PixelRect?
    }

    /// One picture of a tile that moves.
    nonisolated struct Frame: Sendable {
        var number: Int
        var milliseconds: Int
    }

    /// A tile the way it looks in some places.
    nonisolated struct Tile: Hashable, Sendable {
        enum Pose: Sendable {
            /// Stands when it is larger than a cell, such as a tree, and is a part of the ground otherwise.
            case automatic
            case lying, standing
        }

        /// A position in `tilesets`.
        var set: Int
        var number: Int
        /// The same as in `LevelPaint`.
        var turn = 0
        var pose = Pose.automatic
        /// Multiplied with its colors.
        var tint = RGBA.white
        /// In pixels, when that differs from its picture.
        var size: SIMD2<Int>?
    }

    /// Where a tile is: its upper left cell when it lies, and the one at the left of its foot when it stands.
    nonisolated struct Spot: Sendable {
        var place: SIMD2<Int32>
        /// How many pixels it lies beside that cell, up to half of one.
        var shift = SIMD2<Int16>.zero
        /// A position in `tiles`.
        var tile: Int32
        var isSolid = false

        init(place: SIMD2<Int32>, shift: SIMD2<Int16> = .zero, tile: Int32, isSolid: Bool = false) { (self.place, self.shift, self.tile, self.isSolid) = (place, shift, tile, isSolid) }

        /// Takes the cell that begins closest to a pixel.
        init(corner: SIMD2<Int>, cell: Int, tile: Int32) {
            let nearest = (corner &* 2 &+ cell).divided(by: cell * 2)
            self.init(place: SIMD2<Int32>(truncatingIfNeeded: nearest), shift: SIMD2<Int16>(truncatingIfNeeded: corner &- nearest &* cell), tile: tile)
        }
    }

    nonisolated struct Layer: Sendable {
        enum Kind: Sendable {
            case tiles
            /// Numbers that only have colors.
            case numbers
        }

        var name = ""
        var isVisible = true
        /// A position in the folders of its map.
        var folder: Int?
        var kind = Kind.tiles
        /// What its name says about whether somebody can walk there.
        var word = MapWord.none
        /// Whether its tiles are there to be seen for sure, because rules have put them there.
        var isPicture = false
        /// How many pixels its cells have from side to side.
        var cell: Int
        var spots: [Spot] = []
    }

    nonisolated struct Folder: Sendable {
        var name: String
        var parent: Int?
        var isVisible: Bool
    }

    nonisolated struct Map: Sendable {
        var name = ""
        /// In pixels of the world that it belongs to.
        var place = SIMD2(0, 0)
        /// How many floors it lies above or below the others.
        var floor = 0
        var world = 0
        /// In pixels. Nil for maps that go on wherever somebody has put a tile.
        var size: SIMD2<Int>?
        /// Whether nothing beyond its size shows.
        var isCut = false
        /// The lowest first.
        var layers: [Layer] = []
        /// Each comes before those that are in it.
        var folders: [Folder] = []
        /// Where nobody can walk, no matter which tiles are there: whole cells, and shapes whose corners are counted in cells.
        var cover = MapCover()
        var shapes: [[SIMD2<Double>]] = []
    }

    /// How many pixels most cells have from side to side.
    var cell = 16
    var tilesets: [Tileset] = []
    private(set) var tiles: [Tile] = []
    private(set) var maps: [Map] = []
    /// The names of all worlds, when there is more than one.
    var worlds: [String] = []
    /// Files that were not there.
    var missing: [String] = []
    private var numbers: [Tile: Int32] = [:]
    private var count = 0

    /// More tiles than this are nothing that anybody could work with here.
    static let mostTiles = 1 << 20

    /// The position of a tile, which joins the others when it is new.
    mutating func number(of tile: Tile) -> Int32 {
        if let known = numbers[tile] { return known }
        tiles.append(tile)
        numbers[tile] = Int32(tiles.count - 1)
        return Int32(tiles.count - 1)
    }

    /// Stops early when a file has too many tiles.
    mutating func reserve(_ tiles: Int) throws {
        count += tiles
        if tiles > Self.mostTiles || count > Self.mostTiles { throw ImportError.largeMap }
    }

    mutating func add(_ map: Map) { maps.append(map) }

    mutating func noteMissing(_ path: String) {
        let name = ImportFiles.name(of: path)
        if !missing.contains(name) { missing.append(name) }
    }
}

/// What a name says about whether somebody can walk there. No two people call that the same.
nonisolated enum MapWord: Sendable {
    case none
    /// Something that nobody gets through, such as a wall.
    case solid
    /// The collision itself. Many maps have a layer that is only there for that.
    case collision

    private static let collisions: Set = ["collision", "collisions", "collide", "collides", "collider", "colliders", "collidable", "hitbox", "hitboxes", "impassable", "unwalkable"]
    private static let solids: Set = [
        "solid", "solids", "wall", "walls", "block", "blocks", "blocked", "blocking", "blocker", "blockers", "obstacle", "obstacles", "barrier", "barriers", "fence", "fences"
    ]
    private static let ways: Set = ["walkable", "passable"]
    /// The upper end of a wall is drawn over the people behind it, and a picture on a wall is no wall.
    private static let exceptions: Set = [
        "above", "over", "overlay", "upper", "top", "tops", "front", "foreground", "behind", "back", "background", "shadow", "shadows", "decor", "deco", "decoration", "decorations", "detail", "details"
    ]
    private static let negations: Set = ["no", "non", "not", "without"]
    private static let refusals: Set = ["", "0", "false", "no", "none", "off", "null"]

    /// Takes names apart where their writing changes, such as in "wall_left" and "isSolid".
    private static func words(_ text: String) -> [String] {
        var words: [String] = [], current = "", wasSmall = false
        for letter in text {
            if !letter.isLetter || letter.isUppercase && wasSmall {
                if !current.isEmpty { words.append(current) }
                current = ""
            }
            if letter.isLetter { current += letter.lowercased() }
            wasSmall = letter.isLowercase
        }
        return current.isEmpty ? words : words + [current]
    }

    init(_ name: String) {
        // Nobody writes a novel into the name of a wall.
        let words = Self.words(String(name.prefix(200)))
        self = if !Self.negations.isDisjoint(with: words) { .none }
            else if !Self.collisions.isDisjoint(with: words) { .collision }
            else if !Self.solids.isDisjoint(with: words), Self.exceptions.isDisjoint(with: words) { .solid }
            else { .none }
    }

    /// Goes by a note that somebody has added, such as "solid: true" or "walkable: false". Nil when it is about something else.
    init?(note name: String, value: String) {
        let refuses = Self.refusals.contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        if !Self.ways.isDisjoint(with: Self.words(name)) {
            self = refuses ? .solid : .none
        } else if MapWord(name) != .none {
            self = refuses ? .none : MapWord(name)
        } else if Self.words(value).count < 3, MapWord(value) != .none {
            self = MapWord(value)
        } else {
            return nil
        }
    }
}
