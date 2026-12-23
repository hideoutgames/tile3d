import Foundation
import simd

/// A picture to look at while building. It never becomes a part of the model, and undo knows nothing about it.
nonisolated struct Reference: Codable, Identifiable, Sendable {
    /// Another picture always gets another id, because its file goes by that name.
    var id = UUID()
    /// The size of the picture in pixels, the way it is meant to be looked at.
    var width: Int
    var height: Int
    /// The picture in the format that it came in. Saved as a file of its own.
    var picture = Data()

    /// Where the card is: 0 is the leading edge or the top of the window, and 1 the opposite edge. Whatever the shape of a
    /// window is, a card that was put into a corner is still there.
    var place = SIMD2<Double>.zero
    /// The longer side of the card, as a share of the shorter side of the window.
    var size = 0.36
    var opacity = 1.0
    /// Where it stands in the scene. Nil for a card on the canvas.
    var stand: PictureStand?
    /// Whether it shows in the scene. All pictures at once can be hidden without this.
    var isVisible = true
    /// Whether it also shows from behind in the scene. Otherwise only its outline does, and the model stays free.
    var isTwoSided = true

    private enum CodingKeys: String, CodingKey { case id, width, height, place, size, opacity, stand, isVisible, isTwoSided }
}

nonisolated extension Reference {
    /// A picture is worth more than its place. So nothing that is missing here, or comes from a newer version, gets in its way.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id), width: try container.decode(Int.self, forKey: .width), height: try container.decode(Int.self, forKey: .height))
        place = (try? container.decode(SIMD2<Double>.self, forKey: .place)) ?? place
        size = (try? container.decode(Double.self, forKey: .size)) ?? size
        opacity = (try? container.decode(Double.self, forKey: .opacity)) ?? opacity
        stand = try? container.decode(PictureStand.self, forKey: .stand)
        isVisible = (try? container.decode(Bool.self, forKey: .isVisible)) ?? isVisible
        isTwoSided = (try? container.decode(Bool.self, forKey: .isTwoSided)) ?? isTwoSided
    }
}

nonisolated extension Reference: Equatable {
    /// Compares everything except the picture itself, which never changes for the same id.
    static func == (a: Reference, b: Reference) -> Bool {
        a.id == b.id && a.width == b.width && a.height == b.height && a.place == b.place && a.size == b.size && a.opacity == b.opacity
            && a.stand == b.stand && a.isVisible == b.isVisible && a.isTwoSided == b.isTwoSided
    }
}
