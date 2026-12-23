import Foundation

/// A model that comes with the app. It is saved without the pictures of its sheets, which are part of the app too.
nonisolated protocol Starter: RawRepresentable, CaseIterable, Identifiable, Hashable, Sendable where RawValue == String {
    var title: LocalizedStringResource { get }
}

nonisolated extension Starter {
    var id: String { rawValue }

    func open() -> Project? {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: StarterFile.pathExtension) else { return nil }
        return (try? Data(contentsOf: url)).flatMap { try? StarterFile.read($0) }
    }
}

nonisolated enum StarterFile {
    static let pathExtension = "starter"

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
nonisolated enum StarterScene: String, Starter {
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

    /// The name that its picture is kept under.
    var pictureKey: String { "scene.\(rawValue)" }
}

/// Objects for the library.
nonisolated enum StarterObject: String, Starter {
    case door, window, wall, stairs, fence, lamp, sign
    case tree, blossomTree, pine, bush, rock, mushroom, log, campfire, cloud
    case crate, barrel, chest, pumpkin, table, chair, stool, bookshelf, bed, rug, pot, painting, fireplace, candle, lantern, cat

    var title: LocalizedStringResource {
        switch self {
        case .door: "Door"
        case .window: "Window"
        case .wall: "Wall"
        case .stairs: "Stairs"
        case .fence: "Fence"
        case .lamp: "Lamp"
        case .sign: "Sign"
        case .tree: "Tree"
        case .blossomTree: "Blossom Tree"
        case .pine: "Pine"
        case .bush: "Bush"
        case .rock: "Rock"
        case .mushroom: "Mushroom"
        case .log: "Log"
        case .campfire: "Campfire"
        case .cloud: "Cloud"
        case .crate: "Crate"
        case .barrel: "Barrel"
        case .chest: "Chest"
        case .pumpkin: "Pumpkin"
        case .table: "Table"
        case .chair: "Chair"
        case .stool: "Stool"
        case .bookshelf: "Bookshelf"
        case .bed: "Bed"
        case .rug: "Rug"
        case .pot: "Plant"
        case .painting: "Painting"
        case .fireplace: "Fireplace"
        case .candle: "Candle"
        case .lantern: "Lantern"
        case .cat: "Cat"
        }
    }
}
