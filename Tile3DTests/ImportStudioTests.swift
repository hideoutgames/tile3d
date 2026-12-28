import Foundation
import simd
import Testing
@testable import Tile3D

/// Sprites that become models part by part.
@MainActor struct ImportStudioTests {
    private static func recipe(_ sample: StudioSample) throws -> (sprite: StudioSprite, recipe: StudioRecipe, kind: PartFinder.Kind) {
        let sprite = try #require(StudioSprite(sample.image)), found = PartFinder.recipe(for: sprite)
        return (sprite, found.recipe, found.kind)
    }

    private static func project(_ sprite: StudioSprite, _ recipe: StudioRecipe, pixelsPerUnit: Int = 1) throws -> Project {
        try #require(StudioModel(sprite, recipe, name: "Test", pixelsPerUnit: pixelsPerUnit).project)
    }

    // MARK: Dividing

    @Test(arguments: [
        (StudioSample.hero, ["Head", "Body", "Arms", "Legs"]), (.wizard, ["Head", "Body", "Arms", "Item", "Item 2"]), (.knight, ["Head", "Body", "Arm", "Legs", "Item", "Item 2"]),
        (.slime, ["Body"]), (.potion, ["Body"]), (.chest, ["Body"]), (.tree, ["Top", "Base"]), (.fox, ["Head", "Body", "Legs", "Tail"])
    ]) func spritesFallIntoTheirParts(_ sample: StudioSample, _ names: [String]) throws {
        let (sprite, recipe, _) = try Self.recipe(sample)
        #expect(recipe.parts.map(\.name) == names)
        // Every pixel that shows something belongs to a part, and nothing else does.
        #expect(recipe.owners.indices.allSatisfy { sprite.isSolid[$0] == (recipe.owners[$0] >= 0) })
        #expect(recipe.parts.indices.allSatisfy { !recipe.pixels(of: $0).isEmpty })
    }

    /// The same sprite always falls into the same parts, whichever way a set of pixels happens to be sorted.
    @Test func everyTimeIsTheSame() throws {
        for image in StudioSample.allCases.map(\.image) + SpriteTile.allCases.map(\.image) {
            let looks = try (0..<6).map { _ -> [String] in
                let recipe = PartFinder.recipe(for: try #require(StudioSprite(image))).recipe
                return recipe.parts.map { "\($0.name) \($0.shape) \($0.depth) \($0.back)" } + [recipe.owners.map(String.init).joined(separator: " ")]
            }
            #expect(Set(looks).count == 1)
        }
    }

    /// The cap of a mushroom is round, and a sign is a board, although both are about as wide in every row.
    @Test func capsAreNoBoards() throws {
        func shapes(_ rows: [Int]) throws -> [PartShape] {
            var image = PixelImage(width: 22, height: rows.count + 6)
            for (y, wide) in rows.enumerated() { for x in (22 - wide) / 2..<(22 + wide) / 2 { image[x, y] = RGBA(r: 210, g: 50, b: 60, a: 255) } }
            for y in rows.count..<rows.count + 6 { for x in 7..<15 { image[x, y] = RGBA(r: 240, g: 220, b: 180, a: 255) } }
            return PartFinder.recipe(for: try #require(StudioSprite(image))).recipe.parts.map(\.shape)
        }
        #expect(try shapes([8, 12, 14, 16, 18, 18, 20, 20, 20, 20, 20, 18]) == [.round, .block])
        #expect(try shapes(Array(repeating: 20, count: 12)) == [.flat, .block])
    }

    /// Lines around a sprite go, but not a dark sprite, and not the lines that somebody has drawn on something.
    @Test func onlyOutlinesAreOutlines() throws {
        let hero = try #require(StudioSprite(StudioSample.hero.image))
        #expect(hero.hasOutline && hero.isOutlineLikely && hero.lineWidth == 1)
        // The eyes have the color of the outline.
        #expect(!hero.isLine[8 * hero.width + 3] && hero.tones[8 * hero.width + 3] == hero.tones[5])
        let cat = try #require(StudioSprite(PixelImage(width: 12, height: 12, fill: RGBA(r: 30, g: 28, b: 40, a: 255))))
        #expect(!cat.hasOutline)
        #expect(StudioSprite(PixelImage(width: 4, height: 4)) == nil)
        // A flame is red all around, a mushroom gets darker toward its edge, and grass has no order at all.
        for tile in [SpriteTile.fire, .mushroom, .grass, .tulip, .fish, .sign, .leaves] {
            let sprite = try #require(StudioSprite(tile.image)), recipe = PartFinder.recipe(for: sprite).recipe
            #expect(!sprite.isOutlineLikely && recipe.keepsOutline == sprite.hasOutline, "\(tile)")
            #expect(StudioPaint(sprite, recipe).front == sprite.image.pixels.map { $0.a < 128 ? .clear : $0 }, "\(tile)")
        }
    }

    /// A sprite with another line in place of its own. Without a color, that is a darker one of what is beside it.
    private static func lined(_ sprite: StudioSprite, _ color: RGBA?) -> PixelImage {
        let inside = sprite.isSolid.indices.filter { sprite.isSolid[$0] && !sprite.isLine[$0] }
        return PixelImage(width: sprite.width, height: sprite.height, pixels: sprite.image.pixels.indices.map { index in
            guard sprite.isLine[index] else { return sprite.image.pixels[index] }
            func way(_ other: Int) -> Int { let x = other % sprite.width - index % sprite.width, y = other / sprite.width - index / sprite.width; return x * x + y * y }
            return color ?? sprite.image.pixels[inside.min { (way($0), $0) < (way($1), $1) }!].mixed(with: .black, 0.45)
        })
    }

    /// The line around a sprite can have any color, or a different one everywhere, and the same sprite comes out of it.
    @Test(arguments: [StudioSample.hero, .wizard, .knight, .slime, .potion, .tree, .fox]) func outlinesHaveAnyColor(_ sample: StudioSample) throws {
        let (black, recipe, _) = try Self.recipe(sample), names = recipe.parts.map(\.name)
        for color in [0x7A4A22, 0x6A3FA0, 0x2F5FC0, 0x6E6E6E, 0xA02020, nil] as [Int?] {
            let sprite = try #require(StudioSprite(Self.lined(black, color.map { RGBA(r: UInt8($0 >> 16), g: UInt8($0 >> 8 & 255), b: UInt8($0 & 255), a: 255) })))
            let comment = Comment(rawValue: "\(sample) \(color.map { String($0, radix: 16) } ?? "shade")"), other = PartFinder.recipe(for: sprite).recipe
            // Two lines side by side, such as between two legs, are only one as soon as each has a shade of its own.
            let wrong = zip(sprite.isRim, black.isRim).count { $0 != $1 }
            #expect(sprite.isOutlineLikely && !other.keepsOutline && wrong * (color == nil ? 8 : 40) <= black.isRim.count { $0 }, comment)
            if color != nil { #expect(other.parts.map(\.name) == names, comment) }
        }
    }

    /// Some lines are two pixels wide, or more in a large picture. Nothing of them stays.
    @Test func wideOutlinesGo() throws {
        let line = RGBA(r: 58, g: 50, b: 48, a: 255), dice = IsometricSample.dice.image.lined(line, width: 2), sprite = try #require(StudioSprite(dice))
        var recipe = PartFinder.recipe(for: sprite).recipe
        // Dice become a box by themselves.
        recipe.isIsometric = false
        #expect(sprite.lineWidth == 2 && sprite.isOutlineLikely && sprite.isLine == sprite.image.pixels.map { $0 == line } && sprite.isRim == sprite.isLine)
        let project = try Self.project(sprite, recipe), bounds = try #require(project.sceneBounds)
        #expect(recipe.parts.count == 1 && project.layers.count == 1 && bounds.max.x - bounds.min.x == 12 && bounds.max.y - bounds.min.y == 11)
        #expect(!project.sheets[0].composite.pixels.contains(line))
        for scale in [2, 3] {
            // Something new inside, so that nobody takes it for an enlarged picture.
            var large = StudioSample.hero.image.scaled(width: 16 * scale, height: 24 * scale)
            large[8 * scale, 4 * scale] = .white
            let hero = try #require(StudioSprite(StudioSample.hero.image)), sprite = try #require(StudioSprite(large))
            let count = hero.isRim.count { $0 } * scale * scale
            #expect(sprite.lineWidth == scale && abs(sprite.isRim.count { $0 } - count) * 50 <= count)
            #expect(PartFinder.recipe(for: sprite).recipe.parts.map(\.name) == PartFinder.recipe(for: hero).recipe.parts.map(\.name))
        }
    }

    /// A crate can have a frame, and nobody knows whether that is an outline. So it stays, and somebody can take it away.
    @Test func framesStay() throws {
        var crate = PixelImage(width: 14, height: 14, fill: RGBA(r: 110, g: 70, b: 40, a: 255))
        for y in 1..<13 { for x in 1..<13 { crate[x, y] = RGBA(r: 200, g: y % 3 == 0 ? 130 : 150, b: 90, a: 255) } }
        let draft = StudioDraft()
        draft.open(crate, name: "")
        let sprite = try #require(draft.sprite)
        #expect(sprite.hasOutline && !sprite.isOutlineLikely && draft.keepsOutline)
        #expect(StudioPaint(sprite, draft.recipe).front == crate.pixels)
        draft.keepsOutline = false
        #expect(StudioPaint(sprite, draft.recipe).front.count { $0.a > 0 } == 144)
        draft.undo()
        #expect(draft.keepsOutline)
    }

    /// Paper around a sprite is as good as clear pixels, and somebody can have it back, with Undo as for everything else. None of these has a gap that is
    /// closed all around, because paper stays in there, like the white of an eye.
    @Test(arguments: [StudioSample.hero, .knight, .slime, .chest, .fox]) func paperGoesAway(_ sample: StudioSample) {
        func look(_ draft: StudioDraft) -> [String] { draft.recipe.parts.map { "\($0.name) \($0.shape) \($0.depth)" } + [draft.recipe.owners.map(String.init).joined(separator: " ")] }
        let clear = StudioDraft(), draft = StudioDraft(), paper = sample.image.on(.white, margin: 3)
        clear.open(sample.image, name: "")
        draft.open(paper, name: "")
        #expect(!clear.hasBackground && draft.hasBackground && !draft.keepsBackground)
        #expect(draft.sprite?.image.pixels == clear.sprite?.image.pixels && look(draft) == look(clear))
        draft.keepsOutline = true
        draft.keepsBackground = true
        #expect(draft.sprite?.image.pixels == paper.pixels && draft.keepsOutline && draft.recipe.owners.allSatisfy { $0 >= 0 })
        draft.undo()
        #expect(!draft.keepsBackground && draft.keepsOutline && draft.recipe.owners == clear.recipe.owners)
        draft.undo()
        #expect(look(draft) == look(clear) && !draft.canUndo)
        draft.redo()
        draft.redo()
        #expect(draft.keepsBackground && draft.sprite?.image.pixels == paper.pixels && !draft.canRedo)
    }

    /// Ground is plain at its edge as well, but nothing is cut out of it unless somebody asks for that. The whole sheet tells.
    @Test func groundStaysWhole() {
        let sheet = Sheet.tileSet, picture = sheet.composite, draft = StudioDraft()
        for row in 0..<sheet.rows {
            for column in 0..<sheet.columns {
                let area = sheet.area(ofTiles: PixelRect(x: column, y: row, width: 1, height: 1)), tile = picture.cropped(to: area)
                guard draft.open(tile, on: picture, name: "") else { continue }
                #expect(!draft.hasBackground || draft.keepsBackground, "\(column), \(row)")
            }
        }
    }

    // MARK: Bodies

    /// Whatever somebody draws and chooses, every body is closed, none of them shows a clear pixel, and the front looks like the sprite.
    @Test func anySpriteMakesClosedBodies() throws {
        var dice = Dice(11)
        for round in 0..<400 {
            var image = PixelImage(width: 3 + dice.roll(10), height: 3 + dice.roll(10))
            let density = 5 + dice.roll(5)
            for y in 0..<image.height { for x in 0..<image.width where dice.roll(10) < density { image[x, y] = RGBA(r: UInt8(60 + dice.roll(4) * 50), g: UInt8(90 + dice.roll(3) * 60), b: 90, a: 255) } }
            guard let sprite = StudioSprite(image) else { continue }
            let count = 1 + dice.roll(3)
            let parts = (0..<count).map { number in
                StudioPart(name: "\(number)", shape: PartShape.allCases[dice.roll(4)], depth: 1 + dice.roll(9), forward: dice.roll(5) - 2, back: PartBack.allCases[dice.roll(2)], isPaired: dice.roll(4) == 0, isLying: dice.roll(2) == 0)
            }
            let recipe = StudioRecipe(parts: parts, owners: sprite.isSolid.map { $0 ? dice.roll(count) : -1 }, keepsOutline: dice.roll(2) == 0)
            let model = StudioModel(sprite, recipe, name: "", pixelsPerUnit: 1), project = try #require(model.project), sheet = project.sheets[0].composite
            for layer in project.layers {
                let part = parts[try #require(model.parts[layer.id])]
                #expect(layer.mesh.isClosed && layer.mesh.volume > 0, "round \(round) \(part.shape)")
                for (number, face) in layer.mesh.faces.enumerated() {
                    let middle = (0..<face.count).reduce(SIMD2<Float>.zero) { $0 + face.uv(at: $1) } / Float(face.count)
                    #expect(sheet[Int(middle.x), Int(middle.y)].a > 0 && layer.mesh.normal(of: number) != .zero, "round \(round) \(part.shape)")
                }
            }
        }
    }

    /// Something round has no ledges where its outline goes on step by step. Whatever sticks out far still has one.
    @Test func roundThingsAreRound() throws {
        func round(_ image: PixelImage) throws -> Mesh {
            let sprite = try #require(StudioSprite(image)), recipe = StudioRecipe(parts: [StudioPart(name: "", shape: .round, depth: sprite.width)], owners: sprite.isSolid.map { $0 ? 0 : -1 }, keepsOutline: true)
            return try #require(try Self.project(sprite, recipe).layers.first).mesh
        }
        func widths(_ rows: [Int]) -> PixelImage {
            var image = PixelImage(width: rows.max()!, height: rows.count)
            for (y, count) in rows.enumerated() { for x in (image.width - count) / 2..<(image.width + count) / 2 { image[x, y] = RGBA(r: 200, g: 90, b: 60, a: 255) } }
            return image
        }
        /// How high the sides are that lie flat and look up.
        func ledges(_ mesh: Mesh) -> Set<Float> { Set(mesh.faces.indices.filter { mesh.normal(of: $0).y > 0.99 }.map { mesh.position(mesh.faces[$0][0]).y }) }
        for size in [8, 12, 16, 24, 40] {
            let half = Float(size) / 2, mesh = try round(widths((0..<size).map { Int((half * half - (Float($0) + 0.5 - half) * (Float($0) + 0.5 - half)).squareRoot().rounded()) * 2 }))
            #expect(ledges(mesh) == [Float(size)] && mesh.isClosed, "\(size)")
            // With eight sides, it has a bit more room than a ball.
            let share = mesh.volume / (4 / 3 * .pi * half * half * half)
            #expect(share > 0.95 && share < 1.2, "\(size) \(share)")
        }
        // A cone is straight from top to bottom.
        let cone = try round(widths([2, 2, 4, 4, 6, 6, 8, 8, 10, 10, 12, 12])), slopes = cone.faces.indices.map { cone.normal(of: $0).y }.filter { $0 > 0.01 && $0 < 0.99 }
        #expect(!slopes.isEmpty && slopes.max()! - slopes.min()! < 0.06)
        #expect(try ledges(round(widths([6, 6, 6, 6, 14, 14, 14]))) == [7, 3])
    }

    /// Whoever looks from the front sees the sprite, without its outline.
    @Test(arguments: [StudioSample.hero, .knight, .chest, .fox], [false, true]) func theFrontIsTheSprite(_ sample: StudioSample, isSoft: Bool) throws {
        var (sprite, recipe, _) = try Self.recipe(sample)
        if isSoft { for index in recipe.parts.indices { recipe.parts[index].shape = .soft } }
        let paint = StudioPaint(sprite, recipe), project = try Self.project(sprite, recipe), sheet = project.sheets[0].composite
        let plane = StudioModel(sprite, recipe, name: "", pixelsPerUnit: 1).plane
        for index in paint.owners.indices {
            // Outlines of soft parts go across the pixels.
            if isSoft, !sprite.neighbors(index).allSatisfy({ paint.owners[$0] == paint.owners[index] }) { continue }
            let place = plane(SIMD2(Float(index % sprite.width) + 0.45, Float(index / sprite.width) + 0.45)), ray = Ray(origin: SIMD3(place.x, place.y, 99), direction: SIMD3(0, 0, -1))
            var best: (hit: TileHit, mesh: Mesh)?
            for layer in project.layers { if let hit = layer.mesh.hit(ray), hit.distance < best?.hit.distance ?? .infinity { best = (hit, layer.mesh) } }
            #expect((best != nil) == (paint.owners[index] >= 0), "\(sample) \(index % sprite.width) \(index / sprite.width)")
            guard let best else { continue }
            let area = best.mesh.faces[best.hit.face].pixelArea
            // Somewhere on the tile that shows there is the color of the sprite.
            #expect((area.y..<area.maxY).contains { y in (area.x..<area.maxX).contains { sheet[$0, y] == paint.front[index] } }, "\(sample) \(index % sprite.width) \(index / sprite.width)")
        }
    }

    /// A picture where every letter is a part, and the bodies of all of them in Soft.
    private static func soft(_ rows: [String], depth: Int) throws -> [ModelLayer] {
        let rows = rows.map(Array.init), width = rows[0].count, letters = Set(rows.joined()).subtracting(["."]).sorted()
        let image = PixelImage(width: width, height: rows.count, pixels: rows.joined().map { $0 == "." ? .clear : RGBA(r: 90, g: 160, b: 80, a: 255) })
        let recipe = StudioRecipe(parts: letters.map { StudioPart(name: String($0), shape: .soft, depth: depth) }, owners: rows.joined().map { letters.firstIndex(of: $0) ?? -1 })
        return try project(try #require(StudioSprite(image)), recipe).layers
    }

    /// A circle becomes a ball, without a wall in the middle or any edges.
    @Test func softThingsAreRound() throws {
        let radius: Float = 10, rows = (0..<20).map { y in String((0..<20).map { x in hypot(Float(x) - 9.5, Float(y) - 9.5) < radius ? "a" : "." }) }
        let ball = try #require(try Self.soft(rows, depth: 20).first).mesh, bounds = try #require(ball.bounds), middle = (bounds.min + bounds.max) / 2
        #expect(ball.isClosed && ball.faces.allSatisfy { $0.isSmooth })
        #expect(ball.vertices.allSatisfy { abs(simd_distance($0.position, middle) - radius) < 0.8 })
        // All of them look away from the middle.
        let ways = zip(ball.vertices, ball.smoothNormals).map { dot(simd_normalize($0.position - middle), $1) }
        #expect(ways.min()! > 0.9 && ways.reduce(0, +) / Float(ways.count) > 0.99)
    }

    /// Where two parts touch, there is no gap between them. Both are round everywhere else.
    @Test func partsHoldOnToEachOther() throws {
        let layers = try Self.soft([".aaaa.", "aaaaaa", "aaaaaa", ".aaaa.", "..bb..", "..bb..", "..bb..", "..bb.."], depth: 4), (stone, staff) = (try #require(layers[0].mesh.bounds), try #require(layers[1].mesh.bounds))
        #expect(staff.max.y - stone.min.y > 0.5 && staff.max.y - stone.min.y < 1)
        #expect(abs(staff.min.y) < 0.2 && staff.max.x - staff.min.x < 2.4)
    }

    /// Sparks are as small from the side as from the front, but both legs are as thick as each other.
    @Test func smallPiecesAreThin() throws {
        func depths(_ rows: [String]) throws -> [Float] { try Self.soft(rows, depth: 6).map { let bounds = try #require($0.mesh.bounds); return bounds.max.z - bounds.min.z } }
        #expect(try depths(["a.......", "...aaaaa", "...aaaaa", "...aaaaa", "...aaaaa", "...aaaaa"]).sorted() == [2, 6])
        #expect(try depths(["aaa..aa", "aaa..aa", "aaa..aa", "aaa..aa"]) == [6, 6])
    }

    /// Nobody has eyes in the back of the head, also when the line around somebody stays.
    @Test(arguments: [StudioSample.hero, .slime], [false, true]) func nobodyHasAFaceBehind(_ sample: StudioSample, _ keepsOutline: Bool) throws {
        var (sprite, recipe, _) = try Self.recipe(sample)
        recipe.keepsOutline = keepsOutline
        let paint = StudioPaint(sprite, recipe), dark = RGBA(r: 0x23, g: 0x1B, b: 0x38, a: 255)
        // The line has the color of the eyes.
        let eyes = paint.front.indices.filter { paint.front[$0] == dark && !sprite.isLine[$0] }
        #expect(!eyes.isEmpty && eyes.allSatisfy { paint.back[$0] != dark })
        #expect(paint.back.count { $0 == dark } == paint.front.count { $0 == dark } - eyes.count)
    }

    /// The skeleton that a tap gives has everything that the sprite shows. The body from From Views has no legs.
    @Test(arguments: [(StudioSample.hero, SkeletonKind.person), (.knight, .person), (.fox, .animal)]) func partsMakeGoodSkeletons(_ sample: StudioSample, _ kind: SkeletonKind) throws {
        let (sprite, recipe, _) = try Self.recipe(sample), bones = Body.fitted(kind, try Self.project(sprite, recipe, pixelsPerUnit: 16)).bones.map(\.name)
        #expect(bones.count { $0.contains("Leg") } == (kind == .animal ? 4 : 2) && bones.contains("Head"))
        if kind == .person { #expect(bones.contains { $0.contains("Arm.L") } && bones.contains { $0.contains("Arm.R") }) }
    }

    // MARK: Draft

    @Test func everythingCanBeTakenBack() async throws {
        let draft = StudioDraft()
        #expect(draft.open(StudioSample.hero.image, name: "Hero"))
        let start = draft.recipe
        #expect(!draft.canUndo && draft.selection == nil && draft.tool == .select)
        draft.selection = draft.recipe.parts[0].id
        // A drag is one step.
        draft.beginChange()
        for depth in 11...14 { draft.update { $0.depth = depth } }
        draft.endChange()
        draft.update { $0.shape = .round }
        let changed = draft.recipe
        draft.undo()
        #expect(draft.part?.depth == 14 && draft.part?.shape == .block)
        draft.undo()
        #expect(draft.recipe == start && !draft.canUndo && draft.canRedo)
        draft.undo()
        draft.redo()
        draft.redo()
        #expect(draft.recipe == changed && !draft.canRedo)
        #expect(await draft.finished()?.layers.count == 6)
    }

    @Test func pixelsMoveFromPartToPart() throws {
        let draft = StudioDraft()
        draft.open(StudioSample.knight.image, name: "Knight")
        let (names, count) = (draft.recipe.parts.map(\.name), draft.recipe.owners.count { $0 >= 0 })
        // The grip goes to the arm with a tap, and back again.
        draft.selection = draft.recipe.parts[2].id
        let grip = PixelPoint(x: 23, y: 16)
        #expect(draft.part(at: grip) == draft.recipe.parts[5].id)
        draft.fill(at: grip)
        #expect(draft.part(at: grip) == draft.selection)
        draft.addPart()
        #expect(draft.tool == .draw && draft.part?.name == "Part 7")
        draft.fill(at: PixelPoint(x: 3, y: 15))
        #expect(draft.recipe.pixels(of: 6).count == 6)
        let cross = try #require(draft.selection)
        draft.remove(cross)
        #expect(draft.recipe.parts.map(\.name) == names && draft.recipe.owners.count { $0 >= 0 } == count)
        draft.join(draft.recipe.parts[5].id, with: draft.recipe.parts[2].id)
        #expect(draft.recipe.parts.count == 5 && draft.part?.name == "Arm")
        draft.joinAll()
        #expect(draft.recipe.parts.map(\.name) == ["Body"] && draft.part?.name == "Body" && draft.recipe.pixels(of: 0).count == count)
        draft.divideAgain()
        #expect(draft.recipe.parts.map(\.name) == names)
        // No name comes twice.
        draft.rename(draft.recipe.parts[4].id, "Part 7")
        draft.addPart()
        #expect(draft.part?.name == "Part 8")
        // Outside of the sprite there is nothing to take.
        draft.selection = draft.recipe.parts[0].id
        draft.fill(at: PixelPoint(x: -3, y: 400))
        #expect(draft.part(at: PixelPoint(x: 99, y: 0)) == nil)
    }
}
