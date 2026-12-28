import Foundation
import simd
import Testing
@testable import Tile3D

/// Bodies out of a single picture. How deep they are comes from what somebody chooses.
@MainActor struct BodyDepthTests {
    private static func model(_ image: PixelImage, _ options: BodyDepth = BodyDepth(), from side: ViewSide = .front, isTurned: Bool = false) -> CarvedModel {
        CarvedModel([side: .picture(image)], turned: [side: isTurned], depth: options, pixelsPerUnit: 1)
    }

    private static func disc(_ size: Int) -> PixelImage {
        var image = PixelImage(width: size, height: size)
        let middle = Float(size - 1) / 2
        for y in 0..<size { for x in 0..<size where hypot(Float(x) - middle, Float(y) - middle) < Float(size) / 2 { image[x, y] = .white } }
        return image
    }

    private static func depth(_ image: PixelImage, _ options: BodyDepth) -> Int? { model(image, options).depth }

    // MARK: Any picture

    /// Whatever the picture shows and somebody chooses, the body is closed, as large as the picture, as deep as they say, and has no corner in the middle
    /// of a side.
    @Test func anyPictureMakesAClosedBody() throws {
        var dice = Dice(7)
        for round in 0..<600 {
            let sheet = dice.sheet(), side = ViewSide.allCases[dice.roll(3)], kind = BodyDepth.Kind.allCases[dice.roll(3)]
            let options = BodyDepth(
                kind: kind, depth: dice.roll(4) == 0 ? nil : 1 + dice.roll(12), bevel: dice.roll(4), roundness: [0, 60, 100][dice.roll(3)], relief: dice.roll(2) == 0 ? 0 : dice.roll(5),
                isFlatBehind: dice.roll(2) == 0, isSmooth: dice.roll(2) == 0)
            let model = CarvedModel([side: .tiles(sheet, sheet.bounds)], turned: [side: side != .front && dice.roll(2) == 0], depth: options, pixelsPerUnit: 1), mesh = model.mesh
            guard let view = model.views[side] else { continue }
            let comment = Comment(rawValue: "round \(round), \(side), \(options)"), bounds = try #require(mesh.bounds), size = bounds.max - bounds.min, depth = try #require(model.depth)
            #expect(mesh.isClosed && mesh.strayCorners == 0 && mesh.volume > 0, comment)
            if !options.isSmooth { #expect(try abs(mesh.volume - Float(#require(model.body).count)) < 0.01, comment) }
            #expect(options.depth == nil || options.depth == depth, comment)

            let (width, height) = (Float(view.area.width), Float(view.area.height)), hidden = [2, 0, 1][side.rawValue]
            let seen = switch side {
            case .front: SIMD2(size.x, size.y)
            case .side: SIMD2(size.z, size.y)
            case .top: SIMD2(size.x, size.z)
            }
            #expect(simd_distance(seen, SIMD2(width, height)) < 0.001, comment)
            #expect(size[hidden] < Float(depth) + 0.001 && size[hidden] > 0.99, comment)
            // Dark pixels lie behind, and a rounded edge can leave nothing of the middle.
            if options.relief == 0, kind != .extrude || options.bevel == 0 { #expect(abs(size[hidden] - Float(depth)) < 0.001, comment) }
            // It stands on the floor, also when the picture was drawn from above.
            #expect(abs(bounds.min.y) < 0.001, comment)

            // Nobody sees a clear pixel, and no picture is squeezed into a part of one.
            for face in mesh.faces {
                let area = face.pixelArea, uv = face.uvBounds
                #expect((area.y..<area.maxY).allSatisfy { y in (area.x..<area.maxX).allSatisfy { sheet.composite[$0, y].a > 0 } }, comment)
                // Where two pixels only touch at a corner, each of them has two corners there.
                #expect(min(uv.max.x - uv.min.x, uv.max.y - uv.min.y) > (options.isSmooth ? 0.24 : 0.99), comment)
            }
        }
    }

    /// Whoever looks from where the picture was drawn sees exactly that, with steps and with slopes.
    @Test(arguments: ViewSide.allCases) func itLooksLikeThePicture(_ side: ViewSide) throws {
        for image in [SpriteTile.mushroom.image, SpriteTile.fish.image, SpriteSample.sword.image] {
            for (kind, isSmooth, isTurned) in BodyDepth.Kind.allCases.flatMap({ kind in [(kind, false, false), (kind, true, false), (kind, false, true), (kind, true, true)] }) where !isTurned || side != .front {
                let model = Self.model(image, BodyDepth(kind: kind, relief: 2, isSmooth: isSmooth), from: side, isTurned: isTurned)
                let view = try #require(model.views[side]), place = try #require(model.place(of: side)), sheet = try #require(model.sheets.first), width = Float(view.area.width), height = Float(view.area.height)
                #expect(model.mesh.isClosed && model.body?.missing(from: side) == nil)
                for pixel in PixelMask(view.area).points {
                    let u = Float(pixel.x - view.area.x) + 0.4, v = Float(pixel.y - view.area.y) + 0.45, across = isTurned ? width - u : u
                    let ray = switch side {
                    case .front: Ray(origin: SIMD3(place.low.x + u, place.high.y - v, 99), direction: SIMD3(0, 0, -1))
                    // It looks to the right, so whoever draws it stands on its left.
                    case .side: Ray(origin: SIMD3(isTurned ? 99 : -99, place.high.y - v, place.low.z + across), direction: SIMD3(isTurned ? -1 : 1, 0, 0))
                    case .top: Ray(origin: SIMD3(place.low.x + across, 99, place.low.z + (isTurned ? height - v : v)), direction: SIMD3(0, -1, 0))
                    }
                    let hit = model.mesh.hit(ray)
                    #expect((hit != nil) == (sheet.composite[pixel.x, pixel.y].a > 0), "\(kind) \(pixel)")
                    guard let hit else { continue }
                    #expect(hit.directness > 0 && model.mesh.faces[hit.face].pixelArea.contains(pixel.x, pixel.y), "\(kind) \(pixel)")
                }
            }
        }
    }

    // MARK: Shapes

    /// As long as nobody says how deep it should be, it suits the picture.
    @Test func theDepthSuitsThePicture() {
        let disc = Self.disc(12), bar = PixelImage(width: 20, height: 6, fill: .white), line = PixelImage(width: 1, height: 9, fill: .white)
        // The outline of a disc has corners, so the largest ball in it is a bit smaller.
        #expect(Self.depth(disc, BodyDepth(kind: .inflate)) == 11 && Self.depth(disc, BodyDepth(kind: .revolve)) == 12 && Self.depth(disc, BodyDepth(kind: .extrude)) == 3)
        // It is as thick as it is narrow, while a lathe makes it as thick as it is wide.
        #expect(Self.depth(bar, BodyDepth(kind: .inflate)) == 6 && Self.depth(bar, BodyDepth(kind: .revolve)) == 20 && Self.depth(bar, BodyDepth(kind: .extrude)) == 2)
        #expect(BodyDepth.Kind.allCases.allSatisfy { Self.depth(line, BodyDepth(kind: $0)) == 1 })
        // Half of it is enough when only the front is round.
        #expect(Self.depth(bar, BodyDepth(kind: .inflate, isFlatBehind: true)) == 3 && Self.depth(bar, BodyDepth(kind: .revolve, isFlatBehind: true)) == 10 && Self.depth(disc, BodyDepth(kind: .extrude, isFlatBehind: true)) == 3)
        #expect(Self.depth(disc, BodyDepth(depth: 0)) == 1 && Self.depth(disc, BodyDepth(depth: 9999)) == BodyDepth.deepest)
    }

    @Test func somethingRoundBecomesABall() throws {
        let ball: Float = 4 / 3 * .pi * 20 * 20 * 20
        for isSmooth in [false, true] {
            let volumes = [BodyDepth(kind: .inflate, depth: 40, isSmooth: isSmooth), BodyDepth(kind: .revolve, isSmooth: isSmooth)].map { Self.model(Self.disc(40), $0).mesh.volume / ball }
            #expect(volumes.allSatisfy { abs($0 - 1) < 0.07 }, "\(volumes)")
            let half = Self.model(Self.disc(40), BodyDepth(kind: .inflate, depth: 20, isFlatBehind: true, isSmooth: isSmooth)).mesh.volume / ball
            // Facets lie inside of what is round.
            #expect(abs(half - 0.5) < (isSmooth ? 0.05 : 0.03), "\(half)")
        }
    }

    /// Every row is a circle of its own.
    @Test func aLatheMakesACylinder() {
        let bar = PixelImage(width: 16, height: 5, fill: .white), cylinder: Float = .pi * 64 * 5
        for isSmooth in [false, true] {
            let mesh = Self.model(bar, BodyDepth(kind: .revolve, isSmooth: isSmooth)).mesh
            #expect(abs(mesh.volume / cylinder - 1) < 0.05, "\(mesh.volume) \(cylinder)")
        }
        // Two things beside each other are two circles.
        var two = PixelImage(width: 9, height: 2, fill: .white)
        for y in 0..<2 { two[4, y] = .clear }
        #expect(Self.depth(two, BodyDepth(kind: .revolve)) == 4)
    }

    @Test func somethingStraightHasStraightSides() {
        let bar = PixelImage(width: 10, height: 6, fill: .white)
        for isSmooth in [false, true] {
            let plain = Self.model(bar, BodyDepth(kind: .extrude, depth: 5, isSmooth: isSmooth)).mesh, round = Self.model(bar, BodyDepth(kind: .extrude, depth: 5, bevel: 2, isSmooth: isSmooth)).mesh
            #expect(plain.faces.count == 6 && abs(plain.volume - 300) < 0.01)
            #expect(round.volume < 290 && round.volume > 200, "\(round.volume)")
            // Without any roundness, the others have straight sides as well.
            for kind in [BodyDepth.Kind.inflate, .revolve] {
                #expect(abs(Self.model(bar, BodyDepth(kind: kind, depth: 5, roundness: 0, isSmooth: isSmooth)).mesh.volume - 300) < 0.01)
                let volumes = [0, 30, 70, 100].map { Self.model(bar, BodyDepth(kind: kind, depth: 6, roundness: $0, isSmooth: isSmooth)).mesh.volume }
                #expect(volumes == volumes.sorted(by: >) && volumes[0] > volumes[3] * 1.1, "\(volumes)")
            }
        }
    }

    /// A stem or a blade gets deeper like everything else.
    @Test func thinLinesAreAsDeepAsSomebodySays() throws {
        var flower = PixelImage(width: 5, height: 9)
        for y in 0..<5 { for x in 0..<5 { flower[x, y] = .white } }
        for y in 5..<9 { flower[2, y] = .white }
        for isSmooth in [false, true] {
            let line = try #require(Self.model(PixelImage(width: 1, height: 9, fill: .white), BodyDepth(depth: 6, isSmooth: isSmooth)).mesh.bounds)
            #expect(line.max.z - line.min.z == 6)
            let mesh = Self.model(flower, BodyDepth(depth: 20, isSmooth: isSmooth)).mesh, stem = mesh.vertices.filter { $0.position.y < 2 }.map(\.position.z)
            #expect(try #require(stem.max()) >= 1.5 && #require(stem.max()) <= 2.5, "\(stem)")
        }
    }

    /// Bright pixels come forward, on both sides, or only in front.
    @Test func brightPixelsComeForward() {
        var picture = PixelImage(width: 6, height: 3, fill: .white)
        for y in 0..<3 { for x in 0..<2 { (picture[x, y], picture[x + 2, y]) = (RGBA(r: 0, g: 0, b: 0, a: 255), RGBA(r: 128, g: 128, b: 128, a: 255)) } }
        func heights(_ options: BodyDepth) -> [Float] {
            let mesh = Self.model(picture, options).mesh
            return [0.8, 2.8, 4.8].flatMap { x in [1, -1].map { side in 50 - (mesh.hit(Ray(origin: SIMD3(x - 3, 1.5, side * 50), direction: SIMD3(0, 0, -side)))?.distance ?? 0) } }
        }
        #expect(heights(BodyDepth(kind: .extrude, depth: 8, relief: 2, isSmooth: false)) == [2, 2, 3, 3, 4, 4])
        #expect(heights(BodyDepth(kind: .extrude, depth: 8, relief: 2, isFlatBehind: true, isSmooth: false)) == [2, 4, 3, 4, 4, 4])
        #expect(heights(BodyDepth(kind: .extrude, depth: 8, isSmooth: false)) == [4, 4, 4, 4, 4, 4])
        // Nothing lies further behind than the body is deep, and something of it is always left.
        #expect(heights(BodyDepth(kind: .extrude, depth: 8, relief: 4, isSmooth: false)) == heights(BodyDepth(kind: .extrude, depth: 8, relief: 50, isSmooth: false)))
        #expect(heights(BodyDepth(kind: .extrude, depth: 2, relief: 99, isSmooth: false)).min()! >= 0 && Self.model(picture, BodyDepth(kind: .extrude, depth: 2, relief: 99, isSmooth: false)).mesh.isClosed)
        // One color has no dark pixels.
        #expect(Self.model(PixelImage(width: 4, height: 4, fill: RGBA(r: 20, g: 20, b: 20, a: 255)), BodyDepth(kind: .extrude, depth: 6, relief: 3, isSmooth: false)).mesh.volume == 96)
    }

    /// Something round has no sides that fall in another way than those across from them.
    @Test func slopesAreTheSameOnAllSides() throws {
        let mesh = Self.model(Self.disc(10), BodyDepth(isSmooth: true)).mesh
        var dice = Dice(7)
        for _ in 0..<300 {
            let x = Float(dice.roll(1000)) / 1000 * 4.9, y = Float(dice.roll(1000)) / 1000 * 4.9
            let heights = [(x, y), (-x, y), (x, -y), (-x, -y), (y, x), (-y, x)].flatMap { place in
                [1, -1].map { side in mesh.hit(Ray(origin: SIMD3(place.0, place.1 + 5, side * 50), direction: SIMD3(0, 0, -side))).map { 50 - $0.distance } }
            }
            let known = heights.compactMap { $0 }
            #expect(known.isEmpty || known.count == heights.count && known.max()! - known.min()! < 0.001, "\(x) \(y) \(heights)")
        }
    }

    /// Where two high pixels only touch at a corner, their sides have nothing to do with each other, however long the line is on which they meet.
    @Test func pixelsThatTouchAtACornerStayApart() {
        var picture = PixelImage(width: 2, height: 2, fill: .white)
        (picture[0, 0], picture[1, 1]) = (RGBA(r: 0, g: 0, b: 0, a: 255), .clear)
        for side in ViewSide.allCases {
            for (depth, relief) in [(8, 5), (8, 7), (12, 5), (3, 1)] {
                let mesh = Self.model(picture, BodyDepth(kind: .extrude, depth: depth, relief: relief, isFlatBehind: true, isSmooth: false), from: side).mesh
                #expect(mesh.isClosed && mesh.strayCorners == 0 && abs(mesh.volume - Float(3 * depth - relief)) < 0.01, "\(side) \(depth) \(relief)")
            }
        }
    }

    /// A photo has as many pixels as a whole scene has tiles. Several of them share a slope then, and only the outline stays as fine as it is.
    @Test func largePicturesHaveFewTiles() throws {
        var photo = PixelImage(width: 200, height: 120), dice = Dice(5)
        for y in 0..<120 { for x in 0..<200 where hypot(Float(x) - 99.5, (Float(y) - 59.5) * 1.6) < 95 { photo[x, y] = RGBA(r: UInt8(dice.roll(256)), g: UInt8(dice.roll(256)), b: UInt8(dice.roll(256)), a: 255) } }
        for isSmooth in [false, true] {
            for options in [BodyDepth(isSmooth: isSmooth), BodyDepth(kind: .extrude, depth: 30, relief: 20, isFlatBehind: true, isSmooth: isSmooth)] {
                let model = Self.model(photo, options), mesh = model.mesh, view = try #require(model.views[.front])
                #expect(mesh.isClosed && mesh.faces.count < 20_000, "\(options) \(mesh.faces.count)")
                for pixel in PixelMask(view.area).points where dice.roll(12) == 0 {
                    let ray = Ray(origin: SIMD3(Float(pixel.x - view.area.x - view.area.width / 2) + 0.4, Float(view.area.maxY - pixel.y) - 0.45, 999), direction: SIMD3(0, 0, -1))
                    #expect((mesh.hit(ray) != nil) == (model.sheets[0].composite[pixel.x, pixel.y].a > 0), "\(pixel)")
                }
            }
        }
        // Pixel art keeps every step.
        #expect(DepthField([Bool](repeating: true, count: 70 * 70), width: 70, brightness: [], options: BodyDepth()).grain == 1)
        #expect(DepthField([Bool](repeating: true, count: 256 * 256), width: 256, brightness: [], options: BodyDepth()).grain == 4)
    }

    // MARK: In the app

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test func theRoomStaysTheSame() {
        let car = ViewSample.car.images
        for depth in [1, 5, 12] {
            #expect(Self.model(car[.front]!, BodyDepth(depth: depth)).extent == SIMD3(12, 9, 12))
            #expect(Self.model(car[.side]!, BodyDepth(depth: depth), from: .side).extent == SIMD3(20, 9, 20))
            #expect(Self.model(car[.top]!, BodyDepth(depth: depth), from: .top).extent == SIMD3(12, 20, 20))
        }
        #expect(Self.model(car[.front]!, BodyDepth(depth: 40)).extent == SIMD3(12, 9, 40))
    }

    /// One tap on the sheet is enough. A second picture says more about the depth than anybody can choose.
    @Test func oneTileBecomesABody() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), sheet = editor.activeSheet!, draft = ViewsDraft(pixelsPerUnit: 16, depth: editor.bodyDepth)
        #expect(draft.single == nil)
        draft.choose(tiles: SpriteTile.mushroom.area, of: sheet)
        draft.goOn()
        try await wait { !draft.model.mesh.isEmpty }
        let view = try #require(draft.model.views[.front])
        #expect(draft.single == PixelSize(width: view.area.width, height: view.area.height) && draft.model.depth != nil)
        editor.inOneStep { editor.place(draft.model) }
        let object = editor.project.activeObject
        #expect(object.layers[0].mesh.isClosed && object.bounds!.min.y == 0 && object.layers[0].mesh.faces.allSatisfy { $0.sheet == sheet.id })
        editor.undo()
        #expect(editor.project.isSceneEmpty)

        // A tile without anything on it is no second picture.
        let empty = SpriteSample.empty.sheet, before = draft.model.revision
        draft.choose(tiles: PixelRect(x: 0, y: 0, width: 1, height: 1), of: empty)
        try await wait { draft.model.revision != before }
        #expect(draft.single != nil && draft.model.depth != nil)
        draft.choose(tiles: SpriteTile.bush.area, of: sheet)
        try await wait { draft.model.views.count == 2 }
        #expect(draft.single == nil && draft.model.depth == nil)
        draft.remove(.front)
        try await wait { draft.model.views.count == 1 }
        #expect(draft.single != nil && draft.model.depth != nil && draft.model.views[.side] != nil)
    }

    /// Somebody who drags a slider wants to see where it is now, and not all places where it has been.
    @Test func onlyTheLatestDepthCounts() async throws {
        let draft = ViewsDraft(pixelsPerUnit: 16)
        draft.choose(SpriteTile.roundBush.image)
        for depth in 1...40 { draft.depth.depth = depth }
        try await wait { draft.model.depth == 40 }
        var seen: Set<Revision> = []
        for depth in 1...40 {
            draft.depth.depth = depth
            if depth % 10 == 0 { await Task.yield() }
            seen.insert(draft.model.revision)
        }
        try await wait { draft.model.depth == 40 && !seen.contains(draft.model.revision) }
        #expect(seen.count < 20)
        // Nothing starts all over when it stays the same.
        let last = draft.model.revision
        draft.depth.depth = 40
        try await Task.sleep(for: .milliseconds(60))
        #expect(draft.model.revision == last)
    }

    /// A project remembers how the last picture became a body. Files from before know nothing of that.
    @Test func theChoiceIsRemembered() throws {
        let editor = Editor(document: ProjectDocument(project: .starter())), other = Editor(document: ProjectDocument(project: .starter()))
        #expect(editor.toolMemory.bodyDepth == nil)
        editor.bodyDepth = BodyDepth(kind: .revolve, depth: 40, bevel: 3, roundness: 60, relief: 20, isSmooth: true).forAnyPicture
        // The next picture may be a lot smaller.
        #expect(editor.bodyDepth == BodyDepth(kind: .revolve, roundness: 60, isSmooth: true))
        other.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        #expect(other.bodyDepth == editor.bodyDepth)
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(editor.toolMemory)) as? [String: Any])
        old["bodyDepth"] = nil
        other.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(other.bodyDepth == BodyDepth())
        // Steps were the rule for a while, so files from then say nothing about what somebody wants.
        old["bodyDepth"] = ["kind": "extrude", "bevel": 0, "roundness": 40, "relief": 0, "isFlatBehind": true, "isSmooth": false]
        other.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(other.bodyDepth == BodyDepth(kind: .extrude, roundness: 40, isFlatBehind: true, isSmooth: true))
        editor.bodyDepth.isSmooth = false
        other.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        #expect(!other.bodyDepth.isSmooth)
    }

    @Test func largePicturesTakeAMoment() {
        let image = Self.disc(256)
        for isSmooth in [false, true] {
            let start = ContinuousClock.now, model = Self.model(image, BodyDepth(isSmooth: isSmooth)), time = ContinuousClock.now - start
            print("DEPTH 256 pixels with \(isSmooth ? "slopes" : "steps") take \(time) and have \(model.mesh.faces.count) faces")
            #expect(model.mesh.isClosed && time < .seconds(4))
        }
    }
}
