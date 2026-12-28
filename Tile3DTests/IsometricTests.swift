import Foundation
import simd
import Testing
@testable import Tile3D

/// Boxes that were drawn from above at an angle.
@MainActor struct IsometricTests {
    private static func box(_ image: PixelImage) throws -> IsometricBox? {
        let sprite = try #require(StudioSprite(image))
        return sprite.box(withOutline: !sprite.isOutlineLikely)
    }

    /// Dots in the picture of a side, as places from its upper left corner.
    private static func dots(_ image: PixelImage, _ color: RGBA) -> [PixelPoint] {
        image.pixels.indices.filter { image.pixels[$0] == color }.map { PixelPoint(x: $0 % image.width, y: $0 / image.width) }
    }

    /// Whether there is a line around it or not, dice have three sides with all of their dots, and nothing of the edges that somebody has drawn.
    @Test(arguments: [0, 1, 2]) func diceBecomeCubes(line: Int) throws {
        let dark = RGBA(r: 112, g: 100, b: 110, a: 255), gray = RGBA(r: 190, g: 194, b: 200, a: 255)
        let image = IsometricSample.dice.image, sprite = try #require(StudioSprite(line == 0 ? image : image.lined(RGBA(r: 58, g: 50, b: 48, a: 255), width: line)))
        let recipe = PartFinder.recipe(for: sprite).recipe, box = try #require(sprite.box(withOutline: false))
        #expect(recipe.isIsometric && box.isLikely && [box.front, box.side, box.top].allSatisfy { $0.width == 6 && $0.height == 6 })
        #expect(Self.dots(box.top, gray) == [PixelPoint(x: 4, y: 1), PixelPoint(x: 2, y: 3), PixelPoint(x: 1, y: 4)] && Set(box.top.pixels) == [.white, gray])
        #expect(Self.dots(box.front, dark) == [PixelPoint(x: 2, y: 3)] && Set(box.front.pixels) == [gray, dark] && Set(box.side.pixels) == [dark])
        // Every pixel of the thing belongs to a side.
        #expect(box.owners.indices.allSatisfy { (box.owners[$0] >= 0) == (sprite.isSolid[$0] && !sprite.isRim[$0]) })

        let model = StudioModel(sprite, recipe, name: "Dice", pixelsPerUnit: 1), project = try #require(model.project), mesh = try #require(project.layers.first).mesh, sheet = project.sheets[0].composite
        #expect(model.isIsometric && project.layers.count == 1 && mesh.isClosed && mesh.strayCorners == 0 && mesh.volume == 216 && mesh.faces.count == 6)
        /// The color that somebody sees who looks at a place from far away.
        func color(_ place: SIMD3<Float>, _ way: SIMD3<Float>) throws -> RGBA {
            let hit = try #require(mesh.hit(Ray(origin: place - way * 50, direction: way))), face = mesh.faces[hit.face], start = face.uv(at: 0), corner = mesh.position(face[0])
            let across = mesh.position(face[3]) - corner, down = mesh.position(face[1]) - corner, at = place - way * 50 + way * hit.distance - corner
            let uv = start + (face.uv(at: 3) - start) * dot(at, across) / dot(across, across) + (face.uv(at: 1) - start) * dot(at, down) / dot(down, down)
            return sheet[Int(uv.x), Int(uv.y)]
        }
        // The dot on the front is on the left, a little below the middle, and those above go from the left in front to the right behind.
        #expect(try color(SIMD3(-0.5, 2.5, 0), SIMD3(0, 0, -1)) == dark && color(SIMD3(1.5, 2.5, 0), SIMD3(0, 0, -1)) == gray)
        #expect(try color(SIMD3(-1.5, 0, 1.5), SIMD3(0, -1, 0)) == gray && color(SIMD3(1.5, 0, -1.5), SIMD3(0, -1, 0)) == gray && color(SIMD3(1.5, 0, 1.5), SIMD3(0, -1, 0)) == .white)
        #expect(try color(SIMD3(0, 2.5, 0.5), SIMD3(-1, 0, 0)) == dark)
    }

    /// Whatever size a box has, it is found, and both lower sides have exactly the pixels that somebody has drawn.
    @Test func everySizeIsFound() throws {
        var dice = Dice(4)
        for (left, right, height) in [(4, 4, 4), (6, 6, 6), (8, 8, 8), (8, 4, 5), (4, 12, 9), (16, 16, 16), (16, 16, 4), (24, 12, 10), (10, 30, 3), (32, 32, 32), (32, 32, 20), (48, 48, 30)] {
            func noise(_ light: Int, _ count: Int) -> [RGBA] { (0..<count).map { _ in RGBA(r: UInt8(light + dice.roll(20)), g: UInt8(light / 2 + dice.roll(20)), b: UInt8(light / 3 + dice.roll(20)), a: 255) } }
            let (front, side) = (noise(170, left * height), noise(110, right * height)), top = noise(230, 1)[0]
            let image = IsometricSample(left: left, right: right, height: height, top: { _, _ in top }, front: { front[$1 * left + $0] }, side: { side[$1 * right + $0] }).image
            for line in 0...2 {
                let comment = Comment(rawValue: "\(left) \(right) \(height) with \(line)"), box = try #require(try Self.box(line == 0 ? image : image.lined(RGBA(r: 30, g: 20, b: 40, a: 255), width: line)), comment)
                #expect(box.isLikely && box.front.pixels == front && box.side.pixels == side && box.top.width == left && box.top.height == right && box.top.pixels.allSatisfy { $0 == top }, comment)
            }
        }
    }

    /// A box that a program has drawn has soft edges, and stairs of any length. Nothing of a side is clear.
    @Test(arguments: [0.5, 0.577]) func softEdgesDoNotMatter(slope: Double) throws {
        for size in [16.0, 24, 31.7, 40.4] {
            let width = Int(2 * size) + 2, height = Int(2 * size * slope + size) + 3, fine = 5
            var image = PixelImage(width: width, height: height)
            for y in 0..<height {
                for x in 0..<width {
                    var counts = [0, 0, 0]
                    for step in 0..<fine * fine {
                        // From the picture back to a place on one of the three sides.
                        let across = Double(x) + (Double(step % fine) + 0.5) / Double(fine) - 1, down = Double(y) + (Double(step / fine) + 0.5) / Double(fine) - 1 - size * slope
                        let edge = across < size ? across * slope : (2 * size - across) * slope
                        guard across >= 0, across < 2 * size, down >= -edge, down < edge + size else { continue }
                        counts[down < edge ? 2 : across < size ? 0 : 1] += 1
                    }
                    let all = counts.reduce(0, +), light = counts[0] * 200 + counts[1] * 130 + counts[2] * 250
                    if all > 0 { image[x, y] = RGBA(r: UInt8(light / all), g: UInt8(light / all / 2), b: 40, a: UInt8(255 * all / (fine * fine))) }
                }
            }
            let box = try #require(try Self.box(image)), sizes = [box.front.width, box.side.width, box.front.height, box.top.width, box.top.height]
            #expect(box.isLikely && sizes.allSatisfy { abs(Double($0) - size) <= 1 }, "\(size) \(sizes)")
            #expect([box.front, box.side, box.top].allSatisfy { $0.pixels.allSatisfy { $0.a == 255 } })
        }
    }

    /// Tiles for the ground only have an upper side.
    @Test func groundIsFlat() throws {
        for height in [0, 1, 2] {
            let sprite = try #require(StudioSprite(IsometricSample(left: 16, right: 16, height: height).image)), recipe = PartFinder.recipe(for: sprite).recipe
            let bounds = try #require(StudioModel(sprite, recipe, name: "", pixelsPerUnit: 1).project?.sceneBounds)
            #expect(recipe.isIsometric && bounds.max - bounds.min == SIMD3(16, Float(max(height, 1)), 16))
        }
    }

    /// Thin lines on the upper side go on without gaps, along both of its edges, also when no two pixels have quite the same color.
    @Test(arguments: [0, 8]) func linesOnTopStay(noise: Int) throws {
        var dice = Dice(6)
        for isAcross in [true, false] {
            let sample = IsometricSample(left: 16, right: 16, height: 8, top: { x, y in
                let isLine = (isAcross ? x / 2 - y : x / 2 + y).isMultiple(of: 4), light = dice.roll(noise + 1)
                return isLine ? RGBA(r: UInt8(90 + light), g: UInt8(60 + light), b: UInt8(40 + light), a: 255) : RGBA(r: UInt8(220 + light), g: UInt8(180 + light), b: UInt8(130 + light), a: 255)
            })
            let top = try #require(try Self.box(sample.image)).top, dark = (0..<16).map { place in (2..<14).count { (isAcross ? top[$0, place] : top[place, $0]).r < 150 } }
            #expect(dark.sorted(by: >) == [12, 12, 12, 12] + [Int](repeating: 0, count: 12), "\(isAcross) \(dark)")
        }
    }

    /// Nothing else becomes a box by itself.
    @Test func otherThingsAreNoBoxes() throws {
        for image in StudioSample.allCases.map(\.image) + SpriteTile.allCases.map(\.image) + ViewSample.allCases.flatMap(\.images.values) {
            #expect(!PartFinder.recipe(for: try #require(StudioSprite(image))).recipe.isIsometric)
        }
        // A ball can have the same outline, but its light changes little by little.
        for size in [10, 12, 16, 20, 28, 40] {
            var ball = PixelImage(width: size, height: size)
            for y in 0..<size {
                for x in 0..<size {
                    let place = (SIMD2(Float(x), Float(y)) + 0.5) / Float(size) * 2 - 1, light = 0.55 - (place.x + place.y * 1.5) * 0.25
                    if simd_length(place) <= 1 { ball[x, y] = RGBA(r: UInt8(light * 220), g: UInt8(light * 170), b: UInt8(light * 240), a: 255) }
                }
            }
            #expect(!PartFinder.recipe(for: try #require(StudioSprite(ball))).recipe.isIsometric, "\(size)")
        }
    }

    /// The switch is there for whatever could be a box, and Undo knows it.
    @Test func somebodyCanSwitch() async throws {
        let draft = StudioDraft()
        draft.open(IsometricSample.dice.image.lined(.black, width: 2), name: "Dice")
        #expect(draft.isIsometric && draft.box != nil && !draft.canUndo && draft.part(at: PixelPoint(x: 8, y: 8)) == nil)
        #expect(await draft.finished()?.layers[0].mesh.faces.count == 6)
        draft.isIsometric = false
        #expect(draft.box != nil && draft.part(at: PixelPoint(x: 8, y: 8)) == draft.recipe.parts[0].id)
        #expect(await draft.finished()?.layers[0].mesh.faces.count ?? 0 > 20)
        draft.selection = draft.recipe.parts[0].id
        draft.undo()
        #expect(draft.isIsometric && !draft.canUndo)
        draft.redo()
        #expect(!draft.isIsometric)
        draft.isIsometric = true
        // There are no parts to be in hand.
        #expect(draft.selection == nil && draft.tool == .select)
        // The line around it belongs to no side, also when parts would keep it.
        draft.keepsOutline = true
        #expect(try draft.isIsometric && #require(draft.box).front.width == 6)
        let other = StudioDraft()
        other.open(StudioSample.hero.image, name: "Hero")
        #expect(other.box == nil && !other.isIsometric)
    }
}
