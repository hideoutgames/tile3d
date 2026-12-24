import Foundation
import simd
import Testing
@testable import Tile3D

/// Maps from Tiled.
struct TiledTests {
    static let pictures = ["tiles.png": MapSample.sheet().pngData]

    /// Reads a map the way the app does, from a folder with everything that belongs to it.
    static func read(_ data: Data, _ name: String = "Map.tmx", with files: [String: Data] = pictures) async throws -> ImportedModel {
        let folder = try Importing.folder(files.merging([name: data]) { $1 })
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try #require(await ModelImport.sources(in: [folder]).first { $0.file.lastPathComponent == (name as NSString).lastPathComponent })
        return try await ModelImport.read(source)
    }

    static func problem(_ data: Data, _ name: String = "Map.tmx", with files: [String: Data] = pictures) async -> ImportError? {
        do {
            _ = try await read(data, name, with: files)
            return nil
        } catch { return error as? ImportError }
    }

    /// Every tile has to look the way it does in Tiled, seen from above. Zero stands for nothing.
    private func expectTiles(_ project: Project, _ width: Int, _ height: Int, _ number: (Int, Int) -> UInt32, sourceLocation: SourceLocation = #_sourceLocation) {
        for y in 0..<height {
            for x in 0..<width {
                for spot in MapSample.spots {
                    let place = SIMD2(Float(x - width / 2) + Float(spot.x) / 16, Float(y - height / 2) + Float(spot.y) / 16), number = number(x, y)
                    #expect(MapSample.seen(project, at: place) == (number == 0 ? nil : MapSample.color(shownBy: number, x: spot.x, y: spot.y)), "\(x) \(y) \(spot)", sourceLocation: sourceLocation)
                }
            }
        }
    }

    /// Eight ways to turn each of eight tiles, and some places without any.
    private static func number(_ x: Int, _ y: Int) -> UInt32 { (x + y * 3) % 11 == 10 ? 0 : MapSample.flips[x] | UInt32(y * 2 + x % 2 + 1) }
    private static let numbers = (0..<32).map { number($0 % 8, $0 / 8) }

    /// The cells that nobody can walk on, counted from the upper left corner of the map.
    static func blocked(_ project: Project, _ width: Int, _ height: Int) -> Set<SIMD2<Int>> {
        Set(project.objects[0].layers.compactMap(\.level).flatMap { MapSample.places($0) { $0.mark == .blocked } }.map { $0 &+ SIMD2(width / 2, height / 2) })
    }

    // MARK: Tiles

    @Test(arguments: MapSample.Packing.allCases) func everyWayToWriteAMapGivesTheSame(packing: MapSample.Packing) async throws {
        let xml = try await Self.read(MapSample.tmx(8, 4, MapSample.layer("Ground", 8, 4, Self.numbers, packing: packing)))
        let json = try await Self.read(MapSample.tmj(8, 4, layers: [MapSample.jsonLayer("Ground", 8, 4, Self.numbers, packing: packing)]), "Map.tmj")
        for model in [xml, json] {
            let project = model.project
            try Importing.expectUsable(project)
            expectTiles(project, 8, 4, Self.number)
            #expect(project.objects.map(\.name) == ["Map"] && project.layers.map(\.name) == ["Ground"] && project.pixelsPerUnit == 16 && model.missing.isEmpty)
            #expect(project.sheets.map(\.name) == ["Quarters"] && project.sheets[0].tileSize == 16 && project.sheets[0].composite.pixels == MapSample.sheet().pixels)
            let map = try #require(project.layers[0].level)
            #expect(map.cell == 16 && map.step == 16 && map.density == 16 && map.placement.matrix == .identity && map.bounds?.low == SIMD2(-4, -2))
        }
    }

    @Test func endlessMapsComeInPieces() async throws {
        func chunk(_ x: Int, _ y: Int, _ packing: MapSample.Packing) -> String {
            let numbers = (0..<16).map { index -> UInt32 in
                let place = SIMD2(x + index % 4 + 4, y + index / 4 + 2)
                return (0..<8).contains(place.x) && (0..<4).contains(place.y) ? Self.number(place.x, place.y) : 0
            }
            return "<chunk x=\"\(x)\" y=\"\(y)\" width=\"4\" height=\"4\">\(packing.text(numbers))</chunk>"
        }
        for packing in MapSample.Packing.allCases {
            let places = [(-4, -4), (0, -4), (-4, 0), (0, 0)], content = places.map { chunk($0, $1, packing) }.joined()
            let project = try await Self.read(MapSample.tmx(8, 4, isEndless: true, "<layer name=\"Ground\" width=\"8\" height=\"4\"><data\(packing.attributes)>\(content)</data></layer>")).project
            expectTiles(project, 8, 4, Self.number)
        }
        let chunks: [MapSample.JSON] = [["x": -4, "y": -2, "width": 8, "height": 4, "data": Self.numbers.map { Int($0) }]]
        let project = try await Self.read(MapSample.tmj(8, 4, isEndless: true, layers: [["type": "tilelayer", "name": "Ground", "visible": true, "opacity": 1, "chunks": chunks]]), "Map.tmj").project
        expectTiles(project, 8, 4, Self.number)
    }

    /// Sheets have no gaps between their tiles, and nothing where the color for nothing was.
    @Test func gapsAndColorsForNothingAreGone() async throws {
        let pink = RGBA(r: 255, g: 0, b: 255, a: 255), picture = MapSample.sheet(margin: 3, spacing: 2, gap: pink)
        var holes = picture
        for x in 0..<8 { holes[3 + x, 3] = pink }
        let set = "<tileset firstgid=\"1\" name=\"Gaps\" tilewidth=\"16\" tileheight=\"16\" margin=\"3\" spacing=\"2\" columns=\"4\" tilecount=\"8\"><image source=\"tiles.png\" trans=\"ff00ff\"/></tileset>"
        let project = try await Self.read(MapSample.tmx(8, 4, tilesets: set, MapSample.layer("Ground", 8, 4, Self.numbers)), with: ["tiles.png": holes.pngData]).project
        try Importing.expectUsable(project)
        expectTiles(project, 8, 4, Self.number)
        let sheet = project.sheets[0].composite
        #expect(sheet.width == 64 && sheet.height == 32 && sheet[0, 0] == .clear && sheet[8, 0] == MapSample.color(ofTile: 0, x: 8, y: 0) && !sheet.pixels.contains(pink))
        // Nobody has to say how many tiles are in a row.
        let guess = set.replacing(" columns=\"4\"", with: "").replacing("trans=\"ff00ff\"", with: "trans=\"#FF00FF\"")
        expectTiles(try await Self.read(MapSample.tmx(8, 4, tilesets: guess, MapSample.layer("Ground", 8, 4, Self.numbers)), with: ["tiles.png": picture.pngData]).project, 8, 4, Self.number)
    }

    @Test func onlySheetsInUseComeAlong() async throws {
        let second = "<tileset firstgid=\"9\" source=\"sets/other.tsx\"/>", other = "<tileset name=\"Other\" tilewidth=\"16\" tileheight=\"16\" columns=\"4\"><image source=\"../pictures/other.png\"/></tileset>"
        let files = ["tiles.png": MapSample.sheet().pngData, "sets/other.tsx": Data(other.utf8), "pictures/other.png": MapSample.sheet().pngData]
        let one = try await Self.read(MapSample.tmx(2, 1, tilesets: MapSample.tileset + second, MapSample.layer("Ground", 2, 1, [1, 2])), with: files)
        #expect(one.project.sheets.map(\.name) == ["Quarters"] && one.missing.isEmpty)
        let both = try await Self.read(MapSample.tmx(2, 1, tilesets: MapSample.tileset + second, MapSample.layer("Ground", 2, 1, [1, 12])), with: files).project
        #expect(both.sheets.map(\.name) == ["Quarters", "Other"])
        #expect(MapSample.seen(both, at: SIMD2(0.25, 0.25)) == MapSample.color(ofTile: 3, x: 4, y: 4))
        // A tileset in a file of its own can be JSON as well.
        let json = MapSample.data(["name": "Other", "tilewidth": 16, "tileheight": 16, "columns": 4, "tilecount": 8, "image": "../pictures/other.png", "type": "tileset"])
        let mixed = try await Self.read(MapSample.tmj(2, 1, layers: [MapSample.jsonLayer("Ground", 2, 1, [1, 2], packing: .csv)], tilesets: [["firstgid": 1, "source": "sets/other.tsj"]]), "Map.tmj", with: files.merging(["sets/other.tsj": json]) { $1 })
        #expect(mixed.project.sheets.map(\.name) == ["Other"] && MapSample.seen(mixed.project, at: SIMD2(0.75, 0.75)) == MapSample.color(ofTile: 1, x: 12, y: 12))
    }

    @Test func smallAndLargeTilesKeepTheirSize() async throws {
        // Eight pixels in a cell with sixteen: at its lower left.
        let small = "<tileset firstgid=\"1\" name=\"Small\" tilewidth=\"8\" tileheight=\"8\" columns=\"1\"><image source=\"small.png\"/></tileset>"
        let trees = "<tileset firstgid=\"5\" name=\"Trees\" tilewidth=\"32\" tileheight=\"48\" columns=\"2\"><image source=\"trees.png\"/></tileset>"
        var forest = PixelImage(width: 64, height: 48)
        forest.stamp(MapSample.tree(), x: 0, y: 0)
        forest.stamp(MapSample.tree(24, 40), x: 32, y: 8)
        let red = RGBA(r: 200, g: 0, b: 0, a: 255), files = ["small.png": MapSample.plain(red, 8).pngData, "trees.png": forest.pngData]
        let project = try await Self.read(MapSample.tmx(4, 4, tilesets: small + trees, MapSample.layer("Ground", 4, 4, [1, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0x8000_0005, 0, 0, 0, 6])), with: files).project
        try Importing.expectUsable(project)
        let layer = project.layers[0], map = try #require(layer.level), sheet = project.sheets.first { $0.name == "Small" }
        #expect(sheet?.width == 16 && sheet?.tileSize == 16 && MapSample.seen(project, at: SIMD2(-1.75, -1.25)) == red && MapSample.seen(project, at: SIMD2(-1.25, -1.75)) == nil)
        // Trees stand up, as large as they are, with their foot at the lower side of their cell.
        for (place, turn) in [(SIMD2(-2, 0), 0), (SIMD2(1, 0), 4), (SIMD2(1, 1), 0)] {
            let picture = try #require(map.paint(map[place].picture))
            #expect(map[place].floor == 0 && picture.width == 2 && picture.height == 3 && picture.turn == turn && picture.size == 16, "\(place)")
        }
        let trunk = layer.mesh.faces.indices.filter { abs(layer.mesh.normal(of: $0).y) < 0.1 }
        #expect(trunk.count == 3 && trunk.allSatisfy { layer.mesh.positions(of: $0).map(\.y).max() == 3 })
        #expect(project.sheets.first { $0.name == "Trees" }?.width == 64)
    }

    /// Tiles that are drawn in another size than their own.
    @Test func tilesCanFillTheirCells() async throws {
        let set = "<tileset firstgid=\"1\" name=\"Fine\" tilewidth=\"32\" tileheight=\"32\" columns=\"1\" tilerendersize=\"grid\"><image source=\"fine.png\"/></tileset>"
        let picture = ImportSample.picture(32, 32) { x, y in MapSample.color(ofTile: 0, x: x, y: y, size: 32) }
        let project = try await Self.read(MapSample.tmx(2, 1, tilesets: set, MapSample.layer("Ground", 2, 1, [1, 0x8000_0001])), with: ["fine.png": picture.pngData]).project
        try Importing.expectUsable(project)
        #expect(project.pixelsPerUnit == 16 && project.sheets[0].tileSize == 32 && project.layers[0].mesh.faces.count == 2)
        #expect(MapSample.seen(project, at: SIMD2(-0.75, 0.25)) == MapSample.color(ofTile: 0, x: 0, y: 0))
        #expect(MapSample.seen(project, at: SIMD2(0.25, 0.25)) == MapSample.color(ofTile: 0, x: 15, y: 0))
    }

    @Test func singlePicturesBecomeOneSheet() async throws {
        let set = """
            <tileset firstgid="1" name="Things" tilewidth="32" tileheight="48" columns="0" tilecount="4">
             <tile id="0"><image source="things/tree.png" width="32" height="48"/></tile>
             <tile id="4"><image source="things/red.png" width="16" height="16"/></tile>
             <tile id="7" x="16" y="0" width="16" height="16"><image source="tiles.png" width="64" height="32"/></tile>
             <tile id="9"><image source="things/blue.png" width="16" height="16"/></tile>
            </tileset>
            """
        let red = RGBA(r: 200, g: 0, b: 0, a: 255), blue = RGBA(r: 0, g: 0, b: 200, a: 255)
        let files = ["things/tree.png": MapSample.tree().pngData, "things/red.png": MapSample.plain(red).pngData, "things/blue.png": MapSample.plain(blue).pngData, "tiles.png": MapSample.sheet().pngData]
        let model = try await Self.read(MapSample.tmx(4, 1, tilesets: set, MapSample.layer("Ground", 4, 1, [5, 8, 1, 0])), with: files), project = model.project
        try Importing.expectUsable(project)
        let sheet = try #require(project.sheets.first), map = try #require(project.layers[0].level)
        #expect(project.sheets.count == 1 && sheet.name == "Things" && sheet.tileSize == 16 && model.missing.isEmpty)
        // The one that nobody uses is there for whoever goes on.
        #expect(sheet.composite.pixels.contains(blue) && sheet.composite.pixels.contains(red))
        #expect(MapSample.seen(project, at: SIMD2(-1.5, 0.5)) == red)
        for spot in MapSample.spots { #expect(MapSample.seen(project, at: SIMD2(-1 + Float(spot.x) / 16, Float(spot.y) / 16)) == MapSample.color(ofTile: 1, x: spot.x, y: spot.y)) }
        #expect(map.paint(map[SIMD2(0, 0)].picture).map { [$0.width, $0.height] } == [2, 3])
        // A picture that nothing shows does not have to be there.
        #expect(try await Self.read(MapSample.tmx(1, 1, tilesets: set, MapSample.layer("Ground", 1, 1, [5])), with: files.filter { $0.key != "things/blue.png" }).missing.isEmpty)
    }

    // MARK: Layers

    @Test func layersAndGroupsKeepTheirOrder() async throws {
        let content = MapSample.layer("Ground", 2, 2, [1, 1, 1, 1])
            + "<group name=\"House\" offsetx=\"16\"><layer name=\"Floor\" width=\"2\" height=\"2\"><data encoding=\"csv\">2,2,0,0</data></layer>"
            + "<group name=\"Upstairs\" visible=\"0\"><layer name=\"Floor\" width=\"2\" height=\"2\" offsety=\"16\"><data encoding=\"csv\">3,0,0,0</data></layer></group>"
            + "<group name=\"Notes\"><objectgroup name=\"Spawn\"><object x=\"3\" y=\"4\"/></objectgroup></group></group>"
            + "<layer name=\"Top\" width=\"2\" height=\"2\" visible=\"0\"><data encoding=\"csv\">4,0,0,0</data></layer>"
        let project = try await Self.read(MapSample.tmx(2, 2, content)).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Ground", "Floor", "Floor 2", "Upstairs", "House", "Top"])
        #expect(project.layers.map(\.isVisible) == [true, true, false, false, true, false] && project.layers.map(\.isFolder) == [false, false, false, true, true, false])
        #expect(project.layers[1].parent == project.layers[4].id && project.layers[2].parent == project.layers[3].id && project.layers[3].parent == project.layers[4].id && project.layers[5].parent == nil)
        // Whoever opens the list sees the topmost first.
        #expect(project.layerTree.map(\.layer.name) == ["Top", "House", "Upstairs", "Floor 2", "Floor", "Ground"])
        // Layers that were moved are there as well: one cell to the right, and one down.
        #expect(MapSample.places(project.layers[1].level!) { $0.floor != 0 } == [SIMD2(0, -1), SIMD2(1, -1)] && MapSample.places(project.layers[2].level!) { $0.floor != 0 } == [SIMD2(0, 0)])
        #expect(project.objects[0].levelStacks == [[0, 1, 2, 5]])
    }

    /// Layers can be moved by single pixels.
    @Test func layersCanLieBesideTheCells() async throws {
        let content = MapSample.layer("Ground", 2, 2, [1, 1, 1, 1]) + MapSample.layer("Roof", 2, 2, [2, 3, 0, 0], "offsetx=\"4\" offsety=\"-19\"")
        let project = try await Self.read(MapSample.tmx(2, 2, content)).project
        try Importing.expectUsable(project)
        let box = project.layers[1].mesh.bounds!
        #expect(project.layers.map(\.name) == ["Ground", "Roof"] && project.layers[1].level?.cell == 16 && box.min.y > project.layers[0].mesh.bounds!.max.y)
        #expect(simd_distance(SIMD2(box.min.x, box.min.z), SIMD2(-1 + 4.0 / 16, -1 - 19.0 / 16)) < 1e-5 && simd_distance(SIMD2(box.max.x, box.max.z), SIMD2(1 + 4.0 / 16, -19.0 / 16)) < 1e-5)
        #expect(MapSample.seen(project, at: SIMD2(0.5, -2)) == MapSample.color(ofTile: 2, x: 4, y: 3))
    }

    /// Shadows are often black tiles that half shine through.
    @Test func colorsOfALayerGoIntoItsSheet() async throws {
        let content = MapSample.layer("Ground", 1, 1, [1]) + MapSample.layer("Shadow", 1, 1, [1], "opacity=\"0.5\"") + MapSample.layer("Red", 1, 1, [2], "tintcolor=\"#80ff0000\"") + MapSample.layer("Gone", 1, 1, [3], "opacity=\"0\"")
        let project = try await Self.read(MapSample.tmx(1, 1, content)).project
        try Importing.expectUsable(project)
        #expect(project.sheets.map(\.name) == ["Quarters", "Quarters 50%", "Quarters 2"] && project.layers.map(\.isVisible) == [true, true, true, false])
        func color(_ layer: Int) -> RGBA? { MapSample.seen(project, at: SIMD2(0.25, 0.25), layers: [project.layers[layer]]) }
        #expect(color(0) == RGBA(r: 220, g: 0, b: 0, a: 255) && color(1) == RGBA(r: 220, g: 0, b: 0, a: 128) && color(2) == RGBA(r: 220, g: 0, b: 0, a: 128))
        // Something that cannot be seen comes back as a whole when it is shown again.
        #expect(project.layers[3].level?.paints.first?.sheet == project.sheets[0].id)
    }

    /// Somebody may have painted the ground as a whole. What passes by in the distance is not part of it.
    @Test func picturesOfALayerAreCutIntoCells() async throws {
        let ground = ImportSample.picture(40, 24) { x, y in RGBA(r: UInt8(x * 6), g: UInt8(y * 10), b: 90, a: 255) }, files = ["art/ground.png": ground.pngData, "sky.png": MapSample.plain(.white, 32).pngData, "tiles.png": MapSample.sheet().pngData]
        let content = "<imagelayer name=\"Ground\" offsetx=\"16\" offsety=\"16\"><image source=\"art/ground.png\" width=\"40\" height=\"24\"/></imagelayer><imagelayer name=\"Sky\" parallaxx=\"0.5\"><image source=\"sky.png\"/></imagelayer>"
        let json: [MapSample.JSON] = [["type": "imagelayer", "name": "Ground", "visible": true, "opacity": 1, "offsetx": 16, "offsety": 16, "image": "art/ground.png"], ["type": "imagelayer", "name": "Sky", "visible": true, "opacity": 1, "parallaxx": 0.5, "image": "sky.png"]]
        for model in [try await Self.read(MapSample.tmx(4, 4, content), with: files), try await Self.read(MapSample.tmj(4, 4, layers: json), "Map.tmj", with: files)] {
            let project = model.project
            try Importing.expectUsable(project)
            #expect(project.layers.map(\.name) == ["Ground", "Sky"] && project.layers.map(\.isVisible) == [true, false] && project.sheets.map(\.name) == ["ground", "sky"])
            #expect(project.sheets[0].width == 48 && project.sheets[0].height == 32 && project.sheets[0].tileSize == 16 && project.layers[0].mesh.faces.count == 6)
            for (x, y) in [(0, 0), (17, 3), (39, 23), (8, 20), (31, 15)] { #expect(MapSample.seen(project, at: SIMD2(Float(x) + 0.5, Float(y) + 0.5) / 16 - 1) == ground[x, y]) }
            #expect(MapSample.seen(project, at: SIMD2(41, 3) / 16 - 1) == nil)
        }
    }

    // MARK: Objects

    private static let trees = "<tileset firstgid=\"9\" source=\"sets/trees.tsx\"/>"
    private static let forest = [
        "tiles.png": MapSample.sheet().pngData, "sets/tree.png": MapSample.tree().pngData, "sets/trees.tsx": Data("<tileset name=\"Trees\" tilewidth=\"32\" tileheight=\"48\" columns=\"1\"><image source=\"tree.png\"/></tileset>".utf8),
        "templates/tree.tx": Data("<template><tileset firstgid=\"1\" source=\"../sets/trees.tsx\"/><object name=\"Oak\" gid=\"1\" width=\"32\" height=\"48\"/></template>".utf8)
    ]
    private static func garden(_ objects: String) -> Data { MapSample.tmx(8, 8, tilesets: MapSample.tileset + trees, MapSample.layer("Ground", 8, 8, Array(repeating: 1, count: 64)) + objects) }

    @Test func tilesAmongObjectsStandAtTheirPlace() async throws {
        let objects = MapSample.objects("Trees", """
            <object id="1" gid="9" x="32" y="64" width="32" height="48"/>
            <object id="2" gid="2147483657" x="80" y="40" width="32" height="48"/>
            <object id="3" gid="9" x="0" y="96" width="32" height="48" visible="0"/>
            <object id="4" gid="9" x="64" y="112" width="64" height="96"/>
            <object id="5" gid="9" x="16" y="96" width="32" height="48" rotation="90"/>
            <object id="6" gid="1" x="32" y="64" width="16" height="16"/>
            <object id="7" template="templates/tree.tx" x="96" y="16"/>
            """)
        let project = try await Self.read(Self.garden(objects), with: Self.forest).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Ground", "Trees", "Trees 2"] && project.sheets.map(\.name) == ["Quarters", "Trees"])
        let map = try #require(project.layers[1].level), more = try #require(project.layers[2].level)
        func picture(_ x: Int, _ y: Int, _ map: LevelMap) -> [Int]? { map.paint(map[SIMD2(x - 4, y - 4)].picture).map { [$0.columns, $0.rows, $0.turn, $0.size] } }
        #expect(MapSample.places(map) { $0.picture != 0 }.count == 5 && MapSample.places(map) { $0.floor != 0 }.isEmpty)
        #expect(picture(2, 3, map) == [2, 3, 0, 16] && picture(5, 2, map) == [2, 3, 4, 16] && picture(4, 6, map) == [4, 6, 0, 8])
        // Fallen over to the right, it lies below the point that it turned around.
        #expect(picture(1, 7, map) == [3, 2, 1, 16])
        // The one from a file of its own, and a small one at the same place as the first.
        #expect(picture(6, 0, map) == [2, 3, 0, 16] && picture(2, 3, more) == [1, 1, 0, 16])
        // Whatever is raised lifts them.
        var raised = project
        raised.layers[0].level![SIMD2(-2, -1)].setHeight(2)
        raised.updateLevels(since: project, using: LevelMesher())
        #expect(raised.layers[2].mesh.bounds.map { $0.min.y > 1.99 && $0.max.y < 3.1 } == true)
    }

    @Test func tilesetsSayWhereObjectsAreHeld() async throws {
        let files = Self.forest.merging(["sets/trees.tsx": Data("<tileset name=\"Trees\" tilewidth=\"32\" tileheight=\"48\" columns=\"1\" objectalignment=\"bottom\"><image source=\"tree.png\"/></tileset>".utf8)]) { $1 }
        let project = try await Self.read(Self.garden(MapSample.objects("Trees", "<object id=\"1\" gid=\"9\" x=\"64\" y=\"64\" width=\"32\" height=\"48\"/>")), with: files).project
        #expect(MapSample.places(project.layers[1].level!) { $0.picture != 0 } == [SIMD2(3 - 4, 3 - 4)])
    }

    // MARK: Collisions

    /// A floor of eight different tiles, with whatever the tileset says about them.
    @Test func tilesTellWhereNobodyCanWalk() async throws {
        func shape(_ id: Int, _ content: String) -> String { "<tile id=\"\(id)\"><objectgroup>\(content)</objectgroup></tile>" }
        let notes = shape(0, "<object x=\"0\" y=\"0\" width=\"16\" height=\"16\"/>") + shape(1, "<object x=\"6\" y=\"6\" width=\"4\" height=\"4\"/>") + shape(2, "<object x=\"0\" y=\"8\" width=\"16\" height=\"8\"/>")
            + shape(3, "<object x=\"0\" y=\"0\"><polygon points=\"0,0 16,0 16,16\"/></object>") + "<tile id=\"4\" type=\"Wall\"/><tile id=\"5\"><properties><property name=\"isSolid\" type=\"bool\" value=\"true\"/></properties></tile>"
            + "<tile id=\"6\" class=\"wall\"><properties><property name=\"collides\" type=\"bool\" value=\"false\"/></properties></tile>" + shape(7, "<object x=\"0\" y=\"0\" width=\"16\" height=\"16\"><ellipse/></object>")
        let set = MapSample.tileset.replacing("</tileset>", with: notes + "</tileset>")
        let project = try await Self.read(MapSample.tmx(8, 1, tilesets: set, MapSample.layer("Ground", 8, 1, Array(1...8)) + MapSample.layer("Flowers", 8, 1, Array(repeating: 1, count: 8), "visible=\"0\""))).project
        try Importing.expectUsable(project)
        #expect(Self.blocked(project, 8, 1) == Set([0, 2, 3, 4, 5, 7].map { SIMD2($0, 0) }))
        // The marks are on the lowest layer, and a collision is made from them.
        #expect(project.layers.map(\.name) == ["Collision", "Ground", "Flowers"] && project.layers[0].collision?.followsLevel == true)
        #expect(MapSample.places(project.layers[2].level!) { $0.mark == .blocked }.isEmpty)
        let shapes = project.layers[0].mesh.pieces.count, high = project.layers[0].mesh.bounds!.max.y
        #expect(shapes > 1 && high == 2)
        // Without anything in the way, there is nothing to bump into.
        #expect(try await Self.read(MapSample.tmx(8, 1, MapSample.layer("Ground", 8, 1, Array(1...8)))).project.layers.map(\.name) == ["Ground"])
    }

    /// Shapes turn with their tiles, and belong to the lower end of a tree.
    @Test func shapesTurnWithTheirTiles() async throws {
        let notes = "<tile id=\"0\"><objectgroup><object x=\"0\" y=\"0\" width=\"32\" height=\"16\"/></objectgroup></tile>"
        let set = "<tileset firstgid=\"1\" name=\"Beds\" tilewidth=\"32\" tileheight=\"32\" columns=\"1\"><image source=\"bed.png\"/>\(notes)</tileset>"
        let ground = "<tileset firstgid=\"9\" name=\"Quarters\" tilewidth=\"16\" tileheight=\"16\" columns=\"4\"><image source=\"tiles.png\"/></tileset>", files = Self.pictures.merging(["bed.png": MapSample.plain(.black, 32).pngData]) { $1 }
        // Upper half, right half, lower half and left half of a square with two cells on each side. Its lower left cell is at 2, 3.
        for (flip, blocked) in [(UInt32(0), [SIMD2(2, 2), SIMD2(3, 2)]), (0xA000_0000, [SIMD2(3, 2), SIMD2(3, 3)]), (0x4000_0000, [SIMD2(2, 3), SIMD2(3, 3)]), (0x6000_0000, [SIMD2(2, 2), SIMD2(2, 3)])] {
            var beds = [UInt32](repeating: 0, count: 64)
            beds[3 * 8 + 2] = flip | 1
            let project = try await Self.read(MapSample.tmx(8, 8, tilesets: set + ground, MapSample.layer("Ground", 8, 8, Array(repeating: 9, count: 64)) + MapSample.layer("Beds", 8, 8, beds)), with: files).project
            #expect(Self.blocked(project, 8, 8) == Set(blocked), "\(flip >> 29)")
        }
    }

    @Test func objectsTellWhereNobodyCanWalk() async throws {
        let content = MapSample.objects("Collisions", """
            <object id="1" x="16" y="16" width="32" height="16"/>
            <object id="2" x="64" y="0" width="32" height="16" rotation="90"/>
            <object id="3" x="80" y="64"><polygon points="0,0 48,0 48,32 0,32"/></object>
            <object id="4" x="0" y="96"><point/></object>
            <object id="5" x="0" y="80"><polyline points="0,0 64,0"/></object>
            <object id="6" x="96" y="0" width="16" height="4"/>
            """) + MapSample.objects("Things", "<object id=\"7\" type=\"Wall\" x=\"0\" y=\"112\" width=\"16\" height=\"16\"/><object id=\"8\" name=\"Shop\" x=\"32\" y=\"112\" width=\"16\" height=\"16\"/>")
        let project = try await Self.read(Self.garden(content), with: Self.forest).project
        let expected = [SIMD2(1, 1), SIMD2(2, 1), SIMD2(3, 0), SIMD2(3, 1), SIMD2(5, 4), SIMD2(6, 4), SIMD2(7, 4), SIMD2(5, 5), SIMD2(6, 5), SIMD2(7, 5), SIMD2(0, 7)]
        #expect(Self.blocked(project, 8, 8) == Set(expected) && project.layers.map(\.name) == ["Collision", "Ground"])
    }

    /// Many maps have walls where nothing is drawn, so that nobody walks off the edge.
    @Test func wallsAroundTheEdgeStay() async throws {
        let red = MapSample.plain(RGBA(r: 255, g: 0, b: 0, a: 128)), signs = "<tileset firstgid=\"20\" name=\"Signs\" tilewidth=\"16\" tileheight=\"16\" columns=\"1\"><image source=\"red.png\"/></tileset>"
        let isGround = (0..<24).map { (1...4).contains($0 % 6) && (1...2).contains($0 / 6) }
        let content = MapSample.layer("Ground", 6, 4, isGround.map { $0 ? 1 : 0 }) + MapSample.layer("Flowers", 6, 4, isGround.map { $0 ? 2 : 0 }) + MapSample.layer("Collision", 6, 4, isGround.map { $0 ? 0 : 20 })
        let project = try await Self.read(MapSample.tmx(6, 4, tilesets: MapSample.tileset + signs, content), with: Self.pictures.merging(["red.png": red.pngData]) { $1 }).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Collision", "Ground", "Flowers"] && project.layers[1].mesh.faces.count == 8 && project.layers[2].mesh.faces.count == 8)
        let marks = MapSample.places(project.layers[1].level!) { $0.mark == .blocked && !$0.exists }
        #expect(marks == Set((0..<24).filter { !isGround[$0] }.map { SIMD2($0 % 6 - 3, $0 / 6 - 2) }) && MapSample.places(project.layers[2].level!) { $0.mark != .automatic }.isEmpty)
        let bounds = try #require(project.layers[0].mesh.bounds)
        #expect(bounds.min == SIMD3(-3, -0.5, -2) && bounds.max == SIMD3(3, 2, 2))
    }

    /// Shapes around a map often go on forever. The first wall stops everybody, so the others are not worth a cell.
    @Test func wallsEndRightBesideTheMap() async throws {
        let walls = MapSample.objects("Collisions", """
            <object x="-100000" y="-100000" width="100000" height="200000"/><object x="64" y="-100000" width="100000" height="200000"/>
            <object x="-100000" y="-100000" width="200000" height="100000"/><object x="-100000" y="64" width="200000" height="100000"/>
            """)
        let project = try await Self.read(MapSample.tmx(4, 4, MapSample.layer("Ground", 4, 4, Array(repeating: 1, count: 16)) + walls)).project
        let ring = (0..<36).map { SIMD2($0 % 6 - 1, $0 / 6 - 1) }.filter { !(0..<4).contains($0.x) || !(0..<4).contains($0.y) }
        #expect(Self.blocked(project, 4, 4) == Set(ring) && project.layers[0].mesh.bounds?.max == SIMD3(3, 2, 3) && project.layers[1].mesh.faces.count == 16)

        // On maps without an end, the tiles say how far it goes. When these are extremely far apart, only what is drawn counts.
        func map(_ places: [(Int, Int)]) -> Data {
            let chunks = places.map { "<chunk x=\"\($0)\" y=\"\($1)\" width=\"1\" height=\"1\">1</chunk>" }.joined()
            return MapSample.tmx(1, 1, isEndless: true, "<layer name=\"Ground\" width=\"1\" height=\"1\"><data encoding=\"csv\">\(chunks)</data></layer>" + MapSample.objects("Walls", "<object x=\"-9000000\" y=\"-9000000\" width=\"90000000\" height=\"90000000\"/>"))
        }
        let start = ContinuousClock.now, near = try await Self.read(map([(0, 0), (200, 100)])).project, far = try await Self.read(map([(0, 0), (1500, 0), (0, 1000)])).project
        #expect(Self.blocked(near, 0, 0).count == 203 * 103 && Self.blocked(far, 0, 0).count == 3)
        // The three of them, each with the floor below it.
        #expect(far.layers[0].mesh.pieces.count == 6)
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    /// Nobody walks through the trunk of a solid tree. What is below its leaves stays free.
    @Test func solidTreesBlockTheirTrunk() async throws {
        let wide = MapSample.tree(48, 48), set = "<tileset name=\"Trees\" tilewidth=\"48\" tileheight=\"48\" columns=\"1\"><image source=\"tree.png\"/><tile id=\"0\" type=\"obstacle\"/></tileset>"
        let files = Self.forest.merging(["sets/trees.tsx": Data(set.utf8), "sets/tree.png": wide.pngData]) { $1 }
        let project = try await Self.read(Self.garden(MapSample.objects("Trees", "<object id=\"1\" gid=\"9\" x=\"32\" y=\"64\" width=\"48\" height=\"48\"/>")), with: files).project
        #expect(Self.blocked(project, 8, 8) == [SIMD2(3, 3)])
    }

    @Test func layersForCollisionsShowNothing() async throws {
        let red = MapSample.plain(RGBA(r: 255, g: 0, b: 0, a: 128)), signs = "<tileset firstgid=\"20\" name=\"Signs\" tilewidth=\"16\" tileheight=\"16\" columns=\"1\"><image source=\"red.png\"/></tileset>"
        let files = Self.pictures.merging(["red.png": red.pngData]) { $1 }, ground = MapSample.layer("Ground", 4, 1, [1, 2, 3, 4])
        func read(_ content: String, tilesets: String = MapSample.tileset + signs) async throws -> Project { try await Self.read(MapSample.tmx(4, 1, tilesets: tilesets, content), with: files).project }
        for name in ["Collision", "collision_layer", "Solid", "Blocked"] {
            let project = try await read(ground + MapSample.layer(name, 4, 1, [0, 20, 20, 0]))
            try Importing.expectUsable(project)
            #expect(project.layers.map(\.name) == ["Collision", "Ground"] && project.sheets.map(\.name) == ["Quarters"] && Self.blocked(project, 4, 1) == [SIMD2(1, 0), SIMD2(2, 0)], "\(name)")
        }
        // Somebody may give that name to what people see as well.
        let houses = try await read(ground + MapSample.layer("Collision", 4, 1, [5, 6, 7, 0]) + MapSample.layer("Walls", 4, 1, [0, 0, 0, 8]) + MapSample.layer("Walls Above", 4, 1, [1, 0, 0, 0]))
        #expect(houses.layers.map(\.name) == ["Collision", "Ground", "Collision 2", "Walls", "Walls Above"] && Self.blocked(houses, 4, 1).count == 4)
        // A hidden one is only there for the game, whatever is on it. Hidden walls may be worth a look.
        let hidden = try await read(ground + MapSample.layer("Collision", 4, 1, [5, 6, 7, 0], "visible=\"0\"") + MapSample.layer("Walls", 4, 1, [0, 0, 7, 8], "visible=\"0\""))
        #expect(hidden.layers.map(\.name) == ["Collision", "Ground", "Walls"] && hidden.layers.map(\.isVisible) == [true, true, false] && Self.blocked(hidden, 4, 1).count == 4)
        // When there is nothing else, it is better than an empty map.
        let alone = try await read(MapSample.layer("Collision", 4, 1, [20, 20, 0, 20], "visible=\"0\""))
        #expect(alone.layers.map(\.name) == ["Collision", "Collision 2"] && alone.layers[1].isVisible && alone.layers[1].mesh.faces.count == 3)
        // The tileset may not even be there.
        let lost = try await Self.read(MapSample.tmx(4, 1, tilesets: MapSample.tileset + signs, ground + MapSample.layer("Collision", 4, 1, [0, 20, 20, 0])))
        #expect(lost.missing.isEmpty && Self.blocked(lost.project, 4, 1).count == 2)
        // Walls that nobody can see any more are worth a word.
        #expect(try await Self.read(MapSample.tmx(4, 1, tilesets: MapSample.tileset + signs, ground + MapSample.layer("Walls", 4, 1, [0, 20, 20, 0]))).missing == ["red.png"])
    }

    @Test func namesSayWhetherSomebodyCanWalk() {
        for name in ["Collision", "collisions", "HasCollider", "layer_hitbox", "COLLISION 2"] { #expect(MapWord(name) == .collision, "\(name)") }
        for name in ["Wall", "stone_walls", "isSolid", "Blocks", "Obstacle-3"] { #expect(MapWord(name) == .solid, "\(name)") }
        for name in ["", "Ground", "Wallpaper", "Wall Tops", "WallDecoration", "no collision", "Not solid", "Blockade Runner", "Above walls"] { #expect(MapWord(name) == .none, "\(name)") }
        #expect(MapWord(note: "walkable", value: "false") == .solid && MapWord(note: "walkable", value: "true") == MapWord.none && MapWord(note: "solid", value: "0") == MapWord.none)
        #expect(MapWord(note: "kind", value: "wall") == .solid && MapWord(note: "text", value: "Somebody has painted a wall") == nil && MapWord(note: "price", value: "12") == nil)
    }

    // MARK: Motion

    @Test func animatedTilesMove() async throws {
        func motion(_ id: Int, _ frames: [(Int, Int)]) -> String { "<tile id=\"\(id)\"><animation>\(frames.map { "<frame tileid=\"\($0)\" duration=\"\($1)\"/>" }.joined())</animation></tile>" }
        let notes = motion(0, [(0, 200), (1, 200), (2, 200)]) + motion(3, [(3, 100), (4, 100), (5, 100), (4, 100)]) + motion(6, [(7, 100), (6, 300)])
        let project = try await Self.read(MapSample.tmx(4, 1, tilesets: MapSample.tileset.replacing("</tileset>", with: notes + "</tileset>"), MapSample.layer("Water", 4, 1, [1, 4, 7, 3]))).project
        try Importing.expectUsable(project)
        let moving = project.sheets[0].moving
        #expect(moving.count == 3)
        #expect(moving[0].frames == [0, 1, 2].map { PixelPoint(x: $0 * 16, y: 0) } && moving[0].rate == 5 && !moving[0].swings && moving[0].width == 16)
        // There and back again takes only half of the pictures.
        #expect(moving[1].frames == [PixelPoint(x: 48, y: 0), PixelPoint(x: 0, y: 16), PixelPoint(x: 16, y: 16)] && moving[1].swings && moving[1].rate == 10)
        // It begins with another tile, and that is what the map shows. The other one stays three times as long.
        #expect(moving[2].frames.map(\.x) == [48, 32, 32] && moving[2].swings && moving[2].count == 4 && MapSample.seen(project, at: SIMD2(0.25, 0.25)) == MapSample.color(ofTile: 7, x: 4, y: 4))
        // A tile that stands still on the map must not start to move because another one shows the same.
        let both = try await Self.read(MapSample.tmx(2, 1, tilesets: MapSample.tileset.replacing("</tileset>", with: motion(6, [(7, 100), (6, 100)]) + "</tileset>"), MapSample.layer("Water", 2, 1, [7, 8]))).project
        #expect(both.sheets[0].moving.isEmpty)
    }

    // MARK: Problems

    @Test func whatIsMissingHasAName() async throws {
        let trees = MapSample.layer("Trees", 2, 1, [9, 0]), content = MapSample.layer("Ground", 2, 1, [1, 2]) + trees
        let part = try await Self.read(MapSample.tmx(2, 1, tilesets: MapSample.tileset + Self.trees, content))
        #expect(part.missing == ["trees.tsx"] && part.note?.contains("trees.tsx") == true && part.project.layers.map(\.name) == ["Ground"])
        let picture = try await Self.read(MapSample.tmx(2, 1, tilesets: MapSample.tileset + Self.trees, content), with: Self.forest.filter { $0.key != "sets/tree.png" })
        #expect(picture.missing == ["tree.png"] && picture.note?.contains("texture") == true && picture.project.sheets.count == 1)
        #expect(await Self.problem(MapSample.tmx(2, 1, content), with: [:]) == .missing("tiles.png"))
        // Some drawings can only be read by the app that they come from. A copy beside them is just as good.
        let drawn = MapSample.tileset.replacing("tiles.png", with: "art/tiles.aseprite"), ground = MapSample.layer("Ground", 2, 1, [1, 2])
        #expect(try await Self.read(MapSample.tmx(2, 1, tilesets: drawn, ground), with: ["art/tiles.aseprite": Data([1, 2, 3]), "art/tiles.png": MapSample.sheet().pngData]).missing.isEmpty)
        let problem = await Self.problem(MapSample.tmx(2, 1, tilesets: drawn, ground), with: ["art/tiles.aseprite": Data([1, 2, 3])])
        #expect(problem == .missing("tiles.aseprite") && problem?.errorDescription?.contains("PNG") == true)
        #expect(await Self.problem(MapSample.tmx(2, 1, tilesets: Self.trees, trees), with: [:]) == .missing("trees.tsx"))
    }

    @Test func otherMapsSayWhyTheyCannotBeOpened() async throws {
        let layer = MapSample.layer("Ground", 2, 1, [1, 2]), map = String(decoding: MapSample.tmx(2, 1, layer), as: UTF8.self)
        func problem(_ old: String, _ new: String) async -> ImportError? { await Self.problem(Data(map.replacing(old, with: new).utf8)) }
        for kind in ["isometric", "staggered", "hexagonal", "oblique"] { #expect(await problem("orthogonal", kind) == .tiltedMap) }
        #expect(await problem("tileheight=\"16\" infinite", "tileheight=\"24\" infinite") == .stretchedMap)
        #expect(await problem("encoding=\"csv\"", "encoding=\"base64\" compression=\"zstd\"") == .packedMap)
        #expect(await problem("encoding=\"csv\"", "encoding=\"base64\" compression=\"zlib\"") == .unreadable)
        #expect(await problem("width=\"2\" height=\"1\" ><data", "width=\"60000\" height=\"60000\" ><data") == .largeMap)
        #expect(await problem(layer, "") == .emptyMap)
        #expect(await problem(layer, MapSample.objects("Spawn", "<object x=\"4\" y=\"4\"/>")) == .emptyMap)
        for text in ["", "This is no map.", "<map", "{}", "[1, 2]", "<tileset tilewidth=\"16\"/>"] { #expect(await Self.problem(Data(text.utf8)) == .unreadable, "\(text)") }
        for problem in [ImportError.tiltedMap, .stretchedMap, .packedMap, .emptyMap, .largeMap] { #expect(problem.errorDescription?.isEmpty == false) }
    }

    /// Tiles so far away that no level reaches them.
    @Test func farAwayTilesAreTooMuch() async throws {
        func chunk(_ x: Int) -> String { "<chunk x=\"\(x)\" y=\"0\" width=\"1\" height=\"1\">1</chunk>" }
        func map(_ x: Int) -> Data { MapSample.tmx(1, 1, isEndless: true, "<layer name=\"Ground\" width=\"1\" height=\"1\"><data encoding=\"csv\">\(chunk(0))\(chunk(x))</data></layer>") }
        #expect(await Self.problem(map(900_000_000)) == .largeMap)
        #expect(try await Self.read(map(3000)).project.layers[0].mesh.faces.count == 2)
    }
}
