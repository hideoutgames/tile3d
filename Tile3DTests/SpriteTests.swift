import Foundation
import simd
import Testing
@testable import Tile3D

/// Cutting pictures out and giving them some thickness.
struct SpriteTests {
    // MARK: Shape

    @Test(arguments: SpriteSample.allCases) func bodiesAreClosedAndHaveEveryPixel(_ sample: SpriteSample) {
        let mesh = sample.body(depth: 3)
        #expect(mesh.isClosed && mesh.isSound)
        #expect(abs(mesh.volume - Float(sample.pixelCount * 3)) < 1e-2)
        #expect(mesh.strayCorners == 0)
    }

    @Test(arguments: SpriteTile.allCases) func tilesOfARealSheetAreClosed(_ tile: SpriteTile) {
        let sheet = Sheet.tileSet, mesh = sheet.body(of: TileBrush(area: tile.area), depth: 0.125), pixels = sheet.composite.cropped(to: sheet.area(ofTiles: tile.area)).pixels.count { $0.a >= 128 }
        #expect(mesh.isClosed && mesh.strayCorners == 0)
        #expect(abs(mesh.volume * 4096 - Float(pixels * 2)) < 0.1)
    }

    /// Whatever somebody draws, nothing is open, no corner lies on somebody else's side, and no piece reaches over a clear pixel.
    @Test func anyPictureCanBeCutOut() {
        var seed: UInt64 = 7
        func random(_ count: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % count
        }
        for _ in 0..<600 {
            let density = 1 + random(9)
            var image = PixelImage(width: 1 + random(9), height: 1 + random(9))
            for y in 0..<image.height { for x in 0..<image.width where random(10) < density { image[x, y] = .black } }
            var sheet = Sheet(name: "", image: image, tileSize: 1)
            if random(3) == 0 {
                // A tile that moves keeps its pieces to itself.
                let place = PixelPoint(x: random(image.width), y: random(image.height))
                sheet.moving = [MovingTile(width: 1 + random(image.width - place.x), height: 1 + random(image.height - place.y), frames: [place])]
            }
            let flat = sheet.silhouette(of: image.bounds).flat(of: sheet.id, on: PicturePlane(origin: .zero, right: .right, down: -.up)), mesh = flat.thickened(Array(flat.faces.indices)) { $0 }
            #expect(mesh.isClosed && mesh.strayCorners == 0)
            #expect(abs(mesh.volume - Float(image.pixels.count { $0.a > 0 })) < 1e-2)
            for face in mesh.faces {
                let area = face.pixelArea
                #expect((area.y..<area.maxY).allSatisfy { y in (area.x..<area.maxX).allSatisfy { image[$0, y].a > 0 } })
                #expect(sheet.moving.allSatisfy { $0.area.intersection(area).isEmpty || $0.area.intersection(area) == area })
            }
        }
    }

    /// Every step of an outline needs a side of its own, and a corner of some piece in front and behind.
    @Test func piecesAreLargeAndFew() {
        #expect(SpriteSample.full.body().faces.count == 6)
        #expect(SpriteSample.dot.body().faces.count == 6)
        #expect(SpriteSample.ring.body().faces.count == 16)
        #expect(SpriteSample.dagger.body().faces.count <= 40)
        // Its outline has 74 sides, so front and back need at least 36 pieces each to reach all of their ends.
        #expect(SpriteSample.sword.body().faces.count <= 74 + 2 * 37)
    }

    /// Pixels that only touch at a corner stay one part, but no edge has more than two sides.
    @Test func touchingCornersHoldTogether() {
        let mesh = SpriteSample.diagonal.body()
        #expect(mesh.pieces.count == 1 && mesh.isClosed)
        #expect(mesh.faces.count == 4 * 6)
        #expect(SpriteSample.checkers.body().pieces.count == 1)
        // The letters stand on their own.
        #expect(SpriteSample.letters.body().pieces.count == 3)
    }

    @Test func anEmptyTileHasNoBody() { #expect(SpriteSample.empty.body().isEmpty) }

    // MARK: Picture

    /// The front shows every pixel where it is, and the back shows the same from behind.
    @Test(arguments: [SpriteSample.sword, .letters, .ring, .checkers]) func bothSidesShowThePicture(_ sample: SpriteSample) {
        let mesh = sample.body(), image = sample.image, height = Float(image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let place = SIMD3(Float(x) + 0.37, height - Float(y) - 0.41, 0)
                for (from, way) in [(Float(9), Float(-1)), (-9, 1)] {
                    let hit = mesh.hit(Ray(origin: place + SIMD3(0, 0, from), direction: SIMD3(0, 0, way)))
                    #expect((hit != nil) == (image[x, y].a > 0))
                    guard let hit else { continue }
                    let face = mesh.faces[hit.face]
                    #expect(mesh.normal(of: hit.face).z * way < -0.99)
                    // Every triangle lies the same way on the sheet as in space.
                    for corner in 0..<face.count { #expect(simd_distance(face.uv(at: corner), SIMD2(mesh.position(face[corner]).x, height - mesh.position(face[corner]).y)) < 1e-3) }
                }
            }
        }
    }

    /// A side that is five pixels long shows exactly those, stretched into the depth.
    @Test(arguments: [SpriteSample.sword, .letters, .ring, .checkers, .dot]) func sidesShowThePixelsAtTheEdge(_ sample: SpriteSample) {
        let mesh = sample.body(depth: 4), image = sample.image, height = Float(image.height), sides = mesh.faces.indices.filter { abs(mesh.normal(of: $0).z) < 0.5 }
        #expect(!sides.isEmpty)
        for side in sides {
            let face = mesh.faces[side], area = face.pixelArea, normal = mesh.normal(of: side), center = mesh.center(of: side)
            #expect(min(area.width, area.height) == 1)
            // The pixels right behind the side.
            let inside = center - normal * 0.5
            #expect(area.contains(Int(inside.x.rounded(.down)), Int((height - inside.y).rounded(.down))) || max(area.width, area.height) > 1)
            for corner in 0..<4 {
                let place = mesh.position(face[corner]) - normal * (mesh.position(face[corner]).z > 2 ? 0 : 1), uv = face.uv(at: corner)
                #expect(simd_distance(uv, SIMD2(place.x, height - place.y)) < 1e-3)
            }
            #expect((area.y..<area.maxY).allSatisfy { y in (area.x..<area.maxX).allSatisfy { image[$0, y].a > 0 && !image.contains($0 + Int(normal.x), y - Int(normal.y)) || image[$0 + Int(normal.x), y - Int(normal.y)].a == 0 } })
        }
    }

    /// Turned and mirrored tiles become the same body, seen the way the brush shows them.
    @Test func brushesTurnTheWholeBody() {
        let sheet = SpriteSample.sword.sheet, plain = sheet.body(of: TileBrush(), depth: 0.125)
        for step in 0..<8 {
            var brush = TileBrush()
            for _ in 0..<step % 4 { brush.turn() }
            if step > 3 { brush.flipHorizontally() }
            let mesh = sheet.body(of: brush, depth: 0.125)
            #expect(mesh.isClosed && abs(mesh.volume - plain.volume) < 1e-4 && mesh.faces.count == plain.faces.count)
            #expect(all(mesh.bounds!.min .> -1e-4) && all(mesh.bounds!.max .< 1.0001))
            // The front agrees with a tile that is drawn with the same brush.
            for face in mesh.faces.indices where mesh.normal(of: face).z > 0.5 {
                for corner in 0..<mesh.faces[face].count {
                    let place = mesh.position(mesh.faces[face][corner])
                    #expect(simd_distance(brush.pixel(cell: .zero, at: SIMD2(place.x, place.y), tileSize: 16), mesh.faces[face].uv(at: corner)) < 1e-2)
                }
            }
        }
    }

    /// Something that flickers is as large as all of its pictures together.
    @Test func movingTilesKeepMoving() {
        var image = PixelImage(width: 8, height: 4)
        for (x, y) in [(1, 3), (1, 2), (2, 3), (5, 3), (5, 2), (5, 1), (6, 3)] { image[x, y] = .white }
        var sheet = Sheet(name: "", image: image, tileSize: 4)
        sheet.moving = [MovingTile(width: 4, height: 4, frames: [PixelPoint(x: 0, y: 0), PixelPoint(x: 4, y: 0)])]
        let mesh = sheet.body(of: TileBrush(), depth: 0.25)
        #expect(mesh.isClosed && abs(mesh.volume * 64 - 4) < 1e-3)
        #expect(mesh.faces.allSatisfy { $0.pixelArea.intersection(sheet.moving[0].area) == $0.pixelArea })
    }

    /// See-through pixels are left out next to solid ones. When there is nothing else, they are what somebody has drawn.
    @Test func thinPixelsOnlyCountOnTheirOwn() {
        var image = PixelImage(width: 2, height: 1, fill: RGBA(r: 200, g: 220, b: 255, a: 90))
        #expect(Sheet(name: "", image: image, tileSize: 1).solidParts(of: image.bounds) == [1, 1])
        image[0, 0].a = 200
        #expect(Sheet(name: "", image: image, tileSize: 1).solidParts(of: image.bounds) == [1, 0])
    }

    /// Pieces are drawn as if there were no holes in their tile. The canvas has to notice when somebody erases one of their pixels.
    @Test @MainActor func erasedPixelsLeaveAHole() throws {
        let sheet = SpriteSample.dagger.sheet, renderer = try #require(Renderer.pictures), size = CGSize(width: 200, height: 200)
        var project = Project(layers: [ModelLayer(name: "", mesh: sheet.body(of: TileBrush(), depth: 0.125))], sheets: [sheet], palette: [])
        var camera = OrbitCamera(yaw: 0, pitch: 0)
        camera.frame((.zero, .one), space: 1.1, closest: 0.5)
        let pixel = PixelPoint(x: 7, y: 5), place = try #require(camera.project(SIMD3(7.5 / 16, 10.5 / 16, 0.125), in: size))
        func alpha() throws -> UInt8 { try #require(renderer.picture(of: Look.frame(project, camera), width: 200, height: 200))[Int(place.x), Int(place.y)].a }
        #expect(try alpha() == 255)
        for color in [RGBA.clear, .white, .clear] {
            project.sheets[0].layers[0].image[pixel.x, pixel.y] = color
            #expect(try alpha() == color.a)
        }
    }

    @Test func largePicturesTakeAMoment() {
        var seed: UInt64 = 7
        var noise = PixelImage(width: 256, height: 256)
        noise.edit { out in
            for index in out.indices {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                if seed >> 62 > 1 { out[index] = .black }
            }
        }
        let start = ContinuousClock.now, mesh = Sheet(name: "", image: noise, tileSize: 256).body(of: TileBrush(), depth: 1 / 128), time = ContinuousClock.now - start
        #expect(mesh.faces.count > 50_000)
        #expect(time < .seconds(2), "\(time)")
    }
}
