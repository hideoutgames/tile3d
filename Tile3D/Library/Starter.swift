import Foundation

/// A model that comes with the app. It is saved without the pictures of its sheets, which are part of the app too.
nonisolated enum StarterFile {
    static let pathExtension = "starter"

    static func open(_ name: String) -> Project? {
        guard let url = Bundle.main.url(forResource: name, withExtension: pathExtension) else { return nil }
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

/// Whole models to start from.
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
