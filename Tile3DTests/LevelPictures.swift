import Foundation
import Metal
import simd
import Testing
@testable import Tile3D

/// Levels to look at closely.
@MainActor
@Suite(.enabled(if: Look.folder != nil), .serialized)
struct LevelPictures {
    /// Sixteen tiles, drawn for these pictures: grass, path, water, planks, bricks in three rows, roof tiles, a tree and a door.
    static func tiles() -> Sheet {
        var image = PixelImage(width: 128, height: 64)
        func shade(_ color: RGBA, _ amount: Int) -> RGBA {
            func part(_ value: UInt8) -> UInt8 { UInt8(min(max(Int(value) + amount, 0), 255)) }
            return RGBA(r: part(color.r), g: part(color.g), b: part(color.b), a: color.a)
        }
        func noise(_ x: Int, _ y: Int) -> Int { Int((UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263) &* 1_274_126_177) >> 28) }
        let grass = RGBA(r: 106, g: 170, b: 80, a: 255), path = RGBA(r: 205, g: 170, b: 118, a: 255), water = RGBA(r: 74, g: 140, b: 214, a: 255), wood = RGBA(r: 170, g: 116, b: 70, a: 255)
        let stone = RGBA(r: 150, g: 146, b: 156, a: 255), roof = RGBA(r: 196, g: 84, b: 70, a: 255), dirt = RGBA(r: 138, g: 94, b: 62, a: 255)
        image.edit { out in
            for y in 0..<64 {
                for x in 0..<128 {
                    let tile = SIMD2(x / 16, y / 16), at = SIMD2(x % 16, y % 16), grain = noise(x, y)
                    var color: RGBA?
                    switch (tile.x, tile.y) {
                    case (0, 0): color = shade(grass, grain > 12 ? -18 : grain < 2 ? 14 : 0)
                    case (1, 0): color = shade(path, grain > 12 ? -14 : 0)
                    case (2, 0): color = shade(water, (at.y + at.x / 4) % 8 == 0 ? 26 : 0)
                    case (3, 0): color = shade(wood, at.y % 4 == 3 ? -30 : grain > 13 ? -10 : 0)
                    case (4, 0...2):
                        let line = at.y % 4 == 3 || (at.x + (at.y / 4 % 2) * 4) % 8 == 7
                        color = shade(stone, (line ? -34 : 0) + (tile.y == 0 && at.y < 3 ? 40 : 0) - (tile.y == 2 && at.y > 9 ? 24 : 0))
                    case (5, 0): color = shade(roof, at.y % 4 == 3 ? -32 : (at.x + at.y / 4 * 3) % 6 == 0 ? -18 : 0)
                    case (6, 0): color = at.y < 4 + noise(x, 3) % 3 ? shade(grass, -6) : shade(dirt, grain > 11 ? -16 : 0)
                    case (6, 1): color = shade(dirt, grain > 11 ? -16 : 0)
                    case (0...1, 1...2):
                        let far = hypot(Double(x) - 15.5, Double(y) - 27), trunk = abs(x - 15) < 2 && y > 34
                        if far < 11.5 { color = shade(RGBA(r: 62, g: 128, b: 66, a: 255), grain > 9 ? 22 : 0) } else if trunk { color = shade(dirt, -16) }
                    case (2, 1): if noise(x / 2, y / 2) > 12, at.y > 4 { color = RGBA(r: 240, g: 214, b: 96, a: 255) }
                    default: break
                    }
                    if let color { out[y * 128 + x] = color }
                }
            }
        }
        return Sheet(name: "Tiles", image: image, tileSize: 16)
    }

    static func paint(_ sheet: Sheet, _ x: Int, _ y: Int, _ width: Int = 1, _ height: Int = 1) -> LevelPaint {
        LevelPaint(sheet: sheet.id, x: x * 16, y: y * 16, size: 16, width: width, height: height)
    }

    /// A house with a door and windows on a hill with a ramp, stairs, water and trees.
    static func village(shades: Bool = true) -> Project {
        let sheet = tiles()
        var ground = LevelMap(), flowers = LevelMap()
        (ground.hasShades, flowers.hasShades) = (shades, shades)
        let grass = ground.number(of: paint(sheet, 0, 0)), path = ground.number(of: paint(sheet, 1, 0)), water = ground.number(of: paint(sheet, 2, 0)), planks = ground.number(of: paint(sheet, 3, 0))
        let bricks = ground.number(of: paint(sheet, 4, 0, 1, 3)), cliff = ground.number(of: paint(sheet, 6, 0, 1, 2)), roof = ground.number(of: paint(sheet, 5, 0)), tree = ground.number(of: paint(sheet, 0, 1, 2, 2))
        for z in 0..<16 { for x in 0..<20 { ground[SIMD2(x, z)].floor = z == 11 || x == 9 && z > 6 ? path : grass } }
        func raise(_ x: ClosedRange<Int>, _ z: ClosedRange<Int>, _ height: Int, _ side: UInt16, top: UInt16 = 0) {
            for z in z { for x in x { let place = SIMD2(x, z); ground[place].setHeight(height); (ground[place].side, ground[place].top) = (side, top) } }
        }
        raise(0...19, 0...3, 1, cliff)
        raise(13...19, 0...6, 2, cliff)
        raise(14...17, 12...14, -1, cliff)
        for z in 12...14 { for x in 14...17 { ground[SIMD2(x, z)].floor = water } }
        for x in 3...8 { for z in 5...9 { ground[SIMD2(x, z)].floor = planks; if x == 3 || x == 8 || z == 5 || z == 9 { raise(x...x, z...z, 3, bricks, top: roof) } } }
        for place in [SIMD2(5, 9), SIMD2(6, 9)] { ground[place].open(0..<2) }
        for place in [SIMD2(8, 7), SIMD2(3, 7)] { ground[place].open(1..<2) }
        ground[SIMD2(10, 4)].slope = LevelSlope(side: .north)
        ground[SIMD2(11, 4)].slope = LevelSlope(side: .north, isStairs: true)
        for (place, part) in [(9, 0), (8, 1), (7, 2)] { ground[SIMD2(15, place)].slope = LevelSlope(side: .north, part: part, count: 3); ground[SIMD2(16, place)].slope = LevelSlope(side: .north, part: part, count: 3) }
        for place in [SIMD2(1, 1), SIMD2(15, 2), SIMD2(1, 13), SIMD2(12, 13)] { ground[place].picture = tree; ground[place].stand = .cross }
        ground[SIMD2(17, 3)].picture = tree
        let flower = flowers.number(of: paint(sheet, 2, 1))
        for place in [SIMD2(4, 2), SIMD2(5, 2), SIMD2(11, 8), SIMD2(12, 9), SIMD2(17, 1), SIMD2(2, 14)] { flowers[place].floor = flower }
        var layers = [ModelLayer(name: "Ground"), ModelLayer(name: "Flowers"), ModelLayer(name: "Collision")]
        (layers[0].level, layers[1].level, layers[2].collision) = (ground, flowers, Collision(followsLevel: true))
        var project = Project(layers: layers, sheets: [sheet], palette: Palette.standard)
        project.updateLevels(since: Project(layers: [], sheets: [], palette: []), using: LevelMesher())
        return project
    }

    @Test func village() throws {
        for (name, yaw, pitch) in [("front", Float(0.5), Float(0.7)), ("back", 3.6, 0.6), ("above", 0, 1.569), ("low", 0.25, 0.3)] {
            let project = Self.village()
            var camera = Look.camera(project, yaw: yaw, pitch: pitch, closer: 1.5)
            camera.isOrthographic = name == "above"
            var frame = Look.frame(project, camera)
            frame.isLit = name != "above"
            frame.light.castsShadows = frame.isLit
            frame.overlay.showsGrid = true
            var contour = LevelContour()
            if name == "above" { frame.overlay.still += contour.overlays(of: project.objects[0].levelStack([0, 1]), frame.colors) }
            try Look.save(Look.canvas(frame), "level-\(name)")
        }
        // On a finer grid, everything looks the same.
        var fine = Self.village()
        for layer in 0...1 { fine.objects[0].layers[layer].level = fine.objects[0].layers[layer].level!.refined(by: 2) }
        fine.updateLevels(since: Project(layers: [], sheets: [], palette: []), using: LevelMesher())
        let camera = Look.camera(Self.village(), yaw: 0.5, pitch: 0.7, closer: 1.5)
        func image(_ project: Project) throws -> PixelImage {
            var frame = Look.frame(project, camera)
            frame.edgeOpacity = 0
            return try Look.canvas(frame)
        }
        let (before, after) = (try image(Self.village()), try image(fine))
        try Look.save(after, "level-fine")
        let gaps = zip(before.pixels, after.pixels).count { first, second in abs(Int(first.r) - Int(second.r)) + abs(Int(first.g) - Int(second.g)) + abs(Int(first.b) - Int(second.b)) > 12 }
        #expect(gaps < before.pixels.count / 400, "\(gaps) of \(before.pixels.count)")
        let project = Self.village(shades: false)
        try Look.save(Look.canvas(Look.frame(project, Look.camera(project, yaw: 0.5, pitch: 0.7, closer: 1.5))), "level-plain")
        print("LEVEL \(project.layers.map { "\($0.name) \($0.mesh.faces.count) \($0.mesh.pieces.count)" })")
    }
}

/// How long a level takes to be made. Set TILE3D_SPEED to measure.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil), .serialized)
struct LevelSpeed {
    @Test func speed() throws {
        for side in [64, 128, 256] {
            var map = LevelTests.floor(SIMD2(0, 0), SIMD2(side - 1, side - 1))
            map.hasShades = true
            for z in stride(from: 4, to: side, by: 8) { for x in 0..<side where x % 9 != 4 { map[SIMD2(x, z)].setHeight(3) } }
            let mesher = LevelMesher(), layer = UUID()
            func time(_ name: String, _ body: () -> Void) {
                let start = ContinuousClock.now
                for _ in 0..<5 { body() }
                print("LEVEL \(side) \(name): \(((ContinuousClock.now - start) / .milliseconds(5)).formatted(.number.precision(.fractionLength(2)))) ms")
            }
            time("whole") { _ = LevelMesher().meshes(of: LevelStack(maps: [map]), layers: [layer]) }
            _ = mesher.meshes(of: LevelStack(maps: [map]), layers: [layer])
            var height = 0
            time("one cell") {
                height += 1
                map[SIMD2(9, 9)].setHeight(height)
                _ = mesher.meshes(of: LevelStack(maps: [map]), layers: [layer])
            }
            time("collision") { _ = LevelCollision(LevelStack(maps: [map]))?.mesh(sheet: UUID()) }
            let collision = try #require(LevelCollision(LevelStack(maps: [map])))
            print("LEVEL \(side) \(collision.boxes.count) boxes, \(collision.floorBoxes.count) floors")
            time("saving") { _ = try? JSONEncoder().encode(map) }
        }
    }

    /// Everything that happens on the main thread for one step of a stroke, for one canvas.
    @MainActor @Test func strokes() throws {
        for side in [64, 128, 256] {
            let sheet = LevelPictures.tiles()
            var ground = ModelLayer(name: "Ground")
            ground.level = LevelTests.floor(SIMD2(0, 0), SIMD2(side - 1, side - 1), sheet: sheet.id)
            for z in stride(from: 4, to: side, by: 8) { for x in 0..<side where x % 9 != 4 { ground.level![SIMD2(x, z)].setHeight(3) } }
            let editor = Editor(document: ProjectDocument(project: Project(layers: [ground], sheets: [sheet], palette: Palette.standard)))
            editor.change { $0.layers[0].level![SIMD2(1, 1)].setHeight(1) }
            editor.mode = .level
            _ = try Look.canvas(Look.frame(editor.project, Look.camera(editor.project)))
            var changes: [Double] = [], images: [Double] = [], marks: [Double] = []
            editor.beginChange()
            for step in 0..<12 {
                let start = ContinuousClock.now
                editor.levels.change { $0[SIMD2(20 + step, 20)].setHeight(2) }
                let changed = ContinuousClock.now
                let (_, commands) = try Look.encode(Look.frame(editor.project, Look.camera(editor.project)))
                images.append((ContinuousClock.now - changed) / .milliseconds(1))
                // What the map shows on top of that.
                let marked = ContinuousClock.now
                _ = editor.sceneFrame(camera: editor.levels.mapCamera, colors: Look.colors(), size: CGSize(width: 1194, height: 834), isPreview: false, isMap: true)
                marks.append((ContinuousClock.now - marked) / .milliseconds(1))
                changes.append((changed - start) / .milliseconds(1))
                commands.commit()
                commands.waitUntilCompleted()
            }
            editor.endChange()
            func middle(_ times: [Double]) -> String { times.sorted()[times.count / 2].formatted(.number.precision(.fractionLength(1))) }
            print("LEVEL \(side) one step: \(middle(changes)) ms to change, \(middle(images)) ms for an image, \(middle(marks)) ms for the marks of the map")
        }
    }
}
