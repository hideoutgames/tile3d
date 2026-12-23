import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Tile3D

@MainActor struct PasteTests {
    private let picture = PixelImage(width: 3, height: 2, fill: RGBA(r: 10, g: 200, b: 30, a: 255))

    private func provider(_ offers: [(kind: String, data: Data)]) -> NSItemProvider {
        let provider = NSItemProvider()
        for offer in offers {
            provider.registerDataRepresentation(forTypeIdentifier: offer.kind, visibility: .all) { answer in
                answer(offer.data, nil)
                return nil
            }
        }
        return provider
    }

    @Test func picturesOfOtherAppsAreRead() async throws {
        let mixed = provider([("com.apple.uikit.image", Data("own".utf8)), ("public.png", picture.pngData)])
        #expect(mixed.isPicture)
        let data = try #require(await mixed.picture.value), read = try #require(PixelImage(data: data))
        #expect(read.width == 3 && read.height == 2 && read.pixels == picture.pixels)
        let text = provider([("public.utf8-plain-text", Data("Hello".utf8))])
        #expect(!text.isPicture)
    }

    /// Whatever cannot be read ends as an answer too, or somebody would wait for it forever.
    @Test func unreadablePicturesHaveAnAnswer() async {
        let broken = NSItemProvider()
        broken.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { answer in
            answer(nil, CocoaError(.fileReadUnknown))
            return nil
        }
        #expect(broken.isPicture)
        #expect(await broken.picture.value == nil)
    }
}
