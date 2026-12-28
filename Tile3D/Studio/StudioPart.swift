import Foundation

/// The body that a part of a sprite gets. Its outline tells the rest: a round part is a ball, a cone or a cylinder, whichever it was drawn like.
nonisolated enum PartShape: String, CaseIterable, Codable, Sendable {
    /// A box for every row that is as wide as the next one, as deep as the row is wide.
    case block
    /// Every row goes around, like on a lathe.
    case round
    /// As deep everywhere, with edges that are rounded off.
    case soft
    /// Cut out, with straight sides.
    case flat
}

/// What a part looks like from behind.
nonisolated enum PartBack: String, CaseIterable, Codable, Sendable {
    /// The colors of the front, without a face, a buckle and whatever else is only drawn once.
    case plain
    /// The same as the front.
    case same
}

/// A piece of a sprite with a body of its own. Everything is counted in pixels of the sprite.
nonisolated struct StudioPart: Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var shape = PartShape.block
    /// How deep it is at its widest place.
    var depth: Int
    /// How far it stands in front of the middle, or behind it.
    var forward = 0
    var back = PartBack.plain
    /// Whether there is another one on the other side, for legs of an animal that was drawn from the side.
    var isPaired = false
    /// Whether it lies, like the body of an animal. Its columns count then instead of its rows.
    var isLying = false

    static let deepest = 128
}

/// How a sprite becomes a model: which part every pixel belongs to, and what each part is like.
nonisolated struct StudioRecipe: Equatable, Sendable {
    var parts: [StudioPart]
    /// The number of a part for every pixel of the sprite, or -1 for those that are clear.
    var owners: [Int]
    /// Whether the line around the sprite stays.
    var keepsOutline = false
    /// Whether the sprite is a box that was drawn from above at an angle. Then it has no parts, and three pictures instead of one.
    var isIsometric = false

    func pixels(of part: Int) -> [Int] { owners.indices.filter { owners[$0] == part } }
}
