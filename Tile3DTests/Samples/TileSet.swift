import Foundation
@testable import Tile3D

nonisolated extension Bundle {
    private final class Token {}
    /// Where the sample models are.
    static let samples = Bundle(for: Token.self)
}

nonisolated extension Sheet {
    /// The tile sheet of the sample models. The id stays the same, so that they find it again.
    static let tileSet = Sheet(picture: "Tiles", title: String(localized: "Tiles"), tileSize: 16, id: "71E5E7A0-3D00-4000-8000-00000000000")
    /// The skin of the hero. Each cell holds one part of the body.
    static let hero = Sheet(picture: "Hero", title: String(localized: "Hero"), tileSize: 32, id: "71E5E7A0-3D00-4000-8000-00000000001")

    /// The id lacks its last digit, which is 1 for the sheet and 2 for its layer.
    private init(picture: String, title: String, tileSize: Int, id: String) {
        let image = Bundle.samples.url(forResource: picture, withExtension: "png")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap(PixelImage.init(data:)) ?? PixelImage(width: 128, height: 128)
        self.init(name: title, image: image, tileSize: tileSize)
        self.id = UUID(uuidString: id + "1")!
        layers[0].id = UUID(uuidString: id + "2")!
    }
}

nonisolated extension Palette {
    /// The colors of the tile set, from dark to light.
    static let tileSet: [RGBA] = [
        0x231B38, 0x34344F, 0x50536F, 0x737A91, 0x9BA6B2, 0xC5CFCD, 0xEBEFE2, 0xFBF1D2,
        0x3B2638, 0x573A46, 0x80554F, 0xA97A5D, 0xCCA376, 0xE8CD9C, 0xEAD6B1, 0xCFB29A,
        0x4A2536, 0x70393F, 0x9D5241, 0xC17B4F, 0xE0A76B, 0xF5D69C, 0xA4552F, 0xDA8D35,
        0x4F1F3D, 0x852F45, 0xBC4746, 0xE37353, 0xF8A96D, 0xFEE2BD, 0xF3C095, 0xD7906C,
        0x1C3A45, 0x245A50, 0x3A8150, 0x66A84A, 0xA2CE54, 0xDCEC88, 0xFDEC98, 0xF7C34C,
        0x233A72, 0x2B5CA1, 0x3A8AC7, 0x58B7DD, 0x98DEE7, 0xE3F8F0, 0xFDCFC9, 0xEC95AC,
        0x2A2A5A, 0x3D4587, 0x5A6CB5, 0x87A1D7, 0xBED3EF, 0x863B73, 0xC3608F, 0xA45B50
    ].map { RGBA(r: UInt8($0 >> 16), g: UInt8($0 >> 8 & 255), b: UInt8($0 & 255), a: 255) }
}

nonisolated extension Project {
    /// An empty model with the tile set.
    static func tileSet() -> Project {
        Project(layers: [ModelLayer(name: String(localized: "Layer 1"))], sheets: [.tileSet], palette: Palette.tileSet)
    }
}
