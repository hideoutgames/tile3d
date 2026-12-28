import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Enlarged pixel art gets its real pixels back.
@MainActor struct PixelLatticeTests {
    private static let sprites = SpriteTile.allCases.map { ($0.rawValue, $0.image) } + StudioSample.allCases.map { ($0.rawValue, $0.image) } + [SpriteSample.sword, .dagger].map { ($0.rawValue, $0.image) }

    /// How many pixels have another color than before.
    private static func mistakes(_ image: PixelImage, _ real: PixelImage) -> Int {
        guard image.width == real.width, image.height == real.height else { return .max }
        return zip(image.pixels, real.pixels).count { simd_distance($0.vector, $1.vector) > 0.12 && ($0.a > 127 || $1.a > 127) }
    }

    /// As large as somebody wants it, with hard pixels, and without a part of the first ones.
    private static func cropped(_ image: PixelImage, scale: Double, left: Double, top: Double) -> PixelImage {
        let width = Int(Double(image.width) * scale - left), height = Int(Double(image.height) * scale - top)
        return PixelImage(width: width, height: height, pixels: (0..<width * height).map { image[Int((Double($0 % width) + 0.5 + left) / scale), Int((Double($0 / width) + 0.5 + top) / scale)] })
    }

    /// Soft edges and the noise of a photo do not matter, and neither does how large it was made.
    @Test(arguments: [200, 333, 600]) func photosOfPixelArt(size: Int) throws {
        // The photo has a tenth of its size around the sprite on each side.
        for (name, sprite) in Self.sprites where sprite.width == sprite.height && sprite.width % 8 == 0 {
            let real = sprite.on(.white, margin: sprite.width / 8)
            for quality in [0.6, 0.9] {
                let found = try sprite.photo(size: size, quality: quality).withRealPixels
                #expect(Self.mistakes(found, real) <= real.pixels.count / 50, "\(name) \(size) \(quality) \(found.width) \(Self.mistakes(found, real))")
                // Nothing is a bit different any more, so a background is plain again.
                #expect(Set(found.pixels).count <= Set(real.pixels).count + 4, "\(name) \(size) \(quality) \(Set(found.pixels).count)")
            }
        }
    }

    /// A screenshot has any scale, and begins somewhere.
    @Test(arguments: [2.4, 3.3, 6.7, 11.5]) func screenshots(scale: Double) {
        for (name, sprite) in Self.sprites {
            let real = sprite.on(RGBA(r: 40, g: 60, b: 90, a: 255), margin: 2), found = Self.cropped(real, scale: scale, left: scale * 0.3, top: scale * 0.15).withRealPixels
            #expect(Self.mistakes(found, real) == 0, "\(name) \(found.width) of \(real.width)")
        }
    }

    /// What is as large as it was drawn stays that way, pixel by pixel.
    @Test func realPixelArtStays() {
        let sheet = Sheet.tileSet.composite, parts = [(0, 0, 128, 128), (0, 128, 128, 128), (0, 256, 64, 64), (64, 200, 48, 80)].map { sheet.cropped(to: PixelRect(x: $0, y: $1, width: $2, height: $3)) }
        for image in Self.sprites.map(\.1) + Self.sprites.map({ $0.1.on(.white, margin: 3) }) + parts + ViewSample.allCases.flatMap(\.images.values) {
            #expect(image.withRealPixels.pixels == image.pixels)
        }
    }

    /// A drawing with smooth lines has no pixels, so it gets as many as suit a body.
    @Test func drawingsGetPixels() throws {
        let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (index, hue) in stride(from: 0.0, to: 1, by: 0.12).enumerated() {
            context.setFillColor(CGColor(srgbRed: hue, green: 1 - hue, blue: 0.4 + hue / 2, alpha: 1))
            context.fillEllipse(in: CGRect(x: 40 + 31.7 * Double(index), y: 30 + 17.3 * Double(index), width: 120 - 7 * Double(index), height: 90 - 3 * Double(index)))
        }
        // Enough colors that nobody takes it for pixel art.
        var drawing = PixelImage(try #require(context.makeImage()))
        drawing.edit { pixels in for index in pixels.indices where pixels[index].a > 0 { pixels[index].b = UInt8(min(Int(pixels[index].b) + index / 2000, 255)) } }
        let loose = LoosePicture(drawing)
        #expect(loose.image.width == 48 && loose.image.height == 36 && loose.count == 48)
        #expect(loose.choices == 8...256)
        #expect(loose.image(with: 100).width == 100 && loose.image(with: nil).pixels == loose.image.pixels)
        // Every pixel is there or not, although the drawing has soft edges.
        #expect(loose.image.pixels.count { $0.a > 20 && $0.a < 235 } * 50 < loose.image.pixels.count)
        // A sprite is what it is, and nobody has to choose.
        #expect(LoosePicture(SpriteTile.mushroom.image).choices == nil && LoosePicture(SpriteTile.mushroom.image).image.pixels == SpriteTile.mushroom.image.pixels)
    }

    /// Something with only a few rows, such as the colors of a palette, is a picture as well.
    @Test(arguments: [PixelSize(width: 1, height: 1), PixelSize(width: 256, height: 1), PixelSize(width: 1, height: 3000), PixelSize(width: 4000, height: 7), PixelSize(width: 3, height: 900)]) func thinPictures(size: PixelSize) {
        var dice = Dice(2), image = PixelImage(width: size.width, height: size.height)
        image.edit { pixels in for index in pixels.indices { pixels[index] = RGBA(r: UInt8(dice.roll(256)), g: UInt8(dice.roll(256)), b: UInt8(dice.roll(256)), a: 255) } }
        #expect(image.withRealPixels.pixels == image.pixels)
        let loose = LoosePicture(image)
        for picture in [loose.image, loose.image(with: 8), loose.image(with: 200), image.halved(below: 100)] { #expect(picture.width > 0 && picture.height > 0 && picture.pixels.count == picture.width * picture.height && picture.pixels[0].a == 255) }
        #expect(!CarvedModel([.front: .picture(loose.image)], turned: [:], pixelsPerUnit: 16).mesh.faces.isEmpty)
    }

    // MARK: In the app

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// A photo of a sprite makes the same body as the sprite. Whoever wants more or fewer pixels says so, and it stays as deep compared to its size.
    @Test func thePixelsCanBeChosen() async throws {
        let sprite = SpriteTile.sunflower.image, draft = ViewsDraft(pixelsPerUnit: 16)
        draft.choose(try sprite.photo(size: 600, quality: 0.8))
        try await wait { draft.single != nil }
        let real = CarvedModel([.front: .picture(sprite)], turned: [:], pixelsPerUnit: 16)
        #expect(draft.pixels == 20 && draft.model.views[.front]?.parts == real.views[.front]?.parts && draft.model.depth == real.depth)
        #expect(draft.model.mesh.faces.count == real.mesh.faces.count)

        draft.depth.depth = 10
        for count in [21, 30, 33, 40] { draft.draw(with: count) }
        #expect(draft.pixels == 40 && draft.depth.depth == 20)
        try await wait { draft.model.depth == 20 }
        #expect(try #require(draft.single).height == 2 * real.views[.front]!.area.height)
        draft.draw(with: 20)
        #expect(draft.depth.depth == 10)

        // Tiles and small sprites have the pixels that they have, and with a second picture there is nothing to choose any more.
        draft.choose(SpriteTile.fern.image, for: .side)
        try await wait { draft.model.views.count == 2 }
        #expect(draft.pixels == nil)
        draft.remove(.front)
        #expect(draft.pixels == nil)
        draft.side = .side
        draft.choose(tiles: SpriteTile.bush.area, of: .tileSet)
        #expect(draft.pixels == nil && draft.tiles[.side] != nil)
    }

    @Test func largePicturesTakeAMoment() throws {
        let photo = try SpriteTile.fern.image.photo(size: 2400, quality: 0.8), start = ContinuousClock.now, found = photo.withRealPixels
        print("LATTICE 2400 pixels take \(ContinuousClock.now - start)")
        #expect(found.width == 20 && ContinuousClock.now - start < .seconds(4))
        // As large as a camera makes them, and nothing in it to find.
        var dice = Dice(1), noise = PixelImage(width: 4000, height: 3000)
        noise.edit { pixels in for index in pixels.indices { pixels[index] = RGBA(r: UInt8(index % 4000 / 16), g: UInt8(index / 4000 / 12), b: UInt8(dice.roll(256)), a: 255) } }
        let next = ContinuousClock.now, loose = LoosePicture(noise)
        print("LATTICE 12 megapixels take \(ContinuousClock.now - next)")
        #expect(loose.image.width == 48 && ContinuousClock.now - next < .seconds(8))
        let last = ContinuousClock.now, large = loose.image(with: 256)
        print("LATTICE 256 pixels out of it take \(ContinuousClock.now - last)")
        #expect(large.width == 256 && ContinuousClock.now - last < .seconds(3))
    }
}
