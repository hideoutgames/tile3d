import Foundation
import simd
import Testing
@testable import Tile3D

/// What unwrapped models look like on the canvas. Set PICTURES to a folder to see all of them.
@MainActor struct UnwrapPictures {
    /// The share of all pixels in which two pictures differ by more than anybody would notice.
    private func difference(_ a: PixelImage, _ b: PixelImage) -> Double {
        let wrong = zip(a.pixels, b.pixels).count { max(abs(Int($0.r) - Int($1.r)), abs(Int($0.g) - Int($1.g)), abs(Int($0.b) - Int($1.b))) > 24 }
        return Double(wrong) / Double(a.pixels.count)
    }

    /// From close by, from the usual distance and from far away, where a few pixels stand for a whole tile.
    @Test(arguments: StarterScene.allCases, [3, 1, 0.2] as [Float]) func modelsLookTheSame(_ scene: StarterScene, closer: Float) throws {
        let old = try #require(scene.open()), (new, _) = try UnwrapTests.unwrapped(old), camera = Look.camera(old, closer: closer), renderer = try #require(Renderer.pictures)
        let pictures = try [old, new].map { try #require(renderer.picture(of: Look.frame($0, camera), width: 700, height: 500)) }
        #expect(difference(pictures[0], pictures[1]) < 0.012, "\(difference(pictures[0], pictures[1]))")
        for (picture, name) in zip(pictures, ["tiles", "texture"]) { try Look.save(picture, "\(scene.rawValue) \(closer) \(name)") }
    }

    /// Faces on a texture have no holes, so they are drawn as fast as solid tiles, whatever shape they have.
    @Test func texturesAreSolid() throws {
        let (project, sheet) = try UnwrapTests.unwrapped(UnwrapTests.project(UnwrapTests.solid(.cone, SIMD3(2, 2, 2))))
        #expect(sheet.composite.pixels.contains { $0.a == 0 })
        var shown = ShownTextures()
        shown.update(project)
        #expect(shown.picture(of: sheet).pixels.allSatisfy { $0.a == 255 } && shown.revision(of: sheet.id) != nil && shown.revision(of: UnwrapTests.sheet.id) == nil)
        // A hole that somebody makes is still one.
        var next = project
        let place = UnwrapTests.place(project.layers[0].mesh, -.up).center
        next.sheets[1].layers[0].image.clear(PixelRect(x: Int(place.x), y: Int(place.y), width: 2, height: 2))
        #expect(shown.picture(of: next.sheets[1]).pixels.count { $0.a == 0 } == 4)
    }

    /// A stroke only changes a part of the picture, and that has to be the same as doing all of it again.
    @Test func strokesReachWhatIsBesideThem() throws {
        let (project, sheet) = try UnwrapTests.unwrapped(UnwrapTests.project(UnwrapTests.solid(.dome, SIMD3(3, 2, 3), detail: 12)))
        var random = SeededRandom(seed: 9), next = sheet, shown = ShownTextures()
        shown.update(project)
        for _ in 0..<40 {
            let color = RGBA(r: UInt8(random.next() % 256), g: UInt8(random.next() % 256), b: 0, a: random.next() % 5 == 0 ? 0 : 255), size = 1 + Int(random.next() % 20)
            let area = PixelRect(x: Int(random.next() % UInt64(sheet.width)), y: Int(random.next() % UInt64(sheet.height)), width: size, height: size).intersection(sheet.bounds)
            next.layers[0].image.edit(in: area) { out in for y in area.y..<area.maxY { for x in area.x..<area.maxX { out[y * sheet.width + x] = color } } }
            var fresh = ShownTextures()
            fresh.update(project)
            #expect(shown.picture(of: next).pixels == fresh.picture(of: next).pixels)
        }
    }
}
