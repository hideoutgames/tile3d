import Foundation
import simd
import Testing
@testable import Tile3D

/// Imported maps to look at closely.
@MainActor
@Suite(.enabled(if: Look.folder != nil), .serialized)
struct MapPictures {
    /// The tiles of the levels that are built in code, with a letter that looks different from every side.
    private static func picture() -> PixelImage {
        var image = LevelPictures.tiles().layers[0].image
        let ink = RGBA(r: 40, g: 36, b: 60, a: 255), paper = RGBA(r: 246, g: 236, b: 214, a: 255), letter = ["XXXXXXX", "X......", "X......", "XXXXX..", "X......", "X......", "X......"]
        for y in 0..<16 { for x in 0..<16 { image[112 + x, 32 + y] = paper } }
        for (y, row) in letter.enumerated() { for (x, sign) in row.enumerated() where sign == "X" { image[112 + 4 + x, 32 + 4 + y] = ink } }
        return image
    }

    /// Reads a map, and leaves its files beside the pictures, for trying them in the app.
    private static func read(_ name: String, _ files: [String: Data]) async throws -> Project {
        if let folder = Look.folder?.appending(path: "Maps/\((name as NSString).deletingPathExtension)", directoryHint: .isDirectory) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (path, data) in files { try data.write(to: folder.appending(path: path)) }
        }
        return try await TiledTests.read(#require(files[name]), name, with: files).project
    }

    private static let sets = """
        <tileset firstgid="1" name="Village" tilewidth="16" tileheight="16" columns="8" tilecount="32"><image source="tiles.png"/>
         <tile id="4" type="wall"/><tile id="12" type="wall"/><tile id="20" type="wall"/><tile id="2"><objectgroup><object x="0" y="0" width="16" height="16"/></objectgroup></tile>
        </tileset>
        <tileset firstgid="33" name="Trees" tilewidth="32" tileheight="32" columns="0" tilecount="1"><tile id="0" type="obstacle"><image source="tree.png"/></tile></tileset>
        """

    /// A house by a pond, with a fence of letters that shows every way to turn a tile.
    private static func village() async throws -> Project {
        let grass: UInt32 = 1, path: UInt32 = 2, water: UInt32 = 3, planks: UInt32 = 4, brick: UInt32 = 5, roof: UInt32 = 6, flower: UInt32 = 11, letter: UInt32 = 24
        var ground = [UInt32](repeating: grass, count: 20 * 16), house = [UInt32](repeating: 0, count: 20 * 16), flowers = house
        func at(_ x: Int, _ y: Int) -> Int { y * 20 + x }
        for y in 0..<16 { ground[at(9, y)] = path }
        for x in 0..<20 { ground[at(x, 11)] = path }
        for y in 2..<7 { for x in 13..<18 { ground[at(x, y)] = water } }
        for y in 4..<10 { for x in 3..<8 { house[at(x, y)] = y < 7 ? roof : brick + (y == 7 ? 0 : y == 8 ? 8 : 16) } }
        house[at(5, 9)] = planks
        for (index, flip) in MapSample.flips.enumerated() { house[at(11 + index, 9)] = letter | flip }
        for (x, y) in [(1, 13), (4, 14), (12, 1), (18, 12), (11, 14)] { flowers[at(x, y)] = flower }
        let trees = [(1, 3), (0, 9), (10, 5), (16, 15), (6, 15), (18, 8)].enumerated().map { "<object id=\"\($0)\" gid=\"33\" x=\"\($1.0 * 16)\" y=\"\($1.1 * 16)\" width=\"32\" height=\"32\"/>" }.joined()
        let map = MapSample.tmx(20, 16, tilesets: sets, MapSample.layer("Ground", 20, 16, ground) + "<group name=\"Village\">" + MapSample.layer("House", 20, 16, house) + MapSample.layer("Flowers", 20, 16, flowers) + "</group>" + MapSample.objects("Trees", trees))
        let image = picture(), tree = image.cropped(to: PixelRect(x: 0, y: 16, width: 32, height: 32))
        return try await read("Village.tmx", ["Village.tmx": map, "tiles.png": image.pngData, "tree.png": tree.pngData])
    }

    private func save(_ project: Project, _ name: String, yaw: Float, pitch: Float, closer: Float = 1.4, isFlat: Bool = false, showsCollision: Bool = false) throws {
        var camera = Look.camera(project.merged(), yaw: yaw, pitch: pitch, closer: closer)
        camera.isOrthographic = isFlat
        var shown = project
        if showsCollision {
            // Collisions never show in pictures, so they become plain blocks here.
            for object in shown.objects.indices { for layer in shown.objects[object].layers.indices where shown.objects[object].layers[layer].isCollision { shown.objects[object].layers[layer].collision = nil } }
        }
        var frame = Look.frame(shown, camera)
        frame.isLit = !isFlat
        frame.light.castsShadows = !isFlat
        frame.overlay.showsGrid = true
        try Look.save(Look.canvas(frame), name)
    }

    @Test func village() async throws {
        let project = try await Self.village()
        try save(project, "tiled-above", yaw: 0, pitch: 1.569, closer: 1.6, isFlat: true)
        try save(project, "tiled-front", yaw: 0.45, pitch: 0.75)
        try save(project, "tiled-collision", yaw: 0.45, pitch: 0.75, showsCollision: true)
        // What somebody does first: raise the walls and the roof.
        var raised = project
        let index = try #require(raised.layers.firstIndex { $0.name == "House" })
        raised.layers[index].level?.forEachCell { place, cell in
            guard place.x < -1 else { return }
            raised.layers[index].level?[place].setHeight(place.y < -1 ? 3 : 0)
        }
        raised.updateLevels(since: project, using: LevelMesher())
        try save(raised, "tiled-raised", yaw: 0.45, pitch: 0.75)
    }

    /// The same map drawn without the app, tile by tile, next to what the app makes of it.
    @Test func everyWayToTurnATile() async throws {
        let picture = Self.picture(), numbers = MapSample.flips.map { $0 | 24 }
        let project = try await TiledTests.read(MapSample.tmx(8, 1, tilesets: Self.sets, MapSample.layer("Letters", 8, 1, numbers)), with: ["tiles.png": picture.pngData, "tree.png": picture.pngData]).project
        var both = PixelImage(width: 8 * 16, height: 40)
        for (index, number) in numbers.enumerated() {
            for y in 0..<16 {
                for x in 0..<16 {
                    var place = SIMD2(x, y)
                    if number & 0x4000_0000 != 0 { place.y = 15 - place.y }
                    if number & 0x8000_0000 != 0 { place.x = 15 - place.x }
                    if number & 0x2000_0000 != 0 { place = SIMD2(place.y, place.x) }
                    both[index * 16 + x, y] = picture[112 + place.x, 32 + place.y]
                    let seen = MapSample.seen(project, at: SIMD2(Float(index - 4) + (Float(x) + 0.5) / 16, (Float(y) + 0.5) / 16)) ?? .clear
                    #expect(seen == both[index * 16 + x, y])
                    both[index * 16 + x, 24 + y] = seen
                }
            }
        }
        let large = ImportSample.picture(both.width * 8, both.height * 8) { both[$0 / 8, $1 / 8] }
        try Look.save(large, "tiled-turns")
    }

    @Test func world() async throws {
        let image = Self.picture(), grid = 16
        func tile(_ number: Int, _ x: Int, _ y: Int, flip: Int = 0, alpha: Double = 1) -> MapSample.JSON { MapSample.tile(number, x * grid, y * grid, flip: flip, alpha: alpha, columns: 8) }
        func ground(_ width: Int, _ height: Int, _ number: (Int, Int) -> Int) -> MapSample.JSON {
            MapSample.ldtkLayer("Ground", "Tiles", width, height, ["gridTiles": (0..<width * height).map { tile(number($0 % width, $0 / width), $0 % width, $0 / width) }])
        }
        func numbers(_ width: Int, _ height: Int, _ number: (Int, Int) -> Int) -> MapSample.JSON { MapSample.ldtkLayer("Collisions", "IntGrid", width, height, tileset: nil, ["layerDefUid": 7, "intGridCsv": (0..<width * height).map { number($0 % width, $0 / width) }]) }
        func trees(_ width: Int, _ height: Int, _ places: [(Int, Int)]) -> MapSample.JSON {
            MapSample.ldtkLayer("Entities", "Entities", width, height, tileset: nil, ["entityInstances": places.map { x, y -> MapSample.JSON in
                ["__identifier": "Tree", "px": [x * grid, y * grid], "width": 32, "height": 32, "__pivot": [0.5, 1], "__tile": ["tilesetUid": 1, "x": 0, "y": 16, "w": 32, "h": 32], "defUid": 3]
            }])
        }
        let forest = MapSample.level("Forest", 12, 10, layers: [trees(12, 10, [(2, 3), (6, 2), (10, 4), (3, 8), (9, 9)]), numbers(12, 10) { x, y in y == 0 ? 1 : 0 }, ground(12, 10) { x, y in y == 6 ? 1 : 0 }])
        let lake = MapSample.level("Lake", x: 192, y: 32, 10, 8, layers: [trees(10, 8, [(8, 7)]), numbers(10, 8) { x, y in (3..<8).contains(x) && (2..<6).contains(y) ? 1 : 0 }, ground(10, 8) { x, y in (3..<8).contains(x) && (2..<6).contains(y) ? 2 : y == 4 && x < 3 ? 1 : 0 }])
        let cave = MapSample.level("Cave", x: 0, y: 160, 8, 6, layers: [numbers(8, 6) { x, y in x == 0 || y == 0 || x == 7 || y == 5 ? 1 : x == 4 ? 2 : 3 }])
        let set: MapSample.JSON = ["uid": 1, "identifier": "Village", "relPath": "tiles.png", "pxWid": 128, "pxHei": 64, "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 8, "__cHei": 4]
        let values: [MapSample.JSON] = [["value": 1, "identifier": "walls", "color": "#5A5A72"], ["value": 2, "identifier": "ladder", "color": "#C89B5A"], ["value": 3, "identifier": "water", "color": "#3C78BE"]]
        let project = try await Self.read("World.ldtk", ["World.ldtk": MapSample.ldtk([forest, lake, cave], MapSample.definitions(layers: [["uid": 7, "intGridValues": values]], tilesets: [set])), "tiles.png": image.pngData])
        try save(project, "ldtk-above", yaw: 0, pitch: 1.569, closer: 1.3, isFlat: true)
        try save(project, "ldtk-front", yaw: -0.4, pitch: 0.7)
        try save(project, "ldtk-collision", yaw: -0.4, pitch: 0.7, showsCollision: true)
    }
}
