import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Tiles that lie on others in the same plane. The upper one shows from everywhere, and it is the one that a finger finds.
@MainActor
struct TileLevelTests {
    /// Sheets of paper that lie on each other in one plane, each in a color of its own.
    private struct Pile {
        struct Paper {
            var low, high: SIMD2<Float>
            var isTurnedAway = false
            var layer = 0
            /// A triangle leaves out its upper left half.
            var isTriangle = false

            /// How far inside a place is. Below zero for places beside it.
            func depth(_ place: SIMD2<Float>) -> Float {
                let sides = simd_min(place - low, high - place).min()
                guard isTriangle else { return sides }
                let share = (place - low) / (high - low), edge = (high - low) / simd_length(high - low)
                return min(sides, (share.x - share.y) * (high.x - low.x) * edge.y)
            }
        }

        static let colors = [
            RGBA(r: 220, g: 40, b: 40, a: 255), RGBA(r: 40, g: 200, b: 40, a: 255), RGBA(r: 40, g: 60, b: 230, a: 255), RGBA(r: 230, g: 220, b: 40, a: 255),
            RGBA(r: 220, g: 40, b: 220, a: 255), RGBA(r: 40, g: 220, b: 220, a: 255), RGBA(r: 250, g: 250, b: 250, a: 255), RGBA(r: 10, g: 10, b: 10, a: 255)
        ]

        var papers: [Paper]
        /// Where the plane is, and how it is turned.
        var origin = SIMD3<Float>.zero
        var turn = simd_quatf(angle: 0, axis: .up)

        var normal: SIMD3<Float> { turn.act(.up) }
        func place(_ point: SIMD2<Float>) -> SIMD3<Float> { origin + turn.act(SIMD3(point.x, 0, point.y)) }

        @MainActor func project() -> Project {
            var sheet = Sheet(name: "", width: 16 * 8, height: 16, tileSize: 16)
            for (index, color) in Self.colors.enumerated() { sheet.layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: color), x: index * 16, y: 0) }
            var project = Project(layers: (0...(papers.map(\.layer).max() ?? 0)).map { ModelLayer(name: "\($0)") }, sheets: [sheet], palette: [])
            for (index, paper) in papers.enumerated() {
                var corners = [SIMD2(paper.low.x, paper.low.y), SIMD2(paper.high.x, paper.low.y), SIMD2(paper.high.x, paper.high.y), SIMD2(paper.low.x, paper.high.y)]
                if paper.isTriangle { corners.removeLast() }
                let points = (paper.isTurnedAway ? corners : corners.reversed()).map(place), uv = Look.tile(index % 8, 0)
                // Papers with the same corners would replace each other otherwise.
                var single = Mesh()
                single.setFace(points, uv: Array(uv.prefix(points.count)), sheet: sheet.id)
                project.layers[paper.layer].mesh.append(single)
            }
            return project
        }

        /// The paper that has to show at a place, or nil close to an edge, where several share a pixel.
        func upper(at point: SIMD2<Float>, isAbove: Bool, margin: Float) -> Int? {
            guard papers.allSatisfy({ abs($0.depth(point)) > margin }) else { return nil }
            let there = papers.indices.filter { papers[$0].depth(point) > 0 }.sorted { (papers[$0].layer, $0) < (papers[$1].layer, $1) }
            return there.last { papers[$0].isTurnedAway != isAbove } ?? there.last
        }

        static func random(_ random: inout SeededGenerator, layers: Int = 1) -> Pile {
            var pile = Pile(papers: [])
            for index in 0..<8 {
                let low = (SIMD2<Float>.random(in: -3...1, using: &random) * 4).rounded(.down) / 4, size = SIMD2<Float>.random(in: 0.5...3, using: &random)
                pile.papers.append(Paper(
                    low: low, high: low + (size * 4).rounded(.up) / 4, isTurnedAway: index > 0 && Bool.random(using: &random), layer: Int.random(in: 0..<layers, using: &random),
                    isTriangle: Int.random(in: 0..<4, using: &random) == 0))
            }
            pile.origin = SIMD3<Float>.random(in: -20...20, using: &random)
            pile.turn = simd_quatf(angle: Float.random(in: 0...3, using: &random), axis: simd_normalize(SIMD3<Float>.random(in: -1...1, using: &random)))
            return pile
        }
    }

    /// Every view is flatter than the one before.
    @Test(arguments: [1, 3]) func theUpperTileShowsFromEverywhere(layers: Int) throws {
        var random = SeededGenerator(seed: UInt64(layers)), looked = 0
        let size = CGSize(width: 400, height: 300)
        for round in 0..<24 {
            let pile = Pile.random(&random, layers: layers), project = pile.project(), angle = [1.2, 0.5, 0.2, 0.08, 0.03, 0.015][round % 6] as Float, isAbove = round % 5 != 4
            // Around the pile, and then down until the view is flat.
            let around = Float.random(in: 0...6, using: &random), level = pile.turn.act(SIMD3(cos(around), 0, sin(around)))
            let back = level * cos(angle) + pile.normal * sin(angle) * (isAbove ? 1 : -1)
            guard abs(back.y) < 0.99 else { continue }
            var camera = OrbitCamera(target: pile.place(.zero), yaw: atan2(back.x, back.z), pitch: asin(back.y), distance: Float.random(in: 4...25, using: &random))
            camera.isOrthographic = round % 4 == 3
            var frame = Look.frame(project, camera)
            frame.isLit = false
            let image = try Look.canvas(frame, width: Int(size.width), height: Int(size.height), scale: 2, detail: ImageDetail(pixels: 1, isFine: false))
            var wrong = 0
            for y in stride(from: 1, to: image.height, by: 3) {
                for x in stride(from: 1, to: image.width, by: 3) {
                    /// The place on the pile in the middle of a pixel, and beside it.
                    func point(_ dx: Double, _ dy: Double) -> SIMD2<Float>? {
                        let ray = camera.ray(through: CGPoint(x: (Double(x) + 0.5 + dx) / 2, y: (Double(y) + 0.5 + dy) / 2), in: size)
                        guard let distance = ray.distance(toPlaneAt: pile.origin, normal: pile.normal) else { return nil }
                        let local = pile.turn.inverse.act(ray.point(at: distance) - pile.origin)
                        return SIMD2(local.x, local.z)
                    }
                    guard let middle = point(0, 0), let right = point(1, 0), let down = point(0, 1) else { continue }
                    let margin = (simd_distance(middle, right) + simd_distance(middle, down)) * 1.5
                    guard margin < 1, let paper = pile.upper(at: middle, isAbove: isAbove, margin: margin) else { continue }
                    looked += 1
                    let wanted = Pile.colors[paper % 8], found = image[x, y]
                    if max(abs(Int(wanted.r) - Int(found.r)), abs(Int(wanted.g) - Int(found.g)), abs(Int(wanted.b) - Int(found.b))) > 40 { wrong += 1 }
                }
            }
            #expect(wrong == 0, "\(wrong) pixels at \(angle) in round \(round)")
        }
        #expect(looked > 20_000)
    }

    /// While an object is dragged or posed, nobody has counted yet what it lies on. Later objects are on top then as well.
    @Test func thingsOnTheirWayAreOnTop() throws {
        var project = Pile(papers: [Pile.Paper(low: SIMD2(-4, -4), high: SIMD2(4, 4))]).project(), objects: [SceneObject] = []
        // A few objects that have nothing to do with it, and then one that comes from above.
        for index in 0..<8 {
            var object = SceneObject(name: "\(index)", layers: [ModelLayer(name: "")])
            object.layers[0].mesh.setFace(
                [SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)].map { $0 * (index == 7 ? 2.5 : 0.5) + SIMD3(index == 7 ? -1.2 : Float(index) + 6, index == 7 ? 3 : 0, -1.1) },
                uv: Look.tile(index == 7 ? 1 : 2, 0), sheet: project.sheets[0].id)
            objects.append(object)
        }
        for object in objects { project.add(object) }
        var wrong = 0, looked = 0
        for step in 0..<12 {
            let camera = OrbitCamera(target: .zero, yaw: Float(step) * 0.55, pitch: 0.35 + Float(step % 4) * 0.2, distance: 5 + Float(step) * 1.5), size = CGSize(width: 400, height: 300)
            var frame = Look.frame(project, camera)
            frame.isLit = false
            frame.objectTransforms[objects[7].id] = simd_float4x4(translation: SIMD3(0, -3, 0))
            let image = try Look.canvas(frame, width: 400, height: 300, scale: 1, detail: ImageDetail(isFine: false))
            for x in stride(from: Float(-1.1), to: 1.2, by: 0.05) {
                for z in stride(from: Float(-1), to: 1.3, by: 0.05) {
                    guard let place = camera.project(SIMD3(x, 0, z), in: size), place.x > 1, place.y > 1, place.x < 399, place.y < 299 else { continue }
                    looked += 1
                    let color = image[Int(place.x), Int(place.y)]
                    if color.g < 150 || color.r > 90 { wrong += 1 }
                }
            }
        }
        #expect(looked > 10_000 && wrong * 500 < looked, "\(wrong) of \(looked)")
    }

    /// What comes later is only on top of what is in the same plane. Something with a gap below it stays in front from any distance, such as the band
    /// around a present whose lid was made after it.
    @Test(arguments: [false, true]) func gapsStayFromFarAway(isOrthographic: Bool) throws {
        for gap in [Float(0.15), 0.5, 2] {
            for distance in [Float(4), 15, 50, 120, 250] {
                // Both grow with the distance, so that they always look the same.
                let size = distance * 0.12
                var project = Pile(papers: [Pile.Paper(low: SIMD2(-size, -size), high: SIMD2(size, size))]).project()
                project.updateObject(project.activeObjectID) { $0.transform(by: simd_float4x4(translation: SIMD3(0, gap / 16, 0))) }
                for index in 1...3 {
                    var lid = SceneObject(name: "\(index)", layers: [ModelLayer(name: "")])
                    let wide = size * 1.5, deep = Float(index - 3)
                    lid.layers[0].mesh.setFace([SIMD3(-wide, deep, wide), SIMD3(wide, deep, wide), SIMD3(wide, deep, -wide), SIMD3(-wide, deep, -wide)], uv: Look.tile(1, 0), sheet: project.sheets[0].id)
                    project.add(lid)
                }
                for pitch in [Float(0.35), 0.8, 1.4] {
                    var camera = OrbitCamera(target: .zero, yaw: 0.6, pitch: pitch, distance: distance)
                    camera.isOrthographic = isOrthographic
                    var frame = Look.frame(project, camera), hidden = 0
                    frame.isLit = false
                    let image = try Look.canvas(frame, width: 400, height: 300, scale: 1, detail: ImageDetail(isFine: false))
                    for x in stride(from: Float(-0.85), through: 0.85, by: 0.1) {
                        for z in stride(from: Float(-0.85), through: 0.85, by: 0.1) {
                            let place = try #require(camera.project(SIMD3(x * size, gap / 16, z * size), in: CGSize(width: 400, height: 300)))
                            if image[Int(place.x), Int(place.y)].r < 150 { hidden += 1 }
                        }
                    }
                    #expect(hidden == 0, "gap \(gap), distance \(distance), pitch \(pitch)")
                }
            }
        }
    }

    /// A finger finds what shows, in the same layer and in others.
    @Test(arguments: [1, 3]) func fingersFindTheUpperTile(layers: Int) throws {
        var random = SeededGenerator(seed: UInt64(layers + 10)), looked = 0
        for _ in 0..<60 {
            let pile = Pile.random(&random, layers: layers), project = pile.project()
            /// The number of the paper that each face of a layer is.
            let numbers = project.layers.indices.map { layer in pile.papers.indices.filter { pile.papers[$0].layer == layer } }, trees = project.layers.map { FaceTree($0.mesh) }
            for _ in 0..<40 {
                let point = SIMD2<Float>.random(in: -3...3, using: &random), way = SIMD3<Float>.random(in: -1...1, using: &random)
                let from = pile.turn.act(SIMD3(way.x * 9, way.y * 9, way.z * 9)), ray = Ray(origin: pile.place(point) + from, direction: -simd_normalize(from))
                guard abs(way.y) > 0.05, let paper = pile.upper(at: point, isAbove: way.y > 0, margin: 0.02) else { continue }
                looked += 1
                func find(_ hits: [TileHit?]) -> Int? {
                    var best: (layer: Int, tile: TileHit)?
                    for (layer, hit) in hits.enumerated() { if let hit, hit.shows(over: best?.tile) { best = (layer, hit) } }
                    return best.map { numbers[$0.layer][$0.tile.face] }
                }
                #expect(find(project.layers.map { $0.mesh.hit(ray) }) == paper)
                #expect(find(trees.map { $0.hit(ray) }) == paper)
            }
        }
        #expect(looked > 400)
    }

    // MARK: Counting

    private static let sheet = UUID()

    private static func tile(_ place: SIMD3<Float>, _ size: Float = 1, isTurned: Bool = false) -> Mesh {
        var mesh = Mesh()
        let corners = [SIMD3(0, 0, size), SIMD3(size, 0, size), SIMD3(size, 0, 0), .zero].map { place + $0 }
        mesh.setFace(isTurned ? corners.reversed() : corners, uv: Look.tile(0, 0), sheet: sheet)
        return mesh
    }

    private static func together(_ meshes: [Mesh]) -> Mesh { meshes.reduce(into: Mesh()) { $0.append($1) } }

    private func levels(_ meshes: [Mesh]) -> [[UInt8]] {
        var levels = TileLevels()
        levels.update(meshes.map { (UUID(), $0) }, pixel: 1 / 16)
        return meshes.indices.map { levels.levels(ofLayer: $0)?.values ?? [UInt8](repeating: 0, count: meshes[$0].faces.count) }
    }

    @Test func onlyTilesBelowCount() {
        // Neighbors only touch.
        #expect(levels([Self.together((0..<9).map { Self.tile(SIMD3(Float($0 % 3), 0, Float($0 / 3))) })]) == [[UInt8](repeating: 0, count: 9)])
        // A row in which each covers half of the one before, and one that is on its own again.
        #expect(levels([Self.together((0..<4).map { Self.tile(SIMD3(Float($0) * 0.5, 0, 0)) } + [Self.tile(SIMD3(5, 0, 0))])]) == [[0, 1, 2, 3, 0]])
        // Other heights and other directions have nothing to do with each other.
        #expect(levels([Self.together([Self.tile(.zero), Self.tile(SIMD3(0, 0.1, 0)), Self.tile(.zero, isTurned: true)])]) == [[0, 0, 0]])
        // Files from this app bring the upper tiles along a tiny bit higher.
        #expect(levels([Self.together([Self.tile(.zero), Self.tile(SIMD3(0.25, 1 / 16 / 50, 0.25))])]) == [[0, 1]])
        // Later layers are above all earlier ones.
        #expect(levels([Self.together([Self.tile(.zero), Self.tile(SIMD3(0.5, 0, 0))]), Self.tile(SIMD3(0.25, 0, 0.25)), Self.tile(SIMD3(9, 0, 0))]) == [[0, 1], [2], [0]])
        // One large tile below many small ones.
        #expect(levels([Self.together([Self.tile(.zero, 40)] + (0..<30).map { Self.tile(SIMD3(Float($0), 0, 3), 0.5) })]) == [[0] + [UInt8](repeating: 1, count: 30)])
    }

    /// Edits only look at what has changed, and that has to lead to the same as looking at everything.
    @Test func editsMatchAFreshStart() {
        var random = SeededGenerator(seed: 4), known = TileLevels()
        let sizes: [Float] = [0.5, 1, 1.5, 2]
        func piece() -> Mesh {
            let place = (SIMD3<Float>.random(in: 0...6, using: &random) * SIMD3(4, 0.5, 4)).rounded(.down) / 4
            return Self.tile(place, sizes.randomElement(using: &random)!, isTurned: Int.random(in: 0..<5, using: &random) == 0)
        }
        var layers = (0..<4).map { _ in (id: UUID(), mesh: Self.together((0..<60).map { _ in piece() })) }, highest = 0
        known.update(layers, pixel: 1 / 16)
        for step in 0..<160 {
            let number = Int.random(in: 0..<layers.count, using: &random), count = layers[number].mesh.faces.count
            switch step % 6 {
            case 0: layers[number].mesh.append(piece())
            case 1: layers[number].mesh.removeFaces([Int.random(in: 0..<count, using: &random)])
            case 2: layers[number].mesh.removeFaces([count - 1])
            case 3:
                // Moves a few tiles somewhere else.
                let way = (SIMD3<Float>.random(in: -2...2, using: &random) * SIMD3(4, 1, 4)).rounded(.down) / 4, points = layers[number].mesh.vertices(of: (0..<3).map { _ in Int.random(in: 0..<count, using: &random) })
                layers[number].mesh.updateVertices(points) { $1.position += way }
            case 4: layers[number].mesh.flip([Int.random(in: 0..<count, using: &random)])
            default:
                // Bends one, so that both of its halves are flat on their own.
                layers[number].mesh.updateVertices([layers[number].mesh.faces[Int.random(in: 0..<count, using: &random)][1]]) { $1.position.y += 0.25 }
            }
            if step % 40 == 39 { layers.swapAt(0, 2) }
            known.update(layers, pixel: 1 / 16)
            var fresh = TileLevels()
            fresh.update(layers, pixel: 1 / 16)
            for number in layers.indices { #expect(known.levels(ofLayer: number)?.values == fresh.levels(ofLayer: number)?.values, "layer \(number) after step \(step)") }
            #expect(known.highest == fresh.highest)
            highest = max(highest, known.highest)
        }
        #expect(highest > 3)
    }

    /// Dragging a point of a large model must not take long.
    @Test func smallEditsAreQuick() throws {
        var layer = (id: UUID(), mesh: Look.hills(tiles: 20_000).layers[0].mesh), levels = TileLevels(), times: [Duration] = []
        let clock = ContinuousClock()
        let first = clock.measure { levels.update([layer], pixel: 1 / 16) }
        for step in 0..<20 {
            let old = layer.mesh
            layer.mesh.updateVertices([5000 + step]) { $1.position.y += 0.1 }
            let changes = try #require(MeshChanges(from: old, to: layer.mesh)).faces
            times.append(clock.measure { levels.update([layer], pixel: 1 / 16) { _ in (old.revision, changes) } })
        }
        print("SPEED | levels of 20000 tiles: \(first), after an edit \(times.sorted()[10])")
        #expect(times.sorted()[10] < .milliseconds(2))
    }

    /// While somebody drags thousands of tiles, they keep the numbers that they have. Those are right again as soon as everything rests.
    @Test func largeDragsWaitUntilTheyRest() throws {
        let floor = Self.together((0..<2500).map { Self.tile(SIMD3(Float($0 % 50), 0, Float($0 / 50))) }), rug = Self.tile(SIMD3(3.5, 0, 3.5))
        var layers = [(id: UUID(), mesh: Self.together([floor, rug])), (id: UUID(), mesh: Self.tile(SIMD3(60, 0, 0)))], levels = TileLevels()
        levels.update(layers, pixel: 1 / 16)
        #expect(levels.levels(ofLayer: 0)?.values.last == 1 && levels.levels(ofLayer: 1) == nil)
        for _ in 0..<3 {
            layers[0].mesh.updateVertices(layers[0].mesh.vertices.indices) { $1.position.x += 10 }
            levels.update(layers, pixel: 1 / 16, isHurried: true)
            #expect(levels.levels(ofLayer: 0)?.values.last == 1 && levels.levels(ofLayer: 1) == nil)
        }
        // By now the floor is below the single tile, which only shows once nothing moves.
        levels.update(layers, pixel: 1 / 16)
        #expect(levels.levels(ofLayer: 0)?.values.last == 1 && levels.levels(ofLayer: 1)?.values == [1])
    }
}
