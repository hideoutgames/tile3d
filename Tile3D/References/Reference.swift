import Foundation

/// A picture to look at while building. It never becomes a part of the model, and undo knows nothing about it.
nonisolated struct Reference: Codable, Identifiable, Sendable {
    /// Another picture always gets another id, because its file goes by that name.
    var id = UUID()
    /// The size of the picture in pixels.
    var width: Int
    var height: Int
    /// The picture in the format that it came in. Saved as a file of its own.
    var picture = Data()

    private enum CodingKeys: String, CodingKey { case id, width, height }
}

nonisolated extension Reference: Equatable {
    /// Compares everything except the picture itself, which never changes for the same id.
    static func == (a: Reference, b: Reference) -> Bool {
        a.id == b.id && a.width == b.width && a.height == b.height
    }
}
