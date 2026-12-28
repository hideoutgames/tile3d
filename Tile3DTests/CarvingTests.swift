import Foundation
import simd
import Testing
@testable import Tile3D

/// Small things drawn from several sides.
enum ViewSample: String, CaseIterable, CustomStringConvertible {
    case car, robot, tower

    private static let carRows: [ViewSide: [String]] = [
        .front: [
            "..########..", ".#WWWWWWWW#.", ".#WWWWWWWW#.", "RRRRRRRRRRRR", "RYRRRRRRRRYR", "RRRKKKKKKRRR", "RRRRRRRRRRRR", "KKK......KKK", "KKK......KKK"
        ],
        // It looks to the right.
        .side: [
            ".....########.......", "....#WWW#WWWW#......", "...#WWWW#WWWWW#.....", "RRRRRRRRRRRRRRRRRRR.", "RRRRRRRRRRRRRRRRRRRY", "RRRKKKRRRRRRRRKKKRRR",
            "RRKKKKKRRRRRRKKKKKRR", "..KKKKK......KKKKK..", "...KKK........KKK..."
        ],
        // It looks down.
        .top: [
            ".RRRRRRRRRR.", "RRRRRRRRRRRR", "RRRRRRRRRRRR", "RWWWWWWWWWWR", "R##########R", "R##########R", "R##########R", "R##########R", "R##########R", "R##########R",
            "R##########R", "R##########R", "R##########R", "RWWWWWWWWWWR", "RWWWWWWWWWWR", "RRRRRRRRRRRR", "RRRRRRRRRRRR", "RRRRRRRRRRRR", "RYRRRRRRRRYR", ".RRRRRRRRRR."
        ]
    ]
    /// Two views have to do.
    private static let robotRows: [ViewSide: [String]] = [
        .front: ["..LLLLLL..", "..LKLLKL..", "..LLLLLL..", "....LL....", "##########", "#.######.#", "#.##YY##.#", "#.######.#", "..##..##..", "..##..##..", ".KKK..KKK."],
        .side: ["..LLLL.", "..LLLK.", "..LLLL.", "...LL..", "..####.", "..####.", "..####.", "..####.", "...##..", "...##..", "...KKKK"]
    ]
    /// The side is too short, and the top has a hole that nobody sees from anywhere else.
    private static let towerRows: [ViewSide: [String]] = [
        .front: ["..RR..", ".RRRR.", ".LLLL.", ".LKKL.", ".LLLL.", ".LLLL.", "LLLLLL", "LLKKLL", "LLKKLL"],
        .side: [".LLLL.", ".LKKL.", ".LLLL.", ".LLLL.", "LLLLLL", "LLLLLL", "LLLLLL"],
        .top: ["LLLLLL", "LRRRRL", "LR..RL", "LR..RL", "LRRRRL", "LLLLLL"]
    ]

    private var rows: [ViewSide: [String]] {
        switch self {
        case .car: Self.carRows
        case .robot: Self.robotRows
        case .tower: Self.towerRows
        }
    }

    var images: [ViewSide: PixelImage] { rows.mapValues(SpriteSample.image) }
    var sources: [ViewSide: ViewSource] { images.mapValues { .picture($0) } }
    var model: CarvedModel { CarvedModel(sources, turned: [:], pixelsPerUnit: 16) }
    var description: String { rawValue }
}

extension Dice {
    mutating func roll(_ count: Int) -> Int { roll(0...count - 1) }

    /// A small picture with holes and loose pixels.
    mutating func sheet() -> Sheet {
        let density = 4 + roll(6)
        var image = PixelImage(width: 2 + roll(7), height: 2 + roll(7))
        for y in 0..<image.height { for x in 0..<image.width where roll(10) < density { image[x, y] = RGBA(r: UInt8(x * 20), g: UInt8(y * 20), b: 9, a: 255) } }
        return Sheet(name: "", image: image, tileSize: 1)
    }
}

/// Bodies out of pictures from the front, the side and above.
@MainActor struct CarvingTests {
    /// Whatever the pictures show, the body is closed, has exactly the cells that all of them agree on, and no corner in the middle of a side.
    @Test func anyPicturesMakeAClosedBody() {
        var dice = Dice(7)
        for round in 0..<500 {
            var views: [ViewSide: ThingView] = [:], sheets: [ViewSide: Sheet] = [:]
            let skipped = [nil, .front, .side, .top][dice.roll(4)] as ViewSide?
            for side in ViewSide.allCases where side != skipped {
                sheets[side] = dice.sheet()
                views[side] = ThingView(sheets[side]!.bounds, of: sheets[side]!)
                if side != .front { views[side]?.isTurned = dice.roll(2) == 0 }
            }
            guard let body = CarvedBody(views) else { continue }
            for isSmooth in [false, true] {
                let mesh = body.mesh(pixelsPerUnit: 1, isSmooth: isSmooth)
                #expect(mesh.isClosed && mesh.strayCorners == 0, "round \(round) \(isSmooth)")
                // Slopes take away about as much as they add.
                if isSmooth { #expect(body.isEmpty || mesh.volume > 0, "round \(round)") } else { #expect(abs(mesh.volume - Float(body.count)) < 0.01, "round \(round)") }
                // Nobody sees a clear pixel, and no picture is squeezed into a part of one.
                for face in mesh.faces {
                    let area = face.pixelArea, bounds = face.uvBounds, image = sheets.values.first { $0.id == face.sheet }!.composite
                    #expect((area.y..<area.maxY).allSatisfy { y in (area.x..<area.maxX).allSatisfy { image[$0, y].a > 0 } })
                    #expect(min(bounds.max.x - bounds.min.x, bounds.max.y - bounds.min.y) > 0.99)
                }
            }
        }
    }

    /// Stairs in one of the pictures become a slope, and whoever looks at it sees the picture from there.
    @Test func stairsBecomeSlopes() throws {
        // A pyramid without its tip. Each side has a color of its own.
        func side(_ color: Character) -> PixelImage { SpriteSample.image((0..<6).map { row in (0..<14).map { abs(2 * $0 - 13) <= 2 * row + 3 ? String(color) : "." }.joined() }) }
        let model = CarvedModel([.front: .picture(side("R")), .side: .picture(side("L"))], turned: [:], pixelsPerUnit: 1), body = try #require(model.body), mesh = model.mesh
        #expect(mesh.isClosed && mesh.strayCorners == 0 && mesh.faces.count < body.mesh(pixelsPerUnit: 1).faces.count * 6)
        let red = try #require(model.views[.front]).sheet, colors = try #require(model.sheets.first { $0.id == red }).composite
        // The lowest step ends at the floor and goes straight up.
        for height: Float in [1.7, 2.7, 3.7, 4.7] {
            for (origin, way, isRed) in [(SIMD3<Float>(0.4, height, 50), SIMD3<Float>(0, 0, -1), true), (SIMD3(-0.4, height, -50), SIMD3(0, 0, 1), true), (SIMD3(50, height, 0.4), SIMD3(-1, 0, 0), false), (SIMD3(-50, height, -0.4), SIMD3(1, 0, 0), false)] {
                let hit = try #require(mesh.hit(Ray(origin: origin, direction: way))), normal = mesh.normal(of: hit.face), area = mesh.faces[hit.face].pixelArea
                // Half as steep as a wall, all the way up.
                #expect(normal.y > 0.6 && normal.y < 0.8 && dot(normal, way) < -0.6, "\(height) \(way) \(normal)")
                #expect((colors[area.x, area.y].r > colors[area.x, area.y].g) == isRed, "\(height) \(way)")
            }
        }
    }

    /// From each side, the body looks like the picture from there, as far as the others have something in the same place.
    @Test(arguments: ViewSample.allCases) func itLooksLikeThePictures(_ sample: ViewSample) throws {
        let model = sample.model, body = try #require(model.body), mesh = body.mesh(pixelsPerUnit: 1)
        #expect(mesh.isClosed && mesh.strayCorners == 0)
        for side in ViewSide.allCases {
            guard let view = model.views[side], let place = body.place(of: side) else { continue }
            let sheet = try #require(model.sheets.first { $0.id == view.sheet }), missing = body.missing(from: side), width = Float(view.area.width), height = Float(view.area.height)
            for pixel in PixelMask(view.area).points {
                let u = Float(pixel.x - view.area.x) + 0.4, v = Float(pixel.y - view.area.y) + 0.45, across = view.isTurned ? width - u : u, color = sheet.composite[pixel.x, pixel.y]
                let ray = switch side {
                case .front: Ray(origin: SIMD3(place.low.x + u, place.high.y - v, 99), direction: SIMD3(0, 0, -1))
                case .side: Ray(origin: SIMD3(99, place.high.y - v, place.low.z + across), direction: SIMD3(-1, 0, 0))
                case .top: Ray(origin: SIMD3(place.low.x + across, 99, place.low.z + (view.isTurned ? height - v : v)), direction: SIMD3(0, -1, 0))
                }
                let hit = mesh.hit(ray)
                #expect((hit != nil) == (color.a > 0 && missing?.contains(pixel.x, pixel.y) != true), "\(side) \(pixel)")
                guard let hit else { continue }
                let shown = mesh.faces[hit.face].pixelArea
                #expect(mesh.faces[hit.face].sheet == view.sheet && shown.contains(pixel.x, pixel.y))
            }
        }
    }

    /// Views of a different size meet in the middle and on the floor. What only one of them has is left out, and known.
    @Test func differentSizesMeetInTheMiddle() throws {
        let model = ViewSample.tower.model, body = try #require(model.body), bounds = try #require(body.mesh(pixelsPerUnit: 1).bounds)
        #expect(body.size == SIMD3(6, 9, 6))
        #expect(bounds.min == SIMD3(-3, 0, -3) && bounds.max == SIMD3(3, 7, 3))
        // The roof is higher than what the side knows of.
        let missing = try #require(body.missing(from: .front)), front = try #require(model.views[.front])
        #expect(missing.points.count == 6 && missing.points.allSatisfy { $0.y < front.area.y + 2 })
        #expect(body.missing(from: .side) == nil && body.missing(from: .top) == nil)
        // These pixels are red in the preview, and all others are not.
        let shown = try #require(model.picture(of: .front)), plain = ViewSample.tower.images[.front]!
        for y in 0..<9 { for x in 0..<6 where plain[x, y].a > 0 { #expect((shown[x, y] == plain[x, y]) == (y > 1)) } }
    }

    /// The front of a car is where the picture from the side has it, however the one from above lies.
    @Test func picturesFromAboveFindTheirWay() throws {
        var images = ViewSample.car.images
        let straight = ViewSample.car.model
        #expect(straight.views[.top]?.isTurned == false)
        images[.top] = images[.top]!.turned.turned
        let turned = CarvedModel(images.mapValues { .picture($0) }, turned: [:], pixelsPerUnit: 16)
        #expect(turned.views[.top]?.isTurned == true && turned.body?.count == straight.body?.count)
        // Whoever knows better decides.
        let forced = CarvedModel(images.mapValues { .picture($0) }, turned: [.top: false], pixelsPerUnit: 16)
        #expect(forced.views[.top]?.isTurned == false)
    }

    @Test func nothingComesOutOfNothing() {
        let empty = SpriteSample.empty.sheet, model = CarvedModel([.front: .tiles(empty, empty.bounds)], turned: [:], pixelsPerUnit: 16)
        #expect(ThingView(empty.bounds, of: empty) == nil)
        #expect(model.body == nil && model.depth == nil && model.mesh.isEmpty && model.picture(of: .front) == nil)
        #expect(CarvedModel().extent == SIMD3(repeating: 16) && CarvedModel().mesh.isEmpty)
    }

    /// Views that have nothing in common leave nothing.
    @Test func nothingMayBeLeft() throws {
        var low = PixelImage(width: 4, height: 8), high = low
        for x in 0..<4 { (low[x, 7], low[x, 0], high[x, 7]) = (.white, .clear, .white) }
        high[0, 6] = .white
        let fine = CarvedModel([.front: .picture(low), .side: .picture(high)], turned: [:], pixelsPerUnit: 16)
        #expect(fine.body?.count == 16)
        var left = PixelImage(width: 5, height: 1), right = left
        (left[0, 0], right[0, 0], right[4, 0]) = (.white, .white, .white)
        left = PixelImage(width: 3, height: 1, fill: .white)
        let gone = CarvedModel([.front: .picture(right), .top: .picture(left)], turned: [:], pixelsPerUnit: 16)
        #expect(gone.mesh.isEmpty && gone.body?.isEmpty == true && gone.body?.missing(from: .front)?.points.count == 2)
    }

    // MARK: In the app

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// Three taps on the sheet are enough, and the result is one step.
    @Test func tilesOfTheSheetBecomeABody() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), sheet = editor.activeSheet!, draft = ViewsDraft(pixelsPerUnit: 16)
        #expect(draft.side == .front)
        for (tile, next) in [(SpriteTile.mushroom, ViewSide.side), (.bush, .top), (.roundBush, .top)] {
            draft.choose(tiles: tile.area, of: sheet)
            draft.goOn()
            #expect(draft.side == next)
        }
        try await wait { draft.model.views.count == 3 }
        #expect(!draft.model.mesh.isEmpty && draft.model.sheets.map(\.id) == [sheet.id])
        editor.inOneStep { editor.place(draft.model) }
        let object = editor.project.activeObject
        #expect(object.layers[0].mesh.isClosed && object.bounds!.min.y == 0 && editor.modeling.selection.objects == [object.id])
        #expect(object.layers[0].mesh.faces.allSatisfy { $0.sheet == sheet.id } && editor.project.sheets.count == 1)
        editor.undo()
        #expect(editor.project.isSceneEmpty)
    }

    /// Pictures from elsewhere share a sheet, which comes along.
    @Test func picturesBringTheirSheet() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), before = editor.project.sheets.count, draft = ViewsDraft(pixelsPerUnit: 16)
        for side in ViewSide.allCases { draft.choose(ViewSample.car.images[side]!) }
        try await wait { draft.model.views.count == 3 }
        editor.inOneStep { editor.place(draft.model) }
        #expect(editor.project.sheets.count == before + 1 && editor.project.activeObject.layers[0].mesh.isClosed)
        editor.undo()
        #expect(editor.project.sheets.count == before)

        draft.turn(.side)
        try await wait { draft.model.views[.side]?.isTurned == true }
        // The picture from above follows, as long as nobody turns it.
        #expect(draft.model.views[.top]?.isTurned == true)
        draft.remove(.top)
        try await wait { draft.model.views.count == 2 }
        #expect(draft.side == .top && draft.model.views[.side]?.isTurned == true)
        draft.remove(.side)
        draft.choose(ViewSample.car.images[.side]!)
        try await wait { draft.model.views.count == 2 && draft.model.views[.side]?.isTurned == false }
    }

    /// A photo takes a moment, and somebody may have gone on to another side until it is there.
    @Test func picturesEndUpWhereTheyWereMeantToBe() async throws {
        let draft = ViewsDraft(pixelsPerUnit: 16), image = ViewSample.car.images[.front]!
        #expect(await ViewsDraft.picture(in: image.pngData)?.pixels == image.pixels)
        for data in [nil, Data(), Data([1, 2, 3])] { #expect(await ViewsDraft.picture(in: data) == nil) }
        draft.side = .top
        draft.choose(image, for: .front)
        try await wait { draft.model.views[.front] != nil }
        #expect(draft.side == .top && draft.model.views.count == 1)
        draft.choose(ViewSample.car.images[.top]!)
        #expect(draft.side == .side)
    }

    @Test func largePicturesAreMadeSmaller() {
        var image = PixelImage(width: 1000, height: 500)
        for y in 0..<500 { for x in 0..<1000 where x > 500 { image[x, y] = .white } }
        let small = image.reduced(to: 256)
        #expect(small.width == 256 && small.height == 128 && small[100, 60].a == 0 && small[200, 60] == .white)
        #expect(SpriteSample.sword.image.reduced(to: 256).pixels == SpriteSample.sword.image.pixels)
    }

    @Test func largeBodiesTakeAMoment() throws {
        var image = PixelImage(width: 128, height: 128)
        for y in 0..<128 { for x in 0..<128 where hypot(Float(x) - 63.5, Float(y) - 63.5) < 64 { image[x, y] = .white } }
        for isSmooth in [false, true] {
            let start = ContinuousClock.now, model = CarvedModel([.front: .picture(image), .side: .picture(image), .top: .picture(image)], turned: [:], depth: BodyDepth(isSmooth: isSmooth), pixelsPerUnit: 16), time = ContinuousClock.now - start
            print("CARVE 128 pixels in every direction take \(time) with \(isSmooth ? "slopes" : "steps") and have \(model.mesh.faces.count) faces")
            #expect(model.mesh.isClosed && time < .seconds(4))
        }
    }
}
