import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// The grid of a level, and the tiles, collisions and touches that come from it.
struct LevelTests {
    static let sheet = UUID()

    /// Floor tiles from one corner to another, and nothing else.
    static func floor(_ low: SIMD2<Int>, _ high: SIMD2<Int>, sheet: UUID = sheet) -> LevelMap {
        var map = LevelMap()
        map.hasShades = false
        let paint = map.number(of: LevelPaint(sheet: sheet, x: 16, y: 32, size: 16))
        for z in low.y...high.y { for x in low.x...high.x { map[SIMD2(x, z)].floor = paint } }
        return map
    }

    static func mesh(_ maps: LevelMap...) -> Mesh { LevelMesher().meshes(of: LevelStack(maps: maps), layers: maps.map { _ in UUID() }).last!.mesh }

    private func faces(_ mesh: Mesh, facing direction: SIMD3<Float>) -> [Int] { mesh.faces.indices.filter { dot(mesh.normal(of: $0), direction) > 0.99 } }

    @Test func cellsRememberEverything() {
        #expect(MemoryLayout<LevelCell>.stride == 16)
        var cell = LevelCell()
        #expect(cell.isEmpty && !cell.exists && cell.height == 0 && cell.runs.isEmpty)
        cell.setHeight(3)
        #expect(cell.height == 3 && cell.solid == 0b111 && cell.runs == [0..<3])
        // A door stays when the wall gets higher or lower.
        let wasClosed = cell.open(0..<2)
        #expect(wasClosed)
        #expect(cell.solid == 0b100 && cell.height == 3 && cell.runs == [2..<3])
        cell.setHeight(5)
        #expect(cell.solid == 0b11100 && cell.runs == [2..<5])
        cell.setHeight(3)
        #expect(cell.solid == 0b100)
        cell.setHeight(2)
        #expect(cell.solid == 0b11)
        cell.setHeight(-4)
        #expect(cell.height == -4 && cell.depth == 4 && cell.solid == 0)
        cell.mark = .blocked
        cell.depth = 2
        #expect(cell.mark == .blocked && cell.depth == 2)
        cell.setHeight(32)
        #expect(cell.solid == .max && cell.runs == [0..<32] && cell.depth == 0)
        for side in LevelSide.allCases {
            for (part, count) in [(0, 1), (1, 2), (3, 4)] {
                for isStairs in [false, true] {
                    let slope = LevelSlope(side: side, part: part, count: count, isStairs: isStairs)
                    cell.slope = slope
                    #expect(cell.slope == slope)
                }
            }
        }
        cell.slope = nil
        #expect(cell.slope == nil)
    }

    @Test func paintsShowWhatTheBrushShows() throws {
        var brush = TileBrush(area: PixelRect(x: 2, y: 3, width: 1, height: 1))
        for step in 0..<32 {
            if step % 4 == 0 { brush.flipHorizontally() }
            if step % 8 == 0 { brush.flipVertically() }
            brush.turn()
            let corners = brush.corners(cell: .zero, tileSize: 16), paint = try #require(LevelPaint(corners: corners, sheet: Self.sheet))
            #expect(paint.x == 32 && paint.y == 48 && paint.size == 16)
            #expect(paint.corners == corners)
        }
        // A picture of several tiles that was turned falls into the same tiles.
        let paint = LevelPaint(sheet: Self.sheet, x: 0, y: 16, size: 16, width: 3, height: 2, turn: 5)
        #expect(paint.columns == 2 && paint.rows == 3)
        for row in 0..<3 {
            for column in 0..<2 {
                let tile = paint.tile(column: column, row: row), low = SIMD2(Float(column), Float(row))
                #expect(tile.width == 1 && tile.height == 1 && tile.turn == 5)
                #expect(tile.pixel(at: SIMD2(0.25, 0.75)) == paint.pixel(at: low + SIMD2(0.25, 0.75)))
            }
        }
    }

    @Test func floorsShareTheirCorners() {
        // Goes across the borders between the pieces of the grid.
        let mesh = Self.mesh(Self.floor(SIMD2(-3, -2), SIMD2(18, 17)))
        #expect(mesh.faces.count == 22 * 20)
        #expect(mesh.vertices.count == 23 * 21)
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0) == .up })
        #expect(mesh.bounds!.min == SIMD3(-3, 0, -2) && mesh.bounds!.max == SIMD3(19, 0, 18))
        // The upper left corner of a tile is the one that is farthest away from the viewer.
        let face = mesh.faces[0], corner = (0..<4).first { mesh.position(face[$0]) == mesh.positions(of: 0).min { ($0.z, $0.x) < ($1.z, $1.x) } }!
        #expect(face.uv(at: corner) == SIMD2(16, 32))
    }

    @Test func wallsHaveNoHiddenSides() {
        var map = Self.floor(SIMD2(0, 0), SIMD2(4, 4))
        let wall = map.number(of: LevelPaint(sheet: Self.sheet, x: 0, y: 0, size: 16, width: 1, height: 3))
        for x in 1...3 {
            map[SIMD2(x, 2)].setHeight(4)
            map[SIMD2(x, 2)].side = wall
        }
        let mesh = Self.mesh(map)
        // The ground below the wall is gone, and its upper side takes its place.
        #expect(faces(mesh, facing: .up).count == 25)
        #expect(faces(mesh, facing: .forward).count == 12 && faces(mesh, facing: -.forward).count == 12)
        #expect(faces(mesh, facing: .right).count == 4 && faces(mesh, facing: -.right).count == 4)
        // Top and bottom of the picture stay where they are, and the middle repeats.
        let front = faces(mesh, facing: .forward).filter { mesh.center(of: $0).x == 1.5 }.sorted { mesh.center(of: $0).y < mesh.center(of: $1).y }
        #expect(front.map { mesh.faces[$0].uvBounds.min.y } == [32, 16, 16, 0])
    }

    @Test func doorsGoThroughWalls() {
        var map = Self.floor(SIMD2(0, 0), SIMD2(4, 2))
        for x in 0...4 { map[SIMD2(x, 1)].setHeight(3) }
        let whole = Self.mesh(map)
        map[SIMD2(2, 1)].open(0..<2)
        let mesh = Self.mesh(map)
        // Two sides less in front and behind, two more at the left and at the right of the door, the ground and the underside.
        #expect(faces(mesh, facing: .forward).count == faces(whole, facing: .forward).count - 2)
        #expect(faces(mesh, facing: .right).count == faces(whole, facing: .right).count + 2)
        #expect(faces(mesh, facing: .up).count == faces(whole, facing: .up).count + 1)
        #expect(faces(mesh, facing: -.up).count == 1)
    }

    @Test func lowGroundHasWallsAroundIt() {
        var map = Self.floor(SIMD2(0, 0), SIMD2(4, 4))
        for x in 1...2 { map[SIMD2(x, 2)].setHeight(-2) }
        let mesh = Self.mesh(map)
        #expect(mesh.bounds!.min.y == -2)
        #expect(faces(mesh, facing: .up).count == 25)
        #expect(faces(mesh, facing: .forward).count == 4 && faces(mesh, facing: -.forward).count == 4)
        #expect(faces(mesh, facing: .right).count == 2 && faces(mesh, facing: -.right).count == 2)
        // They look into the hole.
        for face in faces(mesh, facing: .right) { #expect(mesh.center(of: face).x == 1) }
        for face in faces(mesh, facing: -.right) { #expect(mesh.center(of: face).x == 3) }
    }

    @Test func rampsAndStairsLeadUp() {
        for isStairs in [false, true] {
            for side in LevelSide.allCases {
                var map = Self.floor(SIMD2(-4, -4), SIMD2(4, 4))
                map[side.way &* 2].setHeight(1)
                for part in 0..<2 { map[side.way &* part].slope = LevelSlope(side: side, part: part, count: 2, isStairs: isStairs) }
                let mesh = Self.mesh(map), places = mesh.faces.indices.flatMap { mesh.positions(of: $0) }
                #expect(mesh.bounds!.min.y == 0 && mesh.bounds!.max.y == 1)
                // Nothing is left open: seen from the side, every height that a ramp has is there.
                #expect(places.contains { $0.y == 0.5 })
                let sideways = faces(mesh, facing: side.turned(by: 1).direction)
                #expect(!sideways.isEmpty)
                let area = sideways.reduce(Float(0)) { sum, face in
                    let points = mesh.positions(of: face)
                    return sum + (2..<points.count).reduce(Float(0)) { $0 + simd_length(cross(points[$1 - 1] - points[0], points[$1] - points[0])) / 2 }
                }
                // Half of two cells, or a bit more for the stairs, and the side of the raised one.
                #expect(abs(area - (isStairs ? 1.25 : 1) - 1) < 1e-4, "\(area) \(side)")
            }
        }
    }

    @Test func layersLieOnEachOther() {
        var ground = Self.floor(SIMD2(0, 0), SIMD2(4, 0)), flowers = LevelMap()
        flowers.hasShades = false
        let flower = flowers.number(of: LevelPaint(sheet: Self.sheet, x: 0, y: 0, size: 16))
        ground[SIMD2(1, 0)].setHeight(2)
        ground[SIMD2(2, 0)].setHeight(-1)
        for x in 0..<5 { flowers[SIMD2(x, 0)].floor = flower }
        let mesh = Self.mesh(ground, flowers), heights = mesh.faces.indices.sorted { mesh.center(of: $0).x < mesh.center(of: $1).x }.map { mesh.center(of: $0).y }
        #expect(mesh.faces.count == 5)
        for (height, wanted) in zip(heights, [Float(0), 2, -1, 0, 0]) { #expect(height > wanted && height < wanted + 0.05) }
        // An upper story stays at its height, whatever is below it.
        flowers.elevation = 3
        #expect(Self.mesh(ground, flowers).bounds!.min.y > 3)
        #expect(Self.mesh(ground, flowers).bounds!.max.y < 3.05)
    }

    @Test func collisionsAreFewBoxes() throws {
        var map = Self.floor(SIMD2(0, 0), SIMD2(9, 7))
        for x in 0...9 { for z in 0...7 where x == 0 || z == 0 || x == 9 || z == 7 { map[SIMD2(x, z)].setHeight(3) } }
        var collision = try #require(LevelCollision(LevelStack(maps: [map])))
        // One floor and four walls.
        #expect(collision.floorBoxes == [.init(low: SIMD3(0, 0, 0), high: SIMD3(10, 0, 8))])
        #expect(collision.boxes.count == 4)
        map[SIMD2(4, 7)].open(0..<2)
        collision = try #require(LevelCollision(LevelStack(maps: [map])))
        // The wall with the door has two halves and a piece above it.
        #expect(collision.boxes.count == 6)
        let door = collision.boxes.filter { $0.low.x <= 4 && $0.high.x > 4 && $0.low.z <= 7 && $0.high.z > 7 }
        #expect(door.map(\.low.y) == [2])
        let mesh = collision.mesh(sheet: Self.sheet)
        #expect(mesh.pieces.count == 7)
        let isConvex = mesh.separated.allSatisfy(\.isConvex)
        #expect(isConvex)
        #expect(mesh.bounds!.min == SIMD3(0, -0.5, 0) && mesh.bounds!.max == SIMD3(10, 3, 8))
        // Everything that is solid is in exactly one box.
        #expect(collision.boxes.reduce(0) { sum, box in let size = box.high &- box.low; return sum + size.x * size.y * size.z } == 32 * 3 - 2)
        // Somebody may walk through one wall, and not into a corner.
        map[SIMD2(9, 3)].mark = .open
        map[SIMD2(1, 1)].mark = .blocked
        collision = try #require(LevelCollision(LevelStack(maps: [map])))
        #expect(collision.boxes.contains { $0.low.x <= 1 && $0.high.x > 1 && $0.low.z <= 1 && $0.high.z > 1 })
        #expect(!collision.boxes.contains { $0.low.x <= 9 && $0.high.x > 9 && $0.low.z <= 3 && $0.high.z > 3 })
        map.isSolid = false
        #expect(LevelCollision(LevelStack(maps: [map])) == nil)
    }

    @Test func longRampsAreOneWedge() throws {
        for side in LevelSide.allCases {
            var map = Self.floor(SIMD2(-8, -8), SIMD2(8, 8))
            let across = side.turned(by: 1).way
            for lane in 0..<3 {
                for cell in 0..<4 {
                    let place = side.way &* cell &+ across &* lane
                    map[place].setHeight(cell / 2)
                    map[place].slope = LevelSlope(side: side, part: cell % 2, count: 2, isStairs: lane == 1)
                }
            }
            let collision = try #require(LevelCollision(LevelStack(maps: [map]))), wedge = try #require(collision.wedges.first)
            #expect(collision.wedges.count == 1)
            #expect(wedge.start == 0 && wedge.end == 2 && wedge.level == 0)
            let size = wedge.high &- wedge.low
            #expect(size.x * size.y == 12)
            // Nothing has to be below it as well.
            #expect(collision.boxes.isEmpty && collision.floorBoxes.count == 1)
            let isConvex = collision.mesh(sheet: Self.sheet).separated.allSatisfy(\.isConvex)
            #expect(isConvex)
        }
    }

    @Test func nobodyFallsOutOfAPit() throws {
        var map = Self.floor(SIMD2(0, 0), SIMD2(4, 4))
        map[SIMD2(2, 2)].setHeight(-3)
        let collision = try #require(LevelCollision(LevelStack(maps: [map])))
        for side in LevelSide.allCases {
            let place = SIMD2(2, 2) &+ side.way
            #expect(collision.boxes.contains { $0.low.x <= place.x && $0.high.x > place.x && $0.low.z <= place.y && $0.high.z > place.y && $0.low.y == -3 && $0.high.y == 0 })
        }
        #expect(collision.floorBoxes.contains { $0.low == SIMD3(2, -3, 2) })
    }

    /// A wide picture may end inside the next piece of the grid, right where another one begins.
    @Test func picturesShareTheirCorners() {
        var map = LevelMap(cell: 16, density: 16)
        let tree = map.number(of: LevelPaint(sheet: Self.sheet, x: 0, y: 0, size: 16, width: 2, height: 3))
        for x in [15, 17, 19] { (map[SIMD2(x, 3)].picture, map[SIMD2(x, 3)].stand) = (tree, .front) }
        let mesh = LevelMesher().meshes(of: LevelStack(maps: [map]), layers: [UUID()])[0].mesh
        #expect(mesh.faces.count == 3 && mesh.vertices.count == 8 && Set(mesh.vertices.map(\.position)).count == 8)
    }

    /// From above, a tree is as thin as paper. Maps show it lying on its back.
    @Test func mapsShowWhatStandsUp() throws {
        var map = Self.floor(SIMD2(0, 0), SIMD2(5, 5)), pictures = LevelFlatPictures()
        let tree = map.number(of: LevelPaint(sheet: Self.sheet, x: 0, y: 0, size: 16, width: 2, height: 3))
        map[SIMD2(1, 4)].picture = tree
        map[SIMD2(1, 4)].setHeight(2)
        map[SIMD2(2, 5)].picture = tree
        var layer = ModelLayer(name: "Ground")
        layer.level = map
        var project = Project(layers: [layer], sheets: [], palette: [])
        pictures.add(to: &project)
        let mesh = try #require(project.layers.last?.mesh)
        #expect(project.layers.count == 2 && mesh.faces.count == 2)
        let first = mesh.positions(of: 0), second = mesh.positions(of: 1)
        #expect(first[0].x == 1 && first[0].z == 5 && first[2].x == 3 && first[2].z == 2)
        // The one in front covers the other one, and both are above every wall.
        #expect(second[0].y > first[0].y && first[0].y > 2 && mesh.normal(of: 0) == .up)
        #expect(mesh.faces[0].uv(at: 3) == .zero && mesh.faces[0].uv(at: 1) == SIMD2(32, 48))
        // Nothing is made again as long as nothing has changed.
        var again = Project(layers: [layer], sheets: [], palette: [])
        pictures.add(to: &again)
        #expect(again.layers.last?.id == project.layers.last?.id && again.layers.last?.mesh.revision == mesh.revision)
    }

    @Test func fingersFindWhatTheySee() throws {
        var map = Self.floor(SIMD2(0, 0), SIMD2(6, 6))
        for x in 0...6 { map[SIMD2(x, 3)].setHeight(3) }
        map[SIMD2(2, 3)].open(0..<2)
        map[SIMD2(5, 5)].slope = LevelSlope(side: .north)
        map[SIMD2(5, 4)].setHeight(1)
        let stack = LevelStack(maps: [map])
        func hit(_ from: SIMD3<Float>, _ to: SIMD3<Float>) -> LevelHit? { stack.hit(Ray(origin: from, direction: simd_normalize(to - from))) }
        // From above.
        #expect(hit(SIMD3(1.5, 20, 1.5), SIMD3(1.5, 0, 1.5))?.cell == SIMD2(1, 1))
        #expect(hit(SIMD3(1.5, 20, 1.5), SIMD3(1.5, 0, 1.5))?.part == .ground)
        #expect(hit(SIMD3(4.5, 20, 3.5), SIMD3(4.5, 0, 3.5))?.part == .top)
        // Onto the wall, through the door and above it.
        let wall = try #require(hit(SIMD3(1.5, 1.5, 12), SIMD3(1.5, 1.5, 0)))
        #expect(wall.cell == SIMD2(1, 3) && wall.part == .side(.south, 1) && wall.front == SIMD2(1, 4))
        #expect(abs(wall.point.z - 4) < 1e-3)
        #expect(hit(SIMD3(2.5, 0.8, 12), SIMD3(2.5, 0.4, 0))?.part == .ground)
        #expect(hit(SIMD3(2.5, 2.5, 12), SIMD3(2.5, 2.5, 0))?.part == .side(.south, 2))
        #expect(hit(SIMD3(2.5, 0.2, 3.5), SIMD3(2.5, 3, 3.6))?.part == .under)
        // The ramp, half way up.
        let ramp = try #require(hit(SIMD3(5.5, 20, 5.5), SIMD3(5.5, 0, 5.5)))
        #expect(ramp.cell == SIMD2(5, 5) && abs(ramp.point.y - 0.5) < 1e-3)
        // Beside the level there is still the grid.
        let empty = try #require(hit(SIMD3(-3.5, 20, 20), SIMD3(-3.5, 0, 9.5)))
        #expect(empty.cell == SIMD2(-4, 9) && empty.layer == nil)
        // What a finger meets is always a tile that is there.
        let mesh = Self.mesh(map)
        for step in 0..<400 {
            let angle = Float(step) * 0.7, from = SIMD3(3.5 + cos(angle) * 14, 3 + Float(step % 17), 3.5 + sin(angle) * 14), to = SIMD3(Float(step % 7) + 0.3, Float(step % 3) + 0.2, Float(step % 5) + 0.6)
            let ray = Ray(origin: from, direction: simd_normalize(to - from)), found = stack.hit(ray), known = mesh.hit(ray)
            guard let known else { continue }
            #expect(abs((found?.distance ?? 0) - known.distance) < 0.02, "\(step)")
        }
    }

    @Test func levelsAreSaved() throws {
        var map = Self.floor(SIMD2(-20, -20), SIMD2(20, 3))
        map.elevation = 2
        map.step = 8
        map.placement = .init(simd_float4x4(translation: SIMD3(1, 2, 3)))
        let wall = map.number(of: LevelPaint(sheet: UUID(), x: 0, y: 0, size: 16, width: 1, height: 3)), door = map.number(of: LevelPaint(sheet: Self.sheet, x: 64, y: 0, size: 16))
        _ = map.number(of: LevelPaint(sheet: UUID(), x: 0, y: 0, size: 16))
        map[SIMD2(3, 3)].setHeight(4)
        map[SIMD2(3, 3)].side = wall
        map[SIMD2(3, 3), .south, 1] = door
        let copy = try JSONDecoder().decode(LevelMap.self, from: JSONEncoder().encode(map))
        #expect(Self.mesh(copy).faces == Self.mesh(map).faces)
        #expect(Self.mesh(copy).vertices == Self.mesh(map).vertices)
        #expect(copy.elevation == 2 && copy.step == 8 && copy[SIMD2(3, 3), .south, 1] != 0)
        // Paints that nothing shows any more are left out.
        #expect(copy.paints.count == 3 && map.paints.count == 4)
    }
}
