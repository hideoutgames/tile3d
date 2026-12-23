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
