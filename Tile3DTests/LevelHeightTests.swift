import Foundation
import simd
import Testing
@testable import Tile3D

/// Cells between whole steps, and ground that slopes up.
struct LevelHeightTests {
    private static let half = LevelCell.parts / 2

    private static func ground(_ side: Int = 9) -> (map: LevelMap, wall: UInt16) {
        var map = LevelTests.floor(.zero, SIMD2(side - 1, side - 1))
        let wall = map.number(of: LevelPaint(sheet: LevelTests.sheet, x: 0, y: 0, size: 16, width: 1, height: 2))
        return (map, wall)
    }

    private static func lean(_ map: inout LevelMap, _ places: [SIMD2<Int>], _ goal: LevelMap.Lean) { map.lean(places, to: goal, side: 0) { _ in .init() } }

    /// Everything that a cell can be, side by side.
    private static func random(_ random: inout SeededGenerator, side: Int = 9, withStairs: Bool = false, withHoles: Bool = false) -> LevelMap {
        var (map, wall) = ground(side)
        func number(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &random) }
        for _ in 0..<number(4...22) {
            let place = SIMD2(number(0...side - 1), number(0...side - 1)), corner = SIMD2(number(0...side - 3), number(0...side - 3))
            // Tools that raise something to a height do not care how high it was before.
            func level() { (map[place].rise, map[place].lift, map[place].slope) = (.zero, 0, nil) }
            let area = (0..<number(1...3)).flatMap { z in (0..<number(1...3)).map { corner &+ SIMD2($0, z) } }
            switch number(0...8) {
            case 0:
                level()
                map[place].setPeak(number(-4...7) * 480)
            case 1:
                level()
                map[place].setPeak(number(3...9) * 240)
                map[place].open(number(0...1)..<2)
            case 2:
                level()
                map[place].setHeight(number(-2...4))
            case 3, 4: lean(&map, [place], .higher(number(-4...6) * 240))
            case 5: lean(&map, area, .level(number(-2...6) * 480))
            case 6: lean(&map, area, .higher(number(-2...6) * 480))
            case 7 where number(0...2) == 0 && map[place].exists:
                map[place].raise(by: number(1...6) * 480)
            case 7: map[place].slope = LevelSlope(side: LevelSide(rawValue: number(0...3))!, part: number(0...1), count: 2, isStairs: withStairs && number(0...1) == 0)
            default: if withHoles { map[place] = LevelCell() }
            }
            if map[place].exists { map[place].side = wall }
        }
        return map
    }

    private static func mesh(_ stack: LevelStack) -> Mesh {
        var result = Mesh()
        for made in LevelMesher().meshes(of: stack, layers: stack.maps.map { _ in UUID() }) { result.append(made.mesh) }
        return result
    }

    /// What to look at when something does not fit.
    private static func around(_ point: SIMD3<Float>, _ map: LevelMap) -> String {
        let middle = SIMD2(Int(point.x.rounded(.down)), Int(point.z.rounded(.down)))
        return "at \(point)" + (-1...1).map { z in
            "\n" + (-1...1).map { x in
                let cell = map[middle &+ SIMD2(x, z)]
                let slope = cell.slope.map { " \($0.side) \($0.part)/\($0.count)\($0.isStairs ? " stairs" : "")" } ?? ""
                return "[\(middle.x + x),\(middle.y + z) s\(cell.solid) d\(cell.depth) c\(cell.cut) l\(cell.lift) r\(cell.rise.x) \(cell.rise.y) \(cell.rise.z) \(cell.rise.w)\(slope)]"
            }.joined(separator: " ")
        }.joined()
    }

    // MARK: Cells

    @Test func heightsDoNotHaveToBeWhole() throws {
        #expect(MemoryLayout<LevelCell>.size == 32)
        var cell = LevelCell()
        for parts in stride(from: -15 * LevelCell.parts, through: 32 * LevelCell.parts, by: 97) {
            cell.setPeak(parts)
            #expect(cell.peak == parts && cell.level == Float(parts) / Float(LevelCell.parts))
            #expect(parts > 0 ? cell.height == (parts + LevelCell.parts - 1) / LevelCell.parts : cell.solid == 0)
        }
        cell.setPeak(Self.half)
        #expect(cell.solid == 1 && cell.cut == 480 && !cell.isWhole)
        cell.setHeight(2)
        #expect(cell.solid == 0b11 && cell.cut == 0 && cell.isWhole)
        cell.setPeak(-3 * Self.half)
        #expect(cell.depth == 1 && cell.height == -1 && cell.level == -1.5)
        // A door stays when the wall gets lower.
        cell.setHeight(4)
        cell.open(0..<2)
        cell.setPeak(5 * Self.half)
        #expect(cell.runs == [2..<3] && cell.level == 2.5)
    }

    @Test func olderFilesStillOpen() throws {
        var (map, wall) = Self.ground(40)
        let plain = try JSONEncoder().encode(map)
        #expect(!String(decoding: plain, as: UTF8.self).contains("\"more\""))
        map[SIMD2(3, 3)].setPeak(Self.half)
        map[SIMD2(3, 3)].side = wall
        Self.lean(&map, [SIMD2(33, 20)], .level(700))
        map[SIMD2(1, 1)].slope = LevelSlope(side: .east, part: 9, count: 16, isStairs: true)
        map[SIMD2(1, 2)].foot = 4
        let file = try JSONEncoder().encode(map), copy = try JSONDecoder().decode(LevelMap.self, from: file)
        #expect(copy[SIMD2(3, 3)].level == 0.5 && copy[SIMD2(33, 20)].rise == SIMD4(repeating: 700) && copy[SIMD2(1, 1)].slope?.count == 16 && copy[SIMD2(1, 1)].slope?.part == 9 && copy[SIMD2(1, 2)].foot == 4)
        #expect(LevelTests.mesh(copy).vertices == LevelTests.mesh(map).vertices)
        // Only pieces with something new in them have more to save.
        #expect(String(decoding: file, as: UTF8.self).components(separatedBy: "\"more\"").count == 3)
        #expect(try JSONDecoder().decode(LevelMap.self, from: plain).chunks.count == 9)
    }

    // MARK: Tiles

    @Test func lowWallsShowTheirUpperEdge() {
        var (map, wall) = Self.ground(3)
        map[SIMD2(1, 1)].setPeak(3 * Self.half)
        map[SIMD2(1, 1)].side = wall
        var mesh = LevelTests.mesh(map)
        #expect(mesh.bounds!.max.y == 1.5)
        let front = mesh.faces.indices.filter { mesh.normal(of: $0) == .forward }.sorted { mesh.center(of: $0).y > mesh.center(of: $1).y }
        // A whole row, and then half of the last one.
        #expect(front.map { mesh.positions(of: $0).map(\.y).min()! } == [0.5, 0] && front.map { mesh.positions(of: $0).map(\.y).max()! } == [1.5, 0.5])
        #expect(front.map { mesh.faces[$0].uvBounds.min.y } == [0, 16] && front.map { mesh.faces[$0].uvBounds.max.y } == [16, 24])
        // Only what is above the other one can be seen between two walls.
        map[SIMD2(2, 1)].setPeak(Self.half)
        mesh = LevelTests.mesh(map)
        let right = mesh.faces.indices.filter { mesh.normal(of: $0) == .right && mesh.center(of: $0).x == 2 }
        #expect(right.count == 1 && mesh.positions(of: right[0]).map(\.y).min() == 0.5)
        #expect(!mesh.faces.indices.contains { mesh.normal(of: $0) == -.right && mesh.center(of: $0).x == 2 })
    }

    @Test func theGroundStaysInOnePiece() {
        var (map, _) = Self.ground(5)
        Self.lean(&map, [SIMD2(2, 2)], .level(LevelCell.parts))
        let mesh = LevelTests.mesh(map)
        // Four corners were folded, and nothing has a wall.
        #expect(mesh.faces.count == 25 + 4 && mesh.vertices.count == 36)
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).y > 0.5 })
        #expect(mesh.vertices.filter { $0.position.y == 1 }.count == 4 && mesh.vertices.filter { $0.position.y == 0 }.count == 32)
        #expect(map[SIMD2(1, 2)].rise == SIMD4(0, 960, 960, 0) && map[SIMD2(2, 1)].rise == SIMD4(960, 960, 0, 0) && map[SIMD2(1, 1)].rise == SIMD4(0, 960, 0, 0))
        var sides: [Edge: Int] = [:]
        for face in mesh.faces { for edge in face.edges { sides[edge, default: 0] += 1 } }
        #expect(sides.values.count { $0 == 1 } == 20 && !sides.values.contains { $0 > 2 })
        // Going back leaves nothing behind.
        Self.lean(&map, [SIMD2(2, 2)], .level(0))
        #expect(map.chunks.values.allSatisfy { $0.cells.allSatisfy(\.isWhole) })
    }

    @Test func wallsStayWhereTheGroundRises() {
        var (map, wall) = Self.ground(5)
        map[SIMD2(3, 2)].setHeight(3)
        map[SIMD2(3, 2)].side = wall
        map[SIMD2(2, 1)].setHeight(-1)
        Self.lean(&map, [SIMD2(2, 2)], .level(LevelCell.parts))
        #expect(map[SIMD2(3, 2)].rise == .zero && map[SIMD2(2, 1)].rise == .zero && map[SIMD2(1, 2)].rise != .zero)
        let mesh = LevelTests.mesh(map)
        // The wall between the raised ground and the hole behind it is two steps high now.
        let behind = mesh.faces.indices.filter { mesh.normal(of: $0) == -.forward && mesh.center(of: $0).z == 2 && mesh.center(of: $0).x == 2.5 }
        #expect(behind.count == 2 && mesh.positions(of: behind[0]).map(\.y).max() == 1 && mesh.positions(of: behind[1]).map(\.y).min() == -1)
    }

    @Test func wallsKeepStandingWhereTheyAre() {
        var (map, wall) = Self.ground(5)
        for x in 1...3 { map[SIMD2(x, 2)].setHeight(3); map[SIMD2(x, 2)].side = wall }
        map[SIMD2(2, 2)].open(0..<2)
        Self.lean(&map, [SIMD2(1, 2)], .higher(LevelCell.parts))
        // It got higher, and the one beside it slopes up to it. Its door is where it was.
        #expect(map[SIMD2(1, 2)].height == 4 && map[SIMD2(1, 2)].isWhole)
        #expect(map[SIMD2(2, 2)].rise == SIMD4(960, 0, 0, 960) && map[SIMD2(2, 2)].runs == [2..<3] && map[SIMD2(2, 2)].rows == 2 + 2)
        var mesh = LevelTests.mesh(map)
        #expect(mesh.bounds!.min.y == 0 && mesh.bounds!.max.y == 4)
        // Lower than the ground, only ground is left of it.
        Self.lean(&map, [SIMD2(1, 2), SIMD2(2, 2), SIMD2(3, 2)], .level(-Self.half))
        #expect((1...3).allSatisfy { map[SIMD2($0, 2)].solid == 0 && map[SIMD2($0, 2)].level == -0.5 })
        mesh = LevelTests.mesh(map)
        #expect(mesh.bounds!.min.y == -0.5 && mesh.bounds!.max.y == 0)
    }

    @Test func aWallCanBeginOnAHill() {
        var cell = LevelCell()
        (cell.floor, cell.rise) = (1, SIMD4(960, 1440, 1440, 960))
        cell.raise(by: 2 * LevelCell.parts)
        // It stands on the lowest corner, and keeps its slope on top.
        #expect(cell.lift == 960 && cell.height == 2 && cell.rise == SIMD4(0, 480, 480, 0) && cell.reach == 3.5)
        cell.raise(by: -2 * LevelCell.parts)
        #expect(cell.solid == 0 && cell.lift == 0 && cell.rise == SIMD4(960, 1440, 1440, 960))
    }

    @Test func aTurnTakesTheCornersAlong() {
        var (map, _) = Self.ground(3)
        map[SIMD2(1, 1)].rise = SIMD4(10, 200, 3000, 40)
        var lift = LevelLift([SIMD2(1, 1)], of: map)
        lift.turn()
        let turned = lift.level { _ in .init() }[SIMD2(1, 1)]
        // The lower left corner went to the upper left.
        #expect(turned.rise == SIMD4(200, 3000, 40, 10))
        for _ in 0..<3 { lift.turn() }
        #expect(lift.level { _ in .init() }[SIMD2(1, 1)] == map[SIMD2(1, 1)])
    }

    // MARK: Anything

    /// From above there is no way into the ground, no matter what lies next to each other.
    @Test(arguments: [1, 2]) func levelsHaveNoGaps(layers: Int) {
        var random = SeededGenerator(seed: UInt64(layers))
        for round in 0..<200 {
            var maps = [Self.random(&random, withStairs: true)]
            if layers == 2 {
                var upper = LevelTests.floor(SIMD2(2, 1), SIMD2(6, 5))
                upper[SIMD2(3, 3)].setPeak(Self.half)
                upper[SIMD2(5, 4)].setHeight(2)
                let bases = LevelStack(maps: maps + [upper]).bases(of: 1)
                upper.lean([SIMD2(4, 2)], to: .higher(Self.half), side: 0, on: bases)
                maps.append(upper)
            }
            let stack = LevelStack(maps: maps), mesh = Self.mesh(stack)
            // Nothing reaches below the ground, or below a wall that somebody has lowered.
            var lowest: Float = 0
            for x in 0..<9 { for z in 0..<9 { for layer in maps.indices { let top = stack.top(of: layer, at: SIMD2(x, z)); lowest = min(lowest, Float((top.rise &+ top.peak).min()) / Float(LevelCell.parts)) } } }
            #expect(mesh.bounds!.min.y > lowest - 0.05, "\(round) \(mesh.bounds!.min.y) \(lowest)")
            for _ in 0..<60 {
                func place(_ height: Float) -> SIMD3<Float> { SIMD3(Float.random(in: 0.01...8.99, using: &random), height, Float.random(in: 0.01...8.99, using: &random)) }
                // Straight down, everything is as high as it should be.
                let above = place(40), cell = SIMD2(Int(above.x), Int(above.z)), top = stack.top(at: cell)!, height = top.height(at: SIMD2(above.x, above.z) - SIMD2<Float>(cell))
                let down = mesh.hit(Ray(origin: above, direction: -.up))
                // Stairs do not bend, so only their edges are exact on ground that does. A low block on a ramp disappears in it.
                if maps[0][cell].slope.map({ layers == 1 && (!$0.isStairs || LevelRelief(top.rise).isFlat) }) ?? true {
                    let seen = 40 - (down?.distance ?? 0)
                    // Where two layers lean, each of them has a fold of its own, so the lower one may come through.
                    #expect(seen > height - 0.012 && (seen < height + 0.012 || layers == 2), "\(round) \(cell) \(height) \(Self.around(above, maps[0]))")
                }
                // Everything else that can be seen is a front.
                let from = place(14), to = place(-9), ray = Ray(origin: from, direction: simd_normalize(to - from)), hit = mesh.hit(ray)
                #expect(hit.map { dot(mesh.normal(of: $0.face), ray.direction) < 1e-3 } == true, "\(round) \(from) \(to) \(Self.around(hit.map { ray.point(at: $0.distance) } ?? to, maps[0]))")
            }
        }
    }

    @Test(arguments: [1, 2]) func fingersFindEverythingThatCanBeSeen(layers: Int) {
        var random = SeededGenerator(seed: UInt64(layers + 5)), sides = 0
        for round in 0..<200 {
            var maps = [Self.random(&random, withHoles: true)]
            if layers == 2 {
                var upper = LevelTests.floor(SIMD2(2, 1), SIMD2(6, 5))
                upper[SIMD2(3, 3)].setPeak(Self.half)
                maps.append(upper)
            }
            let stack = LevelStack(maps: maps), mesh = Self.mesh(stack)
            for _ in 0..<60 {
                func place(_ height: ClosedRange<Float>) -> SIMD3<Float> { SIMD3(Float.random(in: 0.01...8.99, using: &random), Float.random(in: height, using: &random), Float.random(in: 0.01...8.99, using: &random)) }
                let from = place(10...14), to = place(-3...1), ray = Ray(origin: from, direction: simd_normalize(to - from))
                guard let seen = mesh.hit(ray), dot(mesh.normal(of: seen.face), ray.direction) < 0, let hit = stack.hit(ray, grid: -20) else { continue }
                // Upper layers are drawn a tiny bit higher than they are.
                let lifted = stack.hit(Ray(origin: from - SIMD3(0, LevelMesher.lift, 0), direction: ray.direction), grid: -20)?.distance ?? 0
                #expect(min(abs(hit.distance - seen.distance), layers == 1 ? .infinity : abs(lifted - seen.distance)) < 0.02, "\(round) \(from) \(to) \(hit) \(seen.distance) \(Self.around(ray.point(at: seen.distance), maps[0]))")
                guard case .side(let side, _) = hit.part, abs(hit.distance - seen.distance) < 1e-3 else { continue }
                sides += 1
                #expect(abs(mesh.normal(of: seen.face).y) < 1e-3 && dot(mesh.normal(of: seen.face), side.direction) > 0.99 || hit.part == .top, "\(round) \(from) \(to) \(hit)")
            }
        }
        #expect(sides > 50)
    }

    @Test func collisionsFollowEverything() throws {
        var random = SeededGenerator(seed: 9)
        for round in 0..<200 {
            let map = Self.random(&random), stack = LevelStack(maps: [map]), mesh = Self.mesh(stack), collision = try #require(LevelCollision(stack)).mesh(sheet: LevelTests.sheet)
            let isConvex = collision.separated.allSatisfy(\.isConvex)
            #expect(isConvex, "\(round)")
            for _ in 0..<60 {
                func place(_ height: Float) -> SIMD3<Float> { SIMD3(Float.random(in: 0.01...8.99, using: &random), height, Float.random(in: 0.01...8.99, using: &random)) }
                let from = place(14), to = place(-9), ray = Ray(origin: from, direction: simd_normalize(to - from)), hit = mesh.hit(ray), body = collision.hit(ray), seen = hit?.distance ?? 0, solid = body?.distance ?? 0
                // Along an edge, whatever comes later may count.
                #expect(abs(seen - solid) * min(abs(hit?.directness ?? 1) * 3, abs(body?.directness ?? 1) * 3, 1) < 0.02, "\(round) \(from) \(to) \(seen) \(solid) \(Self.around(ray.point(at: max(seen, solid)), map))")
            }
        }
    }

    @Test func aHillsideIsOneSlab() throws {
        var (map, _) = Self.ground(12)
        // A plateau with slopes around it: the ground, the plateau, four sides, and four corners of two halves each.
        Self.lean(&map, (4...7).flatMap { z in (4...7).map { SIMD2($0, z) } }, .level(LevelCell.parts))
        let collision = try #require(LevelCollision(LevelStack(maps: [map])))
        #expect(collision.floorBoxes.count == 1 && collision.boxes.isEmpty && collision.pieces.count == 1 + 4 + 8)
        // Steep ground over several cells as well.
        for x in 0..<12 { for z in 0..<12 { map[SIMD2(x, z)].rise = SIMD4(Int16(x) * 480, Int16(x + 1) * 480, Int16(x + 1) * 480, Int16(x) * 480) } }
        let hill = try #require(LevelCollision(LevelStack(maps: [map])))
        #expect(hill.floorBoxes.isEmpty && hill.boxes.isEmpty && hill.pieces.count == 1)
    }

    // MARK: Smaller cells

    /// What can be seen of a mesh along a ray: how far away it is, and which place on a sheet.
    private static func seen(_ ray: Ray, _ mesh: Mesh) -> (distance: Float, pixel: SIMD2<Float>, shade: Float)? {
        guard let hit = mesh.hit(ray) else { return nil }
        let face = mesh.faces[hit.face], point = ray.point(at: hit.distance), corners = mesh.positions(of: hit.face)
        for half in corners.count == 4 ? [[0, 1, 2], [0, 2, 3]] : [[0, 1, 2]] {
            let (a, b, c) = (corners[half[0]], corners[half[1]], corners[half[2]]), normal = cross(b - a, c - a), all = simd_length_squared(normal)
            let share = SIMD3(dot(cross(c - b, point - b), normal), dot(cross(a - c, point - c), normal), dot(cross(b - a, point - a), normal)) / all
            guard share.min() > -1e-3 else { continue }
            let uv = face.uv(at: half[0]) * share.x + face.uv(at: half[1]) * share.y + face.uv(at: half[2]) * share.z
            let shade = zip(half, [share.x, share.y, share.z]).reduce(Float(0)) { $0 + Float(face.tint(at: $1.0).r) * $1.1 }
            return (hit.distance, uv, shade)
        }
        return nil
    }

    @Test(arguments: [2, 4]) func smallerCellsLookTheSame(count: Int) throws {
        var random = SeededGenerator(seed: UInt64(count)), looked = 0
        for round in 0..<60 {
            var map = Self.random(&random, withStairs: true, withHoles: true)
            let wide = map.number(of: LevelPaint(sheet: LevelTests.sheet, x: 32, y: 48, size: 16, width: 3, height: 2, turn: round % 8)), own = map.number(of: LevelPaint(sheet: LevelTests.sheet, x: 96, y: 0, size: 16, turn: (round + 3) % 8))
            for z in 0..<9 { for x in 0..<9 where map[SIMD2(x, z)].solid != 0 { if (x + z) % 2 == 0 { map[SIMD2(x, z)].side = wide }; map[SIMD2(x, z), LevelSide(rawValue: (x + z) % 4)!, 0] = own } }
            // Something that stands on level ground. Where that leans, it has to choose one height.
            if map[SIMD2(4, 4)].exists, map[SIMD2(4, 4)].level != nil { (map[SIMD2(4, 4)].picture, map[SIMD2(4, 4)].stand) = (wide, LevelStand.allCases[round % 3]) }
            #expect(map.canBeRefined(by: count))
            let fine = map.refined(by: count), before = Self.mesh(LevelStack(maps: [map])), after = Self.mesh(LevelStack(maps: [fine]))
            #expect(fine.tileCells == count && fine.tile == 16 && fine.cellLength * Float(count) == map.cellLength)
            for _ in 0..<60 {
                func place(_ height: ClosedRange<Float>) -> SIMD3<Float> { SIMD3(Float.random(in: 0.01...8.99, using: &random), Float.random(in: height, using: &random), Float.random(in: 0.01...8.99, using: &random)) }
                let from = place(8...14), ray = Ray(origin: from, direction: simd_normalize(place(-3...1) - from))
                guard let old = Self.seen(ray, before), let new = Self.seen(ray, after) else { continue }
                // Where the ground is bent, a smaller cell on the fold may be bent the other way.
                guard abs(old.distance - new.distance) < 0.002 else { #expect(abs(old.distance - new.distance) < 0.4, "\(round) \(from)"); continue }
                looked += 1
                #expect(simd_distance(old.pixel, new.pixel) < 0.25, "\(round) \(from) \(ray.point(at: old.distance)) \(old) \(new)")
            }
        }
        #expect(looked > 2500, "\(looked)")
    }

    @Test func shadesKeepTheirSize() throws {
        var map = LevelTests.floor(.zero, SIMD2(7, 7))
        map.hasShades = true
        for x in 2...4 { map[SIMD2(x, 3)].setHeight(2) }
        map[SIMD2(5, 5)].setHeight(1)
        for count in [2, 4] {
            let before = Self.mesh(LevelStack(maps: [map])), after = Self.mesh(LevelStack(maps: [map.refined(by: count)]))
            // Beside a long wall and on it, nothing changes at all.
            for (place, way) in [(SIMD3<Float>(3.4, 9, 4.2), -SIMD3<Float>.up), (SIMD3(3.6, 9, 4.7), -.up), (SIMD3(3.3, 9, 2.6), -.up), (SIMD3(3.3, 0.3, 9), -.forward), (SIMD3(3.7, 1.6, 9), -.forward), (SIMD3(0.5, 9, 0.5), -.up)] {
                let old = try #require(Self.seen(Ray(origin: place, direction: way), before)), new = try #require(Self.seen(Ray(origin: place, direction: way), after))
                #expect(abs(old.shade - new.shade) < 1.6, "\(count) \(place) \(old.shade) \(new.shade)")
            }
        }
    }

    @Test func partsOfATileAreOneTileAgain() throws {
        let (map, wall) = Self.ground(8)
        for count in [2, 4, 8] {
            var fine = map.refined(by: count)
            #expect(LevelTests.mesh(fine).faces.count == 64 && LevelTests.mesh(fine).vertices.count == 81)
            // Only the tile that has changed is still in parts, and four sides of the new block are new.
            fine[SIMD2(count, count)].setHeight(1)
            fine[SIMD2(count, count)].side = wall
            #expect(LevelTests.mesh(fine).faces.count == 63 + count * count + 4)
        }
        // Walls and slopes as well.
        var level = map
        for x in 2...5 { level[SIMD2(x, 3)].setHeight(3); level[SIMD2(x, 3)].side = wall }
        Self.lean(&level, [SIMD2(4, 6)], .level(500))
        level[SIMD2(0, 7)].slope = LevelSlope(side: .north)
        let before = LevelTests.mesh(level), after = LevelTests.mesh(level.refined(by: 2))
        // Only the three sides of the ramp are in two parts each.
        #expect(after.faces.count == before.faces.count + 3, "\(before.faces.count) \(after.faces.count)")
        // Whoever paints on a tile that was joined changes all of its parts.
        var project = Project(layers: [ModelLayer(name: "Ground")], sheets: [], palette: [])
        project.objects[0].layers[0].level = level.refined(by: 2)
        project.updateLevels(since: Project(layers: [], sheets: [], palette: []), using: LevelMesher())
        let past = project
        project.objects[0].layers[0].mesh.updateFaces { _, face in for corner in 0..<face.count { face.setUV(face.uv(at: corner) + SIMD2(64, 0), at: corner) } }
        project.updateLevels(since: past, using: LevelMesher())
        let painted = project.objects[0].layers[0].mesh
        #expect(painted.faces.count == after.faces.count && painted.faces.allSatisfy { $0.uvBounds.min.x >= 64 })
    }

    @Test func levelsCanOnlyBeDividedIntoPixels() {
        var map = LevelTests.floor(.zero, SIMD2(3, 3))
        #expect(map.canBeRefined(by: 1) && map.canBeRefined(by: 16) && !map.canBeRefined(by: 32) && !map.canBeRefined(by: 3))
        _ = map.number(of: LevelPaint(sheet: LevelTests.sheet, x: 0, y: 0, size: 4))
        #expect(map.canBeRefined(by: 4) && !map.canBeRefined(by: 8))
        map[SIMD2(1500, 0)].floor = 1
        #expect(!map.canBeRefined(by: 2))
    }
}
