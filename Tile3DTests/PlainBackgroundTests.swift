import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import UniformTypeIdentifiers
@testable import Tile3D

extension PixelImage {
    /// The picture on paper of one color, with some room around it.
    func on(_ paper: RGBA, margin: Int = 0) -> PixelImage {
        var image = PixelImage(width: width + 2 * margin, height: height + 2 * margin, fill: paper)
        image.stamp(self, x: margin, y: margin)
        return image
    }

    /// The same picture without any hue.
    var gray: PixelImage {
        PixelImage(width: width, height: height, pixels: pixels.map { color in
            let light = UInt8((Double(color.r) * 0.299 + Double(color.g) * 0.587 + Double(color.b) * 0.114).rounded())
            return RGBA(r: light, g: light, b: light, a: color.a)
        })
    }

    /// What is left when the paper goes away wherever the edge leads to it, one fill after the other.
    func cutOut(of paper: RGBA) -> PixelImage {
        var image = self
        for point in PixelMask(bounds).points where (point.x == 0 || point.y == 0 || point.x == width - 1 || point.y == height - 1) && image[point.x, point.y] == paper {
            if let mask = PixelMask(connectedTo: point, of: image, in: PixelRegion(area: bounds)) { image.clear(mask) }
        }
        return image
    }

    /// As large as somebody wants it, with soft edges on white, and written as a photo.
    func photo(size: Int, quality: Double) throws -> PixelImage {
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(RGBA.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: CGFloat(size) / 10, dy: CGFloat(size) / 10))
        let data = NSMutableData(), target = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        return try #require(PixelImage(data: data as Data))
    }
}

/// Things on paper of one color, which are as good as things with clear pixels around them.
@MainActor struct PlainBackgroundTests {
    private static let papers: [RGBA] = [.white, .black, RGBA(r: 255, g: 0, b: 255, a: 255), RGBA(r: 95, g: 205, b: 228, a: 255)]
    private static let sprites = SpriteTile.allCases.map { ($0.rawValue, $0.image) } + [SpriteSample.sword, .dagger, .letters, .dot, .diagonal, .checkers, .ring].map { ($0.rawValue, $0.image) }
        + ViewSample.allCases.flatMap { sample in sample.images.map { ("\(sample) \($0)", $1) } }

    private static func model(_ image: PixelImage, isCutOut: Bool? = nil) -> CarvedModel {
        CarvedModel([.front: .picture(image)], turned: [:], cutOut: isCutOut.map { [.front: $0] } ?? [:], depth: BodyDepth(isSmooth: false), pixelsPerUnit: 1)
    }

    private static func isSame(_ a: CarvedModel, _ b: CarvedModel) -> Bool {
        a.views.mapValues(\.parts) == b.views.mapValues(\.parts) && a.views.mapValues(\.isTurned) == b.views.mapValues(\.isTurned) && a.body?.count == b.body?.count && a.depth == b.depth
            && a.mesh.faces.count == b.mesh.faces.count && a.mesh.bounds?.min == b.mesh.bounds?.min && a.mesh.bounds?.max == b.mesh.bounds?.max
    }

    // MARK: Pictures

    @Test func paperIsAsGoodAsClearPixels() {
        for (name, image) in Self.sprites {
            for paper in Self.papers {
                let picture = image.on(paper, margin: 3), model = Self.model(picture, isCutOut: true), clear = Self.model(picture.cutOut(of: paper)), comment = Comment(rawValue: "\(name) on \(paper.hex)")
                #expect(model.backgrounds == [.front: true] && clear.backgrounds.isEmpty, comment)
                #expect(Self.isSame(model, clear) && model.sheets[0].composite.pixels == clear.sheets[0].composite.pixels, comment)
                #expect(model.mesh.isClosed && model.mesh.strayCorners == 0, comment)
                // Several things beside each other could just as well be a pattern, so nobody cuts them out without being asked.
                #expect(Self.model(picture).backgrounds == [.front: !["vines", "wheat", "letters"].contains(name)], comment)
            }
        }
    }

    /// Without any hue, every outline is a mix of the paper and of something inside. That does not make it a soft edge.
    @Test func grayOutlinesStay() {
        for tile in SpriteTile.allCases {
            for light in [UInt8(255), 0, 128] {
                let paper = RGBA(r: light, g: light, b: light, a: 255), picture = tile.image.gray.on(paper, margin: 3)
                #expect(PlainBackground(of: picture)?.cut(from: picture).pixels == picture.cutOut(of: paper).pixels, "\(tile) on \(light)")
            }
        }
    }

    /// An icon has few colors as well, but its edge is soft. All that is left is what it was drawn with. Smaller ones could just as well be pixel art.
    @Test(arguments: [48, 96, 200]) func iconsGetAHardEdge(size: Int) throws {
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(RGBA.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(RGBA(r: 224, g: 64, b: 64, a: 255).cgColor)
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: CGFloat(size) / 8, dy: CGFloat(size) / 8))
        let picture = PixelImage(try #require(context.makeImage())), shown = try #require(Self.model(picture).picture(of: .front)), left = shown.pixels.filter { $0.a > 0 }
        #expect(Set(picture.pixels).count > 8 && Set(left) == [RGBA(r: 224, g: 64, b: 64, a: 255)])
        #expect(abs(Float(left.count) / (.pi * Float(size * size) * 9 / 64) - 1) < 5 / Float(size), "\(left.count)")
    }

    @Test func anyPictureOnPaperIsCutOut() {
        var dice = Dice(11)
        for round in 0..<300 {
            let paper = Self.papers[dice.roll(4)], picture = dice.sheet().composite.on(paper, margin: dice.roll(4)), clear = picture.cutOut(of: paper)
            guard let found = PlainBackground(of: picture), clear.pixels.contains(where: { $0.a > 0 }), picture.pixels[found.pixels.firstIndex(of: true)!] == paper else { continue }
            #expect(found.cut(from: picture).pixels == clear.pixels, "round \(round)")
        }
    }

    /// White eyes stay on something that stands on white, also when the outline around them only hangs together at its corners.
    @Test func whatIsInsideStays() throws {
        for rows in [["RRRRR", "R...R", "R...R", "RRRRR"], ["..R..", ".R.R.", "R...R", ".R.R.", "..R.."]] {
            let picture = SpriteSample.image(rows).on(.white, margin: 4), model = Self.model(picture), shown = try #require(model.picture(of: .front))
            #expect(model.backgrounds == [.front: true] && shown[2, 2] == .white && model.mesh.isClosed)
            #expect(shown[0, 0].a == (rows[0].first == "R" ? 255 : 0))
        }
    }

    /// Pictures with clear pixels stay exactly as they are, whatever else is plain on them.
    @Test func clearPixelsAreEnough() {
        for (name, image) in Self.sprites { #expect(PlainBackground(of: image) == nil, "\(name)") }
        var picture = SpriteTile.mushroom.image.on(.white, margin: 4)
        picture[0, 0] = .clear
        #expect(Self.model(picture).backgrounds.isEmpty && Self.model(picture, isCutOut: true).backgrounds.isEmpty)
    }

    /// Something that was made larger and saved as a photo has neither a sharp edge nor pure white around it.
    @Test(arguments: [64, 180, 256]) func photosLoseThePaleLine(size: Int) throws {
        for tile in [SpriteTile.tulip, .roundBush, .sunflower, .mushroom] {
            for quality in [0.4, 0.8] {
                let model = Self.model(try tile.image.photo(size: size, quality: quality)), comment = Comment(rawValue: "\(tile) \(size) \(quality)")
                let view = try #require(model.views[.front]), shown = try #require(model.picture(of: .front)), scale = Float(size) / 20
                #expect(model.backgrounds == [.front: true] && model.mesh.isClosed, comment)
                // About as large as the sprite.
                let sprite = try #require(ThingView(PixelRect(x: 0, y: 0, width: 16, height: 16), of: Sheet(name: "", image: tile.image, tileSize: 16))).area
                #expect(abs(Float(view.area.width) - Float(sprite.width) * scale) <= scale + 2 && abs(Float(view.area.height) - Float(sprite.height) * scale) <= scale + 2, comment)
                // Its sides show what is at the outline, and that must not be the paper.
                let outline = PixelMask(shown.bounds).points.filter { point in
                    shown[point.x, point.y].a > 0 && [(-1, 0), (1, 0), (0, -1), (0, 1)].contains { shown[point.x + $0.0, point.y + $0.1].a == 0 }
                }
                let pale = outline.count { simd_distance(shown[$0.x, $0.y].vector.xyz, SIMD3(repeating: 1)) < 0.2 }
                #expect(pale * (size < 100 ? 12 : 40) <= outline.count, "\(comment) \(pale) of \(outline.count)")
            }
        }
    }

    // MARK: Tiles

    /// All sprites on one sheet, five beside each other.
    private static func sheet(on paper: RGBA) -> (sheet: Sheet, tiles: [(tile: SpriteTile, area: PixelRect)]) {
        let tiles = SpriteTile.allCases.filter { $0.area.height == 1 }, places = tiles.indices.map { PixelRect(x: $0 % 5 * 16, y: $0 / 5 * 16, width: 16, height: 16) }
        var image = PixelImage(width: 80, height: (tiles.count + 4) / 5 * 16, fill: paper)
        for (tile, place) in zip(tiles, places) { image.stamp(tile.image, x: place.x, y: place.y) }
        return (Sheet(name: "", image: image, tileSize: 16), Array(zip(tiles, places)))
    }

    /// What goes all around a sheet is the background of all its tiles, however little of it their own edge shows. The sheet itself never changes.
    @Test func sheetsOfSpritesKnowTheirPaper() throws {
        for paper in [RGBA.white, RGBA(r: 255, g: 0, b: 255, a: 255)] {
            let (sheet, tiles) = Self.sheet(on: paper), pixels = sheet.composite.pixels
            for (tile, area) in tiles {
                let model = CarvedModel([.front: .tiles(sheet, area)], turned: [:], depth: BodyDepth(isSmooth: false), pixelsPerUnit: 1), picture = sheet.composite.cropped(to: area).cutOut(of: paper), clear = Self.model(picture)
                #expect(model.backgrounds == [.front: true] && Self.isSame(model, clear) && model.mesh.isClosed, "\(tile)")
                #expect(model.sheets.map(\.id) == [sheet.id] && model.sheets[0].composite.pixels == pixels, "\(tile)")
                #expect(model.picture(of: .front)?.pixels == clear.picture(of: .front)?.pixels, "\(tile)")
                let whole = CarvedModel([.front: .tiles(sheet, area)], turned: [:], cutOut: [.front: false], pixelsPerUnit: 1)
                #expect(whole.views[.front]?.area == area && whole.backgrounds == [.front: false] && whole.picture(of: .front)?.pixels == sheet.composite.cropped(to: area).pixels, "\(tile)")
            }
        }
    }

    /// Ground, walls and crates are plain at their edge as well.
    @Test func wholeTilesStayWhole() throws {
        for sheet in [.tileSet] + BuiltInSheet.allCases.compactMap({ $0.open() }) {
            for y in 0..<sheet.rows { for x in 0..<sheet.columns { #expect(ViewSource.tiles(sheet, sheet.area(ofTile: PixelPoint(x: x, y: y))).background == nil, "\(sheet.name) \(x) \(y)") } }
        }
        // On their own, they only give it away when somebody asks for that: grass, snow, sand, water, stone, a crate, earth, bricks, boards, ore and ice.
        for (x, y) in [(0, 0), (1, 0), (2, 0), (3, 0), (4, 0), (6, 0), (0, 2), (4, 4), (5, 4), (4, 10), (4, 13)] {
            #expect(Self.model(Sheet.tileSet.composite.cropped(to: Sheet.tileSet.area(ofTile: PixelPoint(x: x, y: y)))).backgrounds[.front] != true, "\(x) \(y)")
        }
        // The first three rows of the set have no clear pixels. A sprite on paper is the only one of its kind there, but somebody can still cut it out.
        var ground = Sheet.tileSet.composite.cropped(to: PixelRect(x: 0, y: 0, width: 128, height: 48))
        ground.stamp(SpriteTile.mushroom.image.on(.white), x: 32, y: 16)
        let source = ViewSource.tiles(Sheet(name: "", image: ground, tileSize: 16), PixelRect(x: 32, y: 16, width: 16, height: 16)), clear = Self.model(SpriteTile.mushroom.image.on(.white).cutOut(of: .white))
        #expect(CarvedModel([.front: source], turned: [:], pixelsPerUnit: 1).backgrounds == [.front: false])
        #expect(Self.isSame(CarvedModel([.front: source], turned: [:], cutOut: [.front: true], depth: BodyDepth(isSmooth: false), pixelsPerUnit: 1), clear))
    }

    /// An outline is thin and darker than what it goes around. Paper can be thin as well, but it is bright.
    @Test func outlinesAreNoPaper() {
        for size in [16, 32, 64, 128] {
            let thin = max(size / 16, 1), dark = RGBA(r: 60, g: 35, b: 30, a: 255), wood = RGBA(r: 190, g: 130, b: 80, a: 255), box = PixelImage(width: size - 2 * thin, height: size - 2 * thin, fill: wood)
            #expect(PlainBackground(of: box.on(dark, margin: thin)) == nil && PlainBackground(of: PixelImage(width: size, height: size, fill: wood)) == nil, "\(size)")
            #expect(PlainBackground(of: box.on(.white, margin: thin))?.isLikely == true && PlainBackground(of: box.on(dark, margin: size / 4))?.isLikely == true, "\(size)")
        }
    }

    /// The other pictures of something that moves may show it where the first one is plain.
    @Test func movingTilesStayWhole() {
        var (sheet, tiles) = Self.sheet(on: .white)
        sheet.moving = [MovingTile(width: 16, height: 16, frames: [PixelPoint(x: tiles[0].area.x, y: tiles[0].area.y), PixelPoint(x: tiles[1].area.x, y: tiles[1].area.y)])]
        #expect(ViewSource.tiles(sheet, tiles[0].area).background == nil && ViewSource.tiles(sheet, tiles[2].area).background?.isLikely == true)
    }

    // MARK: In the app

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// A guess can be wrong, so the picture has a switch for it. It is only for this picture.
    @Test func somebodyCanKeepThePaper() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), draft = ViewsDraft(pixelsPerUnit: 16, depth: BodyDepth(isSmooth: false)), picture = SpriteTile.mushroom.image.on(.white, margin: 4), clear = Self.model(picture.cutOut(of: .white))
        draft.choose(picture)
        try await wait { draft.model.backgrounds == [.front: true] }
        #expect(draft.single == clear.views[.front].map { PixelSize(width: $0.area.width, height: $0.area.height) } && draft.model.depth == clear.depth)
        draft.switchBackground(.front)
        try await wait { draft.model.backgrounds == [.front: false] }
        #expect(draft.single == PixelSize(width: 24, height: 24) && draft.model.body.map { $0.count > 24 * 24 } == true && draft.model.picture(of: .front)?.pixels == picture.pixels)
        // Three quick taps are as good as one.
        for _ in 0..<3 { draft.switchBackground(.front) }
        try await wait { draft.model.backgrounds == [.front: true] }
        editor.inOneStep { editor.place(draft.model) }
        let sheet = try #require(editor.project.sheets.last), corner = sheet.composite[0, 0]
        #expect(editor.project.sheets.count == 2 && corner.a == 0 && editor.project.activeObject.layers[0].mesh.isClosed)
        editor.undo()
        #expect(editor.project.sheets.count == 1 && editor.project.isSceneEmpty)

        draft.switchBackground(.front)
        try await wait { draft.model.backgrounds == [.front: false] }
        draft.choose(picture, for: .front)
        try await wait { draft.model.backgrounds == [.front: true] }
        // One with clear pixels has nothing to switch.
        draft.choose(SpriteTile.mushroom.image, for: .front)
        try await wait { draft.model.backgrounds.isEmpty }
        draft.switchBackground(.front)
        draft.depth.depth = 7
        try await wait { draft.model.depth == 7 }
        #expect(draft.model.backgrounds.isEmpty && draft.model.views.count == 1)
    }

    /// Two or three pictures on paper agree on the same body as those with clear pixels, and the one from above finds its way as well.
    @Test(arguments: ViewSample.allCases) func severalPicturesOnPaper(_ sample: ViewSample) {
        for isUpsideDown in [false, true] {
            var images = sample.images.mapValues { $0.on(.white, margin: 3) }
            if isUpsideDown { images[.top] = images[.top]?.turned.turned }
            let model = CarvedModel(images.mapValues { .picture($0) }, turned: [:], pixelsPerUnit: 16), clear = CarvedModel(images.mapValues { .picture($0.cutOut(of: .white)) }, turned: [:], pixelsPerUnit: 16)
            #expect(model.backgrounds == images.mapValues { _ in true } && Self.isSame(model, clear) && model.mesh.isClosed)
            for side in ViewSide.allCases { #expect(model.picture(of: side)?.pixels == clear.picture(of: side)?.pixels, "\(side)") }
        }
    }

    @Test func largePicturesTakeNoTime() throws {
        let photo = try SpriteTile.mushroom.image.photo(size: 256, quality: 0.8), start = ContinuousClock.now
        for _ in 0..<10 { #expect(PlainBackground(of: photo)?.isLikely == true) }
        let time = (ContinuousClock.now - start) / 10
        print("PAPER 256 pixels take \(time)")
        #expect(time < .milliseconds(100))
    }
}
