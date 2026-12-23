import Foundation

/// What goes into an exported file.
nonisolated struct ExportOptions: Sendable {
    var includesRig = true
    var includesAnimations = true
    /// Multiplies every position. At 1, one unit in space becomes one metre.
    var scale: Float = 1
    /// FBX has no such setting, so only glTF files carry it.
    var isDoubleSided = false
    /// FBX has no such setting, so only glTF files carry it.
    var isUnlit = false
    /// How shapes that things bump into are called. Without a way to call them, they are left out.
    var collisions: CollisionNaming?
    /// Gives every tile a border in the texture, and lets those stand out a little that lie on others. Without it, files bring the sheet the
    /// way it is, so that several models can share it.
    var hasCleanEdges = true
    /// Leaves out clear pixels at the outside and inside of tiles. Files get more triangles, and engines less to draw that nobody can see.
    var trimsClearAreas = false
}

nonisolated enum ExportError: LocalizedError {
    /// No visible layer has a face.
    case nothingVisible

    var errorDescription: String? {
        switch self {
        case .nothingVisible: String(localized: "There is nothing visible to export.")
        }
    }
}

nonisolated extension Data {
    mutating func append(littleEndian value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
