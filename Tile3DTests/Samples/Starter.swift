import Foundation
@testable import Tile3D

/// A sample model. It is saved without the pictures of its sheets, which lie next to it.
nonisolated enum StarterFile {
    static let pathExtension = "starter"

    static func open(_ name: String) -> Project? {
        guard let url = Bundle.samples.url(forResource: name, withExtension: pathExtension) else { return nil }
        return (try? Data(contentsOf: url)).flatMap { try? read($0) }
    }

    static func read(_ data: Data) throws -> Project {
        var project = try JSONDecoder().decode(Project.self, from: (data as NSData).decompressed(using: .lzfse) as Data)
        project.sheets = project.sheets.compactMap { sheet in [Sheet.tileSet, .hero].first { $0.id == sheet.id } }
        return project
    }

    static func write(_ project: Project) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try (encoder.encode(project) as NSData).compressed(using: .lzfse) as Data
    }
}

/// Whole models that tests can work with.
nonisolated enum StarterScene: String, CaseIterable, Identifiable, Sendable {
    case cottage, tower, island, room, hero

    var title: LocalizedStringResource {
        switch self {
        case .cottage: "Cottage"
        case .tower: "Tower"
        case .island: "Island"
        case .room: "Room"
        case .hero: "Hero"
        }
    }

    var id: Self { self }
    /// The name that its picture is kept under.
    var pictureKey: String { "scene.\(rawValue)" }

    func open() -> Project? { StarterFile.open(rawValue) }
}
