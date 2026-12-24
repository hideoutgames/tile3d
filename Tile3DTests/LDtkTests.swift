import Foundation
import simd
import Testing
import UniformTypeIdentifiers
@testable import Tile3D

/// Worlds from LDtk.
struct LDtkTests {
    private typealias JSON = MapSample.JSON

    private func read(_ data: Data, with files: [String: Data] = TiledTests.pictures) async throws -> ImportedModel { try await TiledTests.read(data, "World.ldtk", with: files) }
    private func problem(_ data: Data, with files: [String: Data] = TiledTests.pictures) async -> ImportError? { await TiledTests.problem(data, "World.ldtk", with: files) }

    /// A floor out of one tile.
    private static func floor(_ width: Int, _ height: Int, named name: String = "Ground", tile: Int = 0) -> JSON {
        MapSample.ldtkLayer(name, "Tiles", width, height, ["gridTiles": (0..<width * height).map { MapSample.tile(tile, $0 % width * 16, $0 / width * 16) }])
    }

    private func color(ofTile number: Int, _ spot: SIMD2<Int>, flip: Int = 0) -> RGBA { MapSample.color(ofTile: number, x: flip & 1 == 0 ? spot.x : 15 - spot.x, y: flip & 2 == 0 ? spot.y : 15 - spot.y) }

    private func expectTile(_ project: Project, _ place: SIMD2<Int>, _ number: Int, flip: Int = 0, layers: [ModelLayer]? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        for spot in MapSample.spots {
            let at = SIMD2(Float(place.x) + Float(spot.x) / 16, Float(place.y) + Float(spot.y) / 16)
            #expect(MapSample.seen(project, at: at, layers: layers) == color(ofTile: number, spot, flip: flip), "\(place) \(spot)", sourceLocation: sourceLocation)
        }
    }

    private static func blocked(_ object: SceneObject) -> Set<SIMD2<Int>> { Set(object.layers.compactMap(\.level).flatMap { MapSample.places($0) { $0.mark == .blocked } }) }

    // MARK: Levels

    @Test func levelsAreObjectsAtTheirPlace() async throws {
        let flips = MapSample.ldtkLayer("Flips", "Tiles", 4, 2, ["gridTiles": (0..<8).map { MapSample.tile($0, $0 % 4 * 16, $0 / 4 * 16, flip: $0 % 4) }])
        let project = try await read(MapSample.ldtk([MapSample.level("Village", 4, 4, layers: [Self.floor(4, 4)]), MapSample.level("Cave", x: 64, y: 32, 4, 2, layers: [flips])])).project
        try Importing.expectUsable(project)
        #expect(project.objects.map(\.name) == ["Village", "Cave"] && project.sheets.map(\.name) == ["Quarters"] && project.pixelsPerUnit == 16 && project.folders.isEmpty)
        // Together they go from -4 to 4 and from -2 to 2.
        expectTile(project, SIMD2(-4, -2), 0)
        expectTile(project, SIMD2(-1, 1), 0)
        for number in 0..<8 { expectTile(project, SIMD2(number % 4, number / 4), number, flip: number % 4) }
        #expect(MapSample.seen(project, at: SIMD2(1.5, -1.5)) == nil)
        // Each of them turns around its own middle.
        #expect(project.objects.map(\.origin) == [SIMD3(-2, 0, 0), SIMD3(2, 0, 1)])
        // One level alone has the name of the file.
        let alone = try await read(MapSample.ldtk([MapSample.level("Level_0", x: 640, y: -320, 4, 4, layers: [Self.floor(4, 4)])])).project
        #expect(alone.objects.map(\.name) == ["World"] && alone.objects[0].origin == .zero && alone.objects[0].bounds!.min == SIMD3(-2, 0, -2))
    }

    @Test(arguments: [("LinearHorizontal", SIMD3<Float>(6, 0, 0)), ("LinearVertical", SIMD3(0, 0, 6))]) func levelsInARowDoNotLieOnEachOther(layout: String, way: SIMD3<Float>) async throws {
        let levels = (0..<3).map { MapSample.level("Level_\($0)", x: -1, y: -1, 4, 4, layers: [Self.floor(4, 4)]) }
        let project = try await read(MapSample.ldtk(levels, layout: layout)).project
        for index in 0..<2 { #expect(project.objects[index + 1].origin - project.objects[index].origin == way) }
        #expect(project.objects[1].origin == .zero)
    }

    /// The upper floor of a house lies above the lower one. Levels beside each other stay on the ground.
    @Test func floorsLieAboveEachOther() async throws {
        func heights(_ x: Int) async throws -> [Float] {
            try await read(MapSample.ldtk([MapSample.level("Down", 4, 4, layers: [Self.floor(4, 4)]), MapSample.level("Up", x: x, 4, 4, depth: 1, layers: [Self.floor(4, 4)])])).project.objects.map(\.origin.y)
        }
        #expect(try await heights(0) == [0, 4])
        #expect(try await heights(64) == [0, 0])
    }

    @Test func worldsGoIntoFolders() async throws {
        func world(_ name: String, _ count: Int) -> JSON { ["identifier": name, "worldLayout": "GridVania", "levels": (0..<count).map { MapSample.level("\(name)_\($0)", x: 1000 + $0 * 64, 4, 4, layers: [Self.floor(4, 4)]) }] }
        let project = try await read(MapSample.ldtk([], more: ["worlds": [world("Land", 2), world("Sea", 1), world("Empty", 0)]])).project
        try Importing.expectUsable(project)
        #expect(project.folders.map(\.name) == ["Land", "Sea"] && project.objects.map { project.folder($0.folder)?.name } == ["Land", "Land", "Sea"])
        let boxes = project.objects.map { $0.bounds! }
        #expect(boxes[1].min.x == boxes[0].max.x && boxes[2].min.x == boxes[1].max.x + 4)
    }

    @Test func levelsCanBeInFilesOfTheirOwn() async throws {
        let levels = ["Village", "Cave"].enumerated().map { MapSample.level($1, x: $0 * 64, 4, 4, layers: nil) }, world = MapSample.ldtk(levels, more: ["externalLevels": true])
        func file(_ index: Int) -> Data { MapSample.data(levels[index].merging(["layerInstances": [Self.floor(4, 4, tile: index)]]) { $1 }) }
        var files = TiledTests.pictures.merging(["World/Village.ldtkl": file(0), "World/Cave.ldtkl": file(1), "Other/Cave.ldtkl": file(0)]) { $1 }
        let model = try await read(world, with: files)
        #expect(model.project.objects.map(\.name) == ["Village", "Cave"] && model.missing.isEmpty)
        expectTile(model.project, SIMD2(-4, -2), 0)
        expectTile(model.project, SIMD2(0, -2), 1)
        files["World/Cave.ldtkl"] = nil
        files["Other/Cave.ldtkl"] = nil
        let part = try await read(world, with: files)
        #expect(part.missing == ["Cave.ldtkl"] && part.note?.contains("Cave.ldtkl") == true && part.project.objects.count == 1)
        #expect(await problem(world) == .missing("Village.ldtkl"))
        #expect(await problem(MapSample.ldtk([MapSample.level("Village", 4, 4, layers: [Self.floor(4, 4)])]), with: [:]) == .missing("tiles.png"))
    }

    // MARK: Layers

    /// The list begins with the topmost layer there.
    @Test func layersComeFromTheBottomUp() async throws {
        var hidden = Self.floor(2, 2, named: "Shade", tile: 2)
        (hidden["visible"], hidden["__opacity"]) = (false, 0.5)
        var moved = Self.floor(1, 1, named: "Roof", tile: 3)
        (moved["__pxTotalOffsetX"], moved["__pxTotalOffsetY"]) = (16, 16)
        // Rules lay their tiles in the order in which they are drawn.
        let rules = MapSample.ldtkLayer("Walls", "AutoLayer", 2, 2, ["autoLayerTiles": [MapSample.tile(1, 0, 0), MapSample.tile(4, 16, 0)]])
        let project = try await read(MapSample.ldtk([MapSample.level("A", 2, 2, layers: [moved, hidden, rules, Self.floor(2, 2)])])).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Collision", "Ground", "Walls", "Shade", "Roof"] && project.layers.map(\.isVisible) == [true, true, true, false, true])
        expectTile(project, SIMD2(-1, -1), 1)
        expectTile(project, SIMD2(-1, 0), 0)
        // The offset of a layer is not part of the places of its tiles, and what lies beyond the level is cut off.
        expectTile(project, SIMD2(0, 0), 3)
        #expect(project.sheets.map(\.name) == ["Quarters", "Quarters 50%"])
    }

    @Test func tilesInTheSameCellGetLayersOfTheirOwn() async throws {
        let clear = ImportSample.picture(64, 32) { x, y in x < 16 && y < 16 && x < 8 ? .clear : MapSample.color(ofTile: y / 16 * 4 + x / 16, x: x % 16, y: y % 16) }
        let piles = [MapSample.tile(1, 0, 0), MapSample.tile(0, 0, 0), MapSample.tile(2, 16, 0), MapSample.tile(3, 16, 0), MapSample.tile(0, 32, 0), MapSample.tile(0, 32, 0, flip: 1), MapSample.tile(5, 32, 0, flip: 2)]
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [MapSample.ldtkLayer("Piles", "Tiles", 4, 1, ["gridTiles": piles])])]), with: ["tiles.png": clear.pngData]).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Piles", "Piles 2"])
        // Half of the upper one lets the lower one through. Whatever is hidden completely is gone.
        #expect(MapSample.seen(project, at: SIMD2(-1.75, 0.25)) == color(ofTile: 1, SIMD2(4, 4)) && MapSample.seen(project, at: SIMD2(-1.25, 0.25)) == color(ofTile: 0, SIMD2(12, 4)))
        expectTile(project, SIMD2(-1, 0), 3)
        expectTile(project, SIMD2(0, 0), 5, flip: 2)
        #expect(project.layers.map(\.mesh.faces.count) == [3, 1])
    }

    /// Grids of eight pixels are common, with tiles of sixteen on them. They lie flat there, and do not stand like the trees of other maps.
    @Test func tilesMayBeLargerOrSmallerThanTheirCells() async throws {
        let large = MapSample.ldtkLayer("Large", "Tiles", 8, 4, grid: 8, ["layerDefUid": 5, "gridTiles": [MapSample.tile(1, 0, 0), MapSample.tile(2, 24, 8, flip: 1), MapSample.tile(3, 56, 0)]])
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 2, layers: [large, Self.floor(4, 2)])])).project
        try Importing.expectUsable(project)
        #expect(project.pixelsPerUnit == 16 && project.layers.map(\.name) == ["Ground", "Large"] && project.layers.map { $0.level!.cell } == [16, 8])
        // Two of the four columns of the last one are beyond the end of the level.
        #expect(project.layers[1].mesh.faces.count == 10 && project.layers[1].mesh.faces.indices.allSatisfy { project.layers[1].mesh.normal(of: $0) == .up })
        for spot in MapSample.spots {
            let at = SIMD2(Float(spot.x), Float(spot.y)) / 16
            #expect(MapSample.seen(project, at: SIMD2(-2, -1) + at) == color(ofTile: 1, spot) && MapSample.seen(project, at: SIMD2(-0.5, -0.5) + at) == color(ofTile: 2, spot, flip: 1))
        }
        #expect(MapSample.seen(project, at: SIMD2(1.75, -0.75)) == color(ofTile: 3, SIMD2(4, 4)) && MapSample.seen(project, at: SIMD2(1.25, -0.75)) == color(ofTile: 0, SIMD2(4, 4)))
        // Layers with cells of their own lie between the others, never in the same plane.
        #expect(project.layers[0].mesh.bounds!.max.y < project.layers[1].mesh.bounds!.min.y && project.layers[1].mesh.bounds!.max.y < 0.02)
        // Tall tiles hold on to the cell with their lower middle, if their layer says so.
        let small = MapSample.ldtkLayer("Small", "Tiles", 2, 1, grid: 32, ["layerDefUid": 5, "gridTiles": [MapSample.tile(1, 0, 0), MapSample.tile(1, 32, 0)]])
        let held = try await read(MapSample.ldtk([MapSample.level("A", 4, 2, layers: [small])], MapSample.definitions(layers: [["uid": 5, "tilePivotX": 0.5, "tilePivotY": 1]]))).project
        #expect(held.layers[0].level!.cell == 16 && held.layers[0].mesh.faces.count == 2)
        #expect(MapSample.places(held.layers[0].level!) { $0.floor != 0 } == [SIMD2(-1, 0), SIMD2(1, 0)])
    }

    /// Rules may move a tile by some pixels, such as a shadow beside a wall. It stays exactly there, above what came before it and below what comes later.
    @Test func tilesBetweenTheCellsStayThere() async throws {
        // The left half of every second tile lets others through.
        func isClear(_ number: Int, _ x: Int) -> Bool { number % 2 == 1 && x < 8 }
        let picture = ImportSample.picture(64, 32) { x, y in isClear(y / 16 * 4 + x / 16, x % 16) ? .clear : MapSample.color(ofTile: y / 16 * 4 + x / 16, x: x % 16, y: y % 16) }
        let rules = [MapSample.tile(1, 0, 0), MapSample.tile(2, 21, 0), MapSample.tile(3, 32, 0), MapSample.tile(4, 24, 5), MapSample.tile(5, 0, 16), MapSample.tile(6, 48, 16, flip: 1), MapSample.tile(7, 32, 16), MapSample.tile(2, 55, -3, flip: 2)]
        let layers = [MapSample.ldtkLayer("Walls", "AutoLayer", 4, 2, ["autoLayerTiles": rules]), Self.floor(4, 2)]
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 2, layers: layers)]), with: ["tiles.png": picture.pngData]).project
        try Importing.expectUsable(project)
        // One more layer is enough for all of them and for what lies on them. It belongs to no grid.
        #expect(project.layers.map(\.name) == ["Collision", "Ground", "Walls", "Walls 2"] && project.layers.map { $0.level != nil } == [false, true, true, false])
        func at(_ x: Int, _ y: Int) -> RGBA? { MapSample.seen(project, at: SIMD2((Float(x) + 0.5) / 16 - 2, (Float(y) + 0.5) / 16 - 1)) }
        for y in 0..<32 {
            for x in 0..<64 {
                // Drawn one after the other, like in LDtk.
                var expected = MapSample.color(ofTile: 0, x: x % 16, y: y % 16)
                for rule in rules {
                    let place = rule["px"] as! [Int], spot = SIMD2(x - place[0], y - place[1])
                    let number = rule["t"] as! Int, flip = rule["f"] as! Int
                    if (0..<16).contains(spot.x), (0..<16).contains(spot.y), !isClear(number, flip & 1 == 0 ? spot.x : 15 - spot.x) { expected = color(ofTile: number, spot, flip: flip) }
                }
                try #require(at(x, y) == expected, "\(x) \(y)")
            }
        }
        // A level ends at its edge, and whatever comes later in the list lies higher.
        let boxes = project.layers.dropFirst().map { $0.mesh.bounds! }
        #expect(boxes[2].min.z == -1 && boxes[2].max.x == 2 && boxes[0].max.y < boxes[1].min.y && boxes[1].max.y < boxes[2].min.y && boxes[2].max.y < 0.03)
    }

    /// Flowers and grass often have a place that is chosen by chance.
    @Test func tilesAtRandomPlacesNeedOneLayer() async throws {
        let rules = (0..<200).map { MapSample.tile($0 % 8, $0 % 20 * 16 + ($0 * 7) % 16 - 8, $0 / 20 * 16 + ($0 * 5) % 16 - 8) }
        let layers = [MapSample.ldtkLayer("Flowers", "AutoLayer", 20, 10, ["autoLayerTiles": rules])]
        let project = try await read(MapSample.ldtk([MapSample.level("A", 20, 10, layers: layers)])).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Flowers", "Flowers 2"] && project.layers.map { $0.level != nil } == [true, false])
        #expect(project.layers[1].mesh.faces.count >= 180)
        // Thousands on the same spot are no map.
        let pile = (0..<20_000).map { MapSample.tile($0 % 8, 3, 3) } + [MapSample.tile(0, 0, 0)]
        let start = ContinuousClock.now
        _ = try? await read(MapSample.ldtk([MapSample.level("A", 2, 2, layers: [MapSample.ldtkLayer("Pile", "AutoLayer", 2, 2, ["autoLayerTiles": pile])])]))
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// A whole layer between the cells is still a level.
    @Test func layersCanLieBesideTheCells() async throws {
        var roof = MapSample.ldtkLayer("Roof", "Tiles", 2, 1, ["gridTiles": [MapSample.tile(3, 0, 0), MapSample.tile(2, 16, 0)]])
        (roof["__pxTotalOffsetX"], roof["__pxTotalOffsetY"]) = (5, -6)
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 2, layers: [roof, Self.floor(4, 2)])])).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Ground", "Roof"] && project.layers.allSatisfy { $0.level != nil })
        let box = project.layers[1].mesh.bounds!
        #expect(simd_distance(box.min, SIMD3(-2 + 5.0 / 16, box.min.y, -1 - 6.0 / 16)) < 1e-5 && simd_distance(box.max, SIMD3(5.0 / 16, box.max.y, -6.0 / 16)) < 1e-5)
        #expect(box.min.y > project.layers[0].mesh.bounds!.max.y)
        #expect(MapSample.seen(project, at: SIMD2(-1.5, -0.75)) == color(ofTile: 3, SIMD2(3, 10)))
    }

    @Test func gapsInTilesetsAreGone() async throws {
        let picture = MapSample.sheet(margin: 1, spacing: 2, gap: .black), set: JSON = [
            "uid": 1, "identifier": "Gaps", "relPath": "tiles.png", "pxWid": picture.width, "pxHei": picture.height, "tileGridSize": 16, "spacing": 2, "padding": 1, "__cWid": 4, "__cHei": 2
        ]
        let tiles = (0..<8).map { MapSample.tile($0, $0 % 4 * 16, $0 / 4 * 16) }
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 2, layers: [MapSample.ldtkLayer("Ground", "Tiles", 4, 2, ["gridTiles": tiles])])], MapSample.definitions(tilesets: [set])), with: ["tiles.png": picture.pngData]).project
        for number in 0..<8 { expectTile(project, SIMD2(number % 4 - 2, number / 4 - 1), number) }
        #expect(project.sheets[0].width == 64 && project.sheets[0].composite.pixels == MapSample.sheet().pixels)
    }

    // MARK: Numbers

    private static let values: [JSON] = [["value": 1, "identifier": "walls", "color": "#FF0000"], ["value": 2, "identifier": "ladder", "color": "#00FF00"], ["value": 3, "identifier": NSNull(), "color": "#0000FF"]]
    private static func numbers(_ name: String, _ numbers: [Int], _ more: JSON = [:]) -> JSON { MapSample.ldtkLayer(name, "IntGrid", 4, 1, tileset: nil, (["layerDefUid": 7, "intGridCsv": numbers] as JSON).merging(more) { $1 }) }
    private static let definitions = MapSample.definitions(layers: [["uid": 7, "intGridValues": values]])

    @Test func numbersHaveColorsWhenThereIsNothingElse() async throws {
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [Self.numbers("Terrain", [1, 2, 3, 9])])], Self.definitions), with: [:]).project
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Collision", "Terrain"] && project.layers[1].isVisible && project.sheets.map(\.name) == ["Terrain"])
        let colors = (0..<4).map { MapSample.seen(project, at: SIMD2(Float($0) - 1.5, 0.5)) }
        #expect(colors[0] == RGBA(r: 255, g: 0, b: 0, a: 255) && colors[1] == RGBA(r: 0, g: 255, b: 0, a: 255) && colors[2] == RGBA(r: 0, g: 0, b: 255, a: 255) && colors[3] != nil)
        // Only the one with the name of a wall is in the way.
        #expect(Self.blocked(project.objects[0]) == [SIMD2(-2, 0)])
    }

    @Test func numbersStayOutOfTheWayOfTiles() async throws {
        func read(_ name: String, _ numbers: [Int], _ more: JSON = [:]) async throws -> Project {
            try await self.read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [Self.numbers(name, numbers, more), Self.floor(4, 1)])], Self.definitions)).project
        }
        // Something other than walls may be worth a look.
        let terrain = try await read("Terrain", [1, 2, 0, 0])
        #expect(terrain.layers.map(\.name) == ["Collision", "Ground", "Terrain"] && terrain.layers.map(\.isVisible) == [true, true, false] && Self.blocked(terrain.objects[0]) == [SIMD2(-2, 0)])
        // Hidden numbers are no ground to stand on, and never keep a mark for themselves. A wall without any tile is on the ground beside them.
        let water = try await self.read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [Self.floor(2, 1), Self.numbers("Terrain", [1, 3, 1, 3])])], Self.definitions)).project
        #expect(water.layers.map(\.name) == ["Collision", "Terrain", "Ground"] && water.layers[1].level?.isSolid == false && Self.blocked(water.objects[0]) == [SIMD2(-2, 0), SIMD2(0, 0)])
        #expect(water.layers[0].mesh.bounds!.max.x == 1 && MapSample.places(water.layers[1].level!) { $0.mark != .automatic }.isEmpty)
        // A layer for collisions blocks everything but what people climb.
        let collisions = try await read("Collisions", [1, 2, 3, 0])
        #expect(Self.blocked(collisions.objects[0]) == [SIMD2(-2, 0), SIMD2(0, 0)])
        #expect(try await read("Collisions", [1, 0, 3, 0]).layers.map(\.name) == ["Collision", "Ground"])
        // With tiles from rules, the numbers only say what is where. Such a layer is what people see, whatever it is called.
        let rules = try await read("Collisions", [1, 1, 0, 0], ["__tilesetDefUid": 1, "autoLayerTiles": [MapSample.tile(1, 0, 0), MapSample.tile(1, 16, 0), MapSample.tile(6, 32, 0)]])
        #expect(rules.layers.map(\.name) == ["Collision", "Ground", "Collisions"] && Self.blocked(rules.objects[0]) == [SIMD2(-2, 0), SIMD2(-1, 0)])
        expectTile(rules, SIMD2(0, 0), 6)
    }

    /// Collisions often have a finer grid than the tiles.
    @Test func fineNumbersBlockCellsThatTheyMostlyFill() async throws {
        let fine = MapSample.ldtkLayer("Collisions", "IntGrid", 8, 2, grid: 8, tileset: nil, ["layerDefUid": 7, "intGridCsv": [3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 0, 0, 3, 3, 0, 0]])
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [fine, Self.floor(4, 1)])], Self.definitions)).project
        #expect(project.layers.map(\.name) == ["Collision", "Ground"] && Self.blocked(project.objects[0]) == [SIMD2(-2, 0), SIMD2(0, 0)])
    }

    @Test func tagsOfTilesTellWhereNobodyCanWalk() async throws {
        let set: JSON = [
            "uid": 1, "identifier": "Quarters", "relPath": "tiles.png", "pxWid": 64, "pxHei": 32, "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 4, "__cHei": 2,
            "enumTags": [["enumValueId": "Solid", "tileIds": [1]], ["enumValueId": "Grass", "tileIds": [0]]], "customData": [["tileId": 2, "data": "wall"], ["tileId": 3, "data": "flowers"]]
        ]
        let tiles = (0..<4).map { MapSample.tile($0, $0 * 16, 0) }
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 1, layers: [MapSample.ldtkLayer("Ground", "Tiles", 4, 1, ["gridTiles": tiles])])], MapSample.definitions(tilesets: [set]))).project
        #expect(Self.blocked(project.objects[0]) == [SIMD2(-1, 0), SIMD2(0, 0)])
    }

    // MARK: Entities

    private static func entity(_ name: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int, pivot: [Double] = [0.5, 1], tile: [Int]? = nil, _ more: JSON = [:]) -> JSON {
        let rect: Any = tile.map { ["tilesetUid": 2, "x": $0[0], "y": $0[1], "w": $0[2], "h": $0[3]] as JSON } ?? NSNull()
        return (["__identifier": name, "px": [x, y], "width": width, "height": height, "__pivot": pivot, "__tile": rect, "__tags": [String](), "fieldInstances": [JSON](), "defUid": 3] as JSON).merging(more) { $1 }
    }

    private func readEntities(_ entities: [JSON], mode: String = "FitInside") async throws -> Project {
        let sets: [JSON] = [
            ["uid": 1, "identifier": "Quarters", "relPath": "tiles.png", "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 4, "__cHei": 2],
            ["uid": 2, "identifier": "Things", "relPath": "tree.png", "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 2, "__cHei": 3],
            ["uid": 9, "identifier": "Icons", "relPath": NSNull(), "embedAtlas": "LdtkIcons", "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 32, "__cHei": 32]
        ]
        let layers = [MapSample.ldtkLayer("Entities", "Entities", 8, 8, tileset: nil, ["entityInstances": entities]), Self.floor(8, 8)]
        let model = try await read(MapSample.ldtk([MapSample.level("A", 8, 8, layers: layers)], MapSample.definitions(entities: [["uid": 3, "tileRenderMode": mode]], tilesets: sets)), with: TiledTests.pictures.merging(["tree.png": MapSample.tree().pngData]) { $1 })
        try Importing.expectUsable(model.project)
        #expect(model.missing.isEmpty)
        return model.project
    }

    @Test func entitiesWithATileStandAtTheirPlace() async throws {
        let project = try await readEntities([
            Self.entity("Tree", 32, 64, 32, 48, tile: [0, 0, 32, 48]), Self.entity("Large", 96, 128, 64, 96, tile: [0, 0, 32, 48]), Self.entity("Part", 0, 0, 20, 12, pivot: [0, 0], tile: [4, 32, 20, 12]),
            Self.entity("Start", 16, 16, 16, 16), Self.entity("Icon", 48, 16, 16, 16, tile: nil, ["__tile": ["tilesetUid": 9, "x": 0, "y": 0, "w": 16, "h": 16]])
        ])
        #expect(project.layers.map(\.name) == ["Ground", "Entities"] && project.sheets.map(\.name) == ["Quarters", "Things"])
        let map = try #require(project.layers[1].level), pictures = MapSample.places(map) { $0.picture != 0 }
        func picture(_ x: Int, _ y: Int) -> [Int]? { map.paint(map[SIMD2(x - 4, y - 4)].picture).map { [$0.x, $0.y, $0.width, $0.height, $0.size] } }
        #expect(pictures.count == 3 && picture(1, 3) == [0, 0, 2, 3, 16] && picture(4, 7) == [0, 0, 4, 6, 8])
        // A piece that does not fill its cells gets some room of its own below the picture, and stands in the middle of it.
        let sheet = try #require(project.sheets.last)
        #expect(sheet.width == 32 && sheet.height == 64 && picture(0, 0) == [0, 48, 2, 1, 16])
        #expect(sheet.composite[6, 52] == MapSample.tree()[4, 32] && sheet.composite[5, 63] == .clear && sheet.composite[16, 63] == MapSample.tree()[14, 43] && sheet.composite[16, 51] == .clear)
        #expect(project.layers[1].mesh.bounds!.max.y > 5.9)
    }

    @Test func entitiesTellWhereNobodyCanWalk() async throws {
        let project = try await readEntities([
            Self.entity("Wall", 32, 16, 64, 16, pivot: [0, 0]), Self.entity("Shop", 0, 64, 16, 16, pivot: [0, 0]), Self.entity("Rock", 0, 96, 16, 16, pivot: [0, 0], ["fieldInstances": [["__identifier": "isSolid", "__type": "Bool", "__value": true]]]),
            Self.entity("Block", 48, 96, 16, 16, pivot: [0, 0], ["fieldInstances": [["__identifier": "solid", "__type": "Bool", "__value": false]]]), Self.entity("Door", 80, 96, 16, 16, pivot: [0, 0], ["__tags": ["Obstacles"], "fieldInstances": [["__identifier": "blockedBy", "__type": "Array<String>", "__value": [String]()], ["__identifier": "wall", "__type": "String", "__value": NSNull()]]])
        ])
        #expect(Self.blocked(project.objects[0]) == Set([SIMD2(2, 1), SIMD2(3, 1), SIMD2(4, 1), SIMD2(5, 1), SIMD2(0, 6), SIMD2(5, 6)].map { $0 &- 4 }))
    }

    /// Rules often draw only the border of a wall, and leave out what is inside. Levels lie side by side, so none of them may block another one.
    @Test func wallsKeepToTheirLevel() async throws {
        let numbers = MapSample.ldtkLayer("Collisions", "IntGrid", 4, 4, ["layerDefUid": 7, "intGridCsv": (0..<16).map { $0 % 4 < 3 ? 1 : 0 }, "autoLayerTiles": (0..<4).map { MapSample.tile(1, 32, $0 * 16) }])
        let wall = MapSample.ldtkLayer("Things", "Entities", 4, 4, tileset: nil, ["entityInstances": [Self.entity("Wall", 48, 16, 160, 16, pivot: [0, 0]), Self.entity("Wall", -64, 32, 128, 64, pivot: [0, 0])]])
        let project = try await read(MapSample.ldtk([MapSample.level("A", 4, 4, layers: [wall, numbers]), MapSample.level("B", x: 64, 4, 4, layers: [Self.floor(4, 4)])], Self.definitions)).project
        #expect(project.objects.map { $0.layers.map(\.name) } == [["Collision", "Collisions"], ["Ground"]] && project.objects[0].layers[1].mesh.faces.count == 4)
        // Everything but the upper right cell.
        #expect(Self.blocked(project.objects[0]) == Set((0..<16).filter { $0 != 3 }.map { SIMD2($0 % 4 - 2, $0 / 4 - 2) }))
        let shapes = try #require(project.objects[0].layers[0].mesh.bounds)
        #expect(shapes.max.x == project.objects[1].bounds!.min.x && shapes.max.x - shapes.min.x == 4 && shapes.max.z - shapes.min.z == 4)
    }

    // MARK: Problems

    @Test func otherFilesSayWhyTheyCannotBeOpened() async throws {
        for text in ["", "{}", "[]", "no world", "{\"defs\": {}}"] { #expect(await problem(Data(text.utf8)) == .unreadable, "\(text)") }
        #expect(await problem(MapSample.ldtk([])) == .emptyMap)
        #expect(await problem(MapSample.ldtk([MapSample.level("A", 4, 4, layers: [])])) == .emptyMap)
    }
}

/// What holds for maps of every kind.
struct MapFileTests {
    private static let ground = (0..<64).map { UInt32($0 % 8 + 1) | MapSample.flips[$0 % 8] }

    /// One of each kind, with a bit of everything in it.
    private static let samples: [(name: String, data: Data)] = {
        let notes = "<tile id=\"0\"><animation><frame tileid=\"0\" duration=\"100\"/><frame tileid=\"1\" duration=\"250\"/></animation></tile><tile id=\"2\"><objectgroup><object x=\"0\" y=\"0\"><polygon points=\"0,0 16,0 16,16\"/></object></objectgroup></tile>"
        let set = MapSample.tileset.replacing("</tileset>", with: notes + "</tileset>") + "<tileset firstgid=\"9\" name=\"Trees\" tilewidth=\"32\" tileheight=\"48\" columns=\"1\" spacing=\"1\" margin=\"0\"><image source=\"tree.png\"/></tileset>"
        let objects = MapSample.objects("Walls", "<object x=\"16\" y=\"16\" width=\"32\" height=\"16\" rotation=\"30\"/><object gid=\"9\" x=\"32\" y=\"64\" width=\"32\" height=\"48\" rotation=\"90\"/><object x=\"3\" y=\"3\" width=\"40\" height=\"20\"><ellipse/></object>")
        func tiled(_ packing: MapSample.Packing) -> Data { MapSample.tmx(8, 8, tilesets: set, MapSample.layer("Ground", 8, 8, ground, "offsetx=\"16\" opacity=\"0.5\"", packing: packing) + "<group name=\"Things\">\(objects)</group>") }
        let chunk = "<layer name=\"Ground\" width=\"8\" height=\"8\"><data encoding=\"csv\"><chunk x=\"-8\" y=\"0\" width=\"8\" height=\"8\">\(MapSample.Packing.csv.text(ground))</chunk></data></layer>"
        let level = MapSample.level("A", x: 32, y: 16, 4, 2, layers: [
            MapSample.ldtkLayer("Things", "Entities", 4, 2, tileset: nil, ["entityInstances": [["__identifier": "Wall", "px": [16, 16], "width": 32, "height": 16, "__pivot": [0.5, 1], "__tile": ["tilesetUid": 1, "x": 4, "y": 0, "w": 20, "h": 16], "defUid": 3] as MapSample.JSON]]),
            MapSample.ldtkLayer("Numbers", "IntGrid", 8, 4, grid: 8, tileset: nil, ["intGridCsv": (0..<32).map { $0 % 4 }]), MapSample.ldtkLayer("Ground", "Tiles", 4, 2, ["gridTiles": (0..<8).map { MapSample.tile($0, $0 % 4 * 16, $0 / 4 * 16, flip: $0 % 4, alpha: $0 > 4 ? 0.5 : 1) }])
        ])
        let definitions = MapSample.definitions(layers: [["uid": 7, "tilePivotX": 0.5, "intGridValues": [["value": 1, "identifier": "wall", "color": "#FF0000"]]]], entities: [["uid": 3, "tileRenderMode": "Cover"]])
        return MapSample.Packing.allCases.map { ("\($0).tmx", tiled($0)) } + [
            ("endless.tmx", MapSample.tmx(8, 8, isEndless: true, tilesets: set, chunk)), ("json.tmj", MapSample.tmj(8, 8, layers: [MapSample.jsonLayer("Ground", 8, 8, ground, packing: .csv), MapSample.jsonLayer("Walls", 8, 8, ground, packing: .zlib)])),
            ("world.ldtk", MapSample.ldtk([level, MapSample.level("B", x: 96, 4, 2, depth: 1, layers: [])], definitions))
        ]
    }()

    /// Files from the wild are cut off, have numbers that make no sense, or lead around in circles.
    @Test func damagedMapsNeverStopTheApp() async throws {
        let words = ["-1", "0", "3", "1e39", "-1e300", "99999999999999999999", "4294967295", "2147483648", "-2147483649", "65535", "0.0000001", "nan", "\"", "", "16777217", "100000"].map { Data($0.utf8) }
        let files = ["tiles.png": MapSample.sheet().pngData, "tree.png": MapSample.tree().pngData]
        for (name, data) in Self.samples {
            _ = try await TiledTests.read(data, name, with: files)
            var state = UInt64(data.count), opened = 0
            func roll(_ limit: Int) -> Int {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((state >> 33) % UInt64(max(limit, 1)))
            }
            for round in 0..<120 {
                var damaged = data
                if round % 10 == 0 { damaged = damaged.prefix(roll(damaged.count)) + Data() }
                for _ in 0..<1 + round % 3 where damaged.count > 64 {
                    let start = roll(damaged.count), digit = damaged[start...].firstIndex { (48...57).contains($0) }
                    if round % 4 != 0, let digit {
                        let end = damaged[digit...].firstIndex { !(48...57).contains($0) } ?? damaged.endIndex
                        damaged.replaceSubrange(digit..<end, with: words[roll(words.count)])
                    } else {
                        damaged[start] = UInt8(roll(256))
                    }
                }
                guard let project = try? await TiledTests.read(damaged, name, with: files).project else { continue }
                opened += 1
                for layer in project.allLayers { #expect(layer.mesh.vertices.allSatisfy { $0.position.isFinite } && layer.mesh.faces.allSatisfy { project.sheet($0.sheet) != nil }) }
                #expect(throws: Never.self) { try JSONEncoder().encode(project) }
            }
            // Most damage only hits a single number, and nobody should lose a whole map because of that.
            #expect(opened > 20, "\(name) \(opened)")
        }
    }

    /// Sizes that no map has, but that nothing forbids.
    @Test func absurdSizesAreRefusedRightAway() async throws {
        let start = ContinuousClock.now, picture = MapSample.plain(.white, 2048).pngData, set: MapSample.JSON = ["uid": 1, "identifier": "Huge", "relPath": "tiles.png", "tileGridSize": 2048, "spacing": 0, "padding": 0, "__cWid": 1]
        let tiles = (0..<4).map { MapSample.tile(0, $0 * 2048, 0) }
        #expect(await TiledTests.problem(MapSample.ldtk([MapSample.level("A", 512, 128, layers: [MapSample.ldtkLayer("Ground", "Tiles", 8192, 2048, grid: 1, ["gridTiles": tiles])])], MapSample.definitions(tilesets: [set])), "World.ldtk", with: ["tiles.png": picture]) == .emptyMap)
        #expect(await TiledTests.problem(MapSample.ldtk([MapSample.level("A", 512, 128, layers: [MapSample.ldtkLayer("Ground", "Tiles", 1024, 512, grid: 8, ["gridTiles": (0..<4096).map { MapSample.tile(0, $0 % 64 * 8, $0 / 64 * 8) }])])], MapSample.definitions(tilesets: [set])), "World.ldtk", with: ["tiles.png": picture]) == .emptyMap)
        // A tiny file that asks for a lot of memory, and an entity that is larger than the world.
        let sets = (0..<40).map { "<tileset firstgid=\"\($0 + 1)\" name=\"\($0)\" tilewidth=\"8192\" tileheight=\"8192\" columns=\"1\"><image source=\"tiles.png\"/></tileset>" }.joined()
        #expect(await TiledTests.problem(MapSample.tmx(8, 5, tilesets: sets, MapSample.layer("Ground", 8, 5, Array(1...40))), with: ["tiles.png": MapSample.plain(.white, 1).pngData]) == .largeMap)
        let giant: MapSample.JSON = ["__identifier": "Giant", "px": [16, 16], "width": 16_777_216, "height": 16_777_216, "__pivot": [0, 0], "__tile": ["tilesetUid": 1, "x": 0, "y": 0, "w": 1, "h": 16_777_216], "defUid": 3]
        let layers = [MapSample.ldtkLayer("Things", "Entities", 4, 4, tileset: nil, ["entityInstances": [giant]]), MapSample.ldtkLayer("Ground", "Tiles", 4, 4, ["gridTiles": [MapSample.tile(0, 0, 0)]])]
        #expect(try await TiledTests.read(MapSample.ldtk([MapSample.level("A", 4, 4, layers: layers), MapSample.level("B", x: 1 << 40, 4, 4, layers: layers)], MapSample.definitions(entities: [["uid": 3, "tileRenderMode": "Cover"]])), "World.ldtk").project.objects.count == 2)
        let shapes = (0..<200).map { "<object x=\"-90000000\" y=\"-90000000\"><polygon points=\"0,0 200000000,0 \($0),200000000\"/></object>" }.joined()
        #expect(try await TiledTests.read(MapSample.tmx(4, 1, MapSample.layer("Ground", 4, 1, [1, 2, 3, 4]) + MapSample.objects("Walls", shapes))).project.layers.last?.name == "Ground")
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func groupsWithoutEndAreLeftOut() async throws {
        let deep = String(repeating: "<group name=\"In\">", count: 3000) + MapSample.layer("Ground", 1, 1, [1]) + String(repeating: "</group>", count: 3000)
        #expect(await TiledTests.problem(MapSample.tmx(1, 1, deep)) != nil)
        let fine = String(repeating: "<group name=\"In\">", count: 20) + MapSample.layer("Ground", 1, 1, [1]) + String(repeating: "</group>", count: 20)
        #expect(try await TiledTests.read(MapSample.tmx(1, 1, fine)).project.layers.count == 21)
    }

    // MARK: Choosing files

    @Test func foldersAndArchivesBringMapsAndAllThatBelongsToThem() async throws {
        let map = MapSample.tmx(8, 8, tilesets: "<tileset firstgid=\"1\" source=\"../sets/Ground.tsx\"/>", MapSample.layer("Ground", 8, 8, Self.ground)), set = Data("<tileset name=\"Ground\" tilewidth=\"16\" tileheight=\"16\" columns=\"4\"><image source=\"art/tiles.png\"/></tileset>".utf8)
        let world = MapSample.ldtk([MapSample.level("A", 4, 4, layers: nil)], MapSample.definitions(), layout: "Free"), level = MapSample.data(MapSample.level("A", 4, 4, layers: [MapSample.ldtkLayer("Ground", "Tiles", 4, 4, ["gridTiles": [MapSample.tile(1, 0, 0)]])]))
        let files = [
            "Game/maps/Town.tmx": map, "Game/maps/Town.tmj": Data("{}".utf8), "Game/sets/Ground.tsx": set, "Game/sets/art/tiles.png": MapSample.sheet().pngData, "Game/other/tiles.png": MapSample.plain(.black).pngData, "Game/Cave.ldtk": world, "Game/tiles.png": MapSample.sheet().pngData,
            "Game/World/A.ldtkl": level, "Game/backups/Cave_2026-02-03_10-20-30/Cave.ldtk": world, "Game/backups/Cave_2026-02-03_10-20-31_crash/Cave.ldtk": world, "Game/Readme.txt": Data()
        ]
        let (file, room) = try ZipMaker.write(files.sorted { $0.key < $1.key }.map { .init(name: $0.key, data: $0.value) }, named: "Game")
        let unpacked = try await ZipArchive.unpack(file), folder = try Importing.folder(files)
        defer { try? FileManager.default.removeItem(at: folder) }
        for place in [folder, unpacked.folder] {
            let sources = await ModelImport.sources(in: [place])
            #expect(sources.map(\.name).sorted() == ["Cave", "Town"])
            for source in sources {
                let model = try await ModelImport.read(source)
                try Importing.expectUsable(model.project)
                #expect(model.missing.isEmpty && model.project.sheets[0].composite.pixels == MapSample.sheet().pixels, "\(source.name)")
            }
        }
        withExtendedLifetime((room, unpacked.room)) {}
        // Whoever chooses only the map hears what else it needs.
        let alone = try Importing.folder(["Town.tmx": map])
        defer { try? FileManager.default.removeItem(at: alone) }
        await #expect(throws: ImportError.missing("Ground.tsx")) { try await ModelImport.read(ModelSource(file: alone.appending(path: "Town.tmx"))) }
    }

    /// The system only offers files to an app that knows their type.
    @Test func theSystemKnowsMaps() {
        #expect(["tmx", "tmj", "ldtk"].map { UTType(filenameExtension: $0)?.identifier } == ["no.hideout.tile3d.tiled-map", "no.hideout.tile3d.tiled-map-json", "no.hideout.tile3d.ldtk"])
        for name in ["tmx", "tmj", "ldtk"] { #expect(ModelDrop.types.contains(UTType(filenameExtension: name)!) && ModelImport.canImport(URL(filePath: "Map.\(name)")), "\(name)") }
        for name in ["tsx", "tsj", "tx", "tj", "ldtkl", "png"] {
            let isOffered = ModelDrop.choices.contains { UTType(filenameExtension: name)!.conforms(to: $0) }
            #expect(isOffered && !ModelImport.isModel(URL(filePath: "Map.\(name)")) && ModelImport.isUseful(["Maps", "Map.\(name)"]), "\(name)")
        }
    }

    /// The scene takes maps with all of their levels, in one step. Only Level mode can change them, so it comes along.
    @MainActor @Test(.timeLimit(.minutes(1))) func mapsGoRightIntoTheScene() async throws {
        CanvasSettings.shared.showsLevels = false
        let levels = (0..<2).map { MapSample.level("Level_\($0)", x: $0 * 64, 4, 4, layers: [MapSample.ldtkLayer("Ground", "Tiles", 4, 4, ["gridTiles": (0..<16).map { MapSample.tile(1, $0 % 4 * 16, $0 / 4 * 16) }])]) }
        let folder = TemporaryFolder(), files = ["World.ldtk": MapSample.ldtk(levels), "tiles.png": MapSample.sheet().pngData]
        for (name, data) in files { try data.write(to: folder.url.appending(path: name)) }
        let editor = Editor(document: ProjectDocument(project: .tileSet())), steps = editor.changeCount
        editor.place(files.keys.map { folder.url.appending(path: $0) }, in: folder)
        while editor.changeCount == steps { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.changeCount == steps + 1 && editor.project.objects.map(\.name) == ["Level_0", "Level_1"] && editor.project.objects.allSatisfy(\.isLevel))
        #expect(CanvasSettings.shared.showsLevels && EditorMode.offered.contains(.level) && editor.mode == .level && editor.levels.layer != nil)
        let boxes = editor.project.objects.map { $0.bounds! }
        #expect(boxes[1].min.x == boxes[0].max.x && boxes[0].min.y == 0 && editor.project.sheets.contains { $0.name == "Quarters" })
        editor.undo()
        #expect(editor.project.objects.allSatisfy { !$0.isLevel })
    }

    /// Maps go on in the app like everything that was made here.
    @MainActor @Test func mapsCanBeUsedLikeLevelsFromHere() async throws {
        let project = try await TiledTests.read(MapSample.tmx(8, 8, MapSample.layer("Ground", 8, 8, Self.ground) + MapSample.layer("Collision", 8, 8, (0..<64).map { $0 < 8 ? 5 : 0 }))).project
        let editor = Editor(document: ProjectDocument(project: project)), tiles = project.layers[1].mesh.faces.count, shapes = project.layers[0].mesh.pieces.count
        editor.inOneStep { editor.change { $0.layers[1].level![SIMD2(0, 0)].setHeight(3) } }
        #expect(editor.project.layers[1].mesh.faces.count == tiles + 12 && editor.project.layers[0].mesh.pieces.count == shapes + 1)
        editor.undo()
        #expect(editor.project.layers[1].mesh.faces.count == tiles)
        // In a project with finer pixels, everything keeps its look.
        var other = Project.starter()
        other.pixelsPerUnit = 32
        other.objects += other.adoptObjects(of: project)
        #expect(other.objects[1].bounds.map { $0.max.x - $0.min.x } == 4)
    }

    /// Large maps open without a pause.
    @Test func largeMapsAreThereRightAway() async throws {
        let side = 256, numbers = (0..<side * side).map { UInt32(($0 / side * 7 + $0 % side * 3) % 8 + 1) | MapSample.flips[$0 % 5 == 0 ? $0 % 8 : 0] }
        for packing in [MapSample.Packing.csv, .zlib] {
            let layers = (0..<5).map { MapSample.layer("Layer \($0)", side, side, numbers, packing: packing) }.joined(), data = MapSample.tmx(side, side, layers), start = ContinuousClock.now
            let project = try await TiledTests.read(data).project, time = ContinuousClock.now - start
            #expect(project.layers.count == 5 && project.layers.allSatisfy { $0.mesh.faces.count == side * side } && time < .seconds(3), "\(time)")
            print("MAP \(packing) \((time / .milliseconds(1)).formatted(.number.precision(.fractionLength(0)))) ms")
        }
    }
}
