import Foundation

/// The moving tiles of a scene, for whatever has to know when all of them are back at their start.
nonisolated struct ShownTiles: Sendable {
    /// All of them by sheet, in the order that they have there.
    private var sheets: [UUID: [MovingTile]] = [:]
    /// Only those that show somewhere.
    private(set) var shown: [MovingTile] = []

    var isEmpty: Bool { shown.isEmpty }

    init() {}

    init(_ project: Project) {
        for sheet in project.sheets where !sheet.moving.isEmpty { sheets[sheet.id] = sheet.moving }
        guard !sheets.isEmpty else { return }
        var found: [UUID: Set<Int>] = [:]
        for (_, layer) in project.shownLayers {
            var last: (sheet: UUID, area: PixelRect)?
            for face in layer.mesh.faces {
                guard let moving = sheets[face.sheet] else { continue }
                let area = face.pixelArea
                // Neighbors often show the same.
                if let last, last == (face.sheet, area) { continue }
                last = (face.sheet, area)
                if let index = moving.firstIndex(where: { $0.area.intersection(area) == area }) { found[face.sheet, default: []].insert(index) }
            }
        }
        shown = project.sheets.flatMap { sheet in (found[sheet.id] ?? []).sorted().map { sheet.moving[$0] } }
    }

    /// The picture of every moving tile, for a `SceneFrame`.
    func pictures(_ picture: (MovingTile) -> Int) -> [UUID: [Int]] { sheets.mapValues { $0.map(picture) } }
    func pictures(at seconds: Double) -> [UUID: [Int]] { pictures { $0.frame(at: seconds) } }
}

/// Finds the moving tiles of a project again only when something has changed that matters for them.
final class ShownTileFinder {
    private struct Key: Equatable {
        var meshes: [Revision]
        var moving: [[MovingTile]]
    }

    private var known: (key: Key, tiles: ShownTiles)?

    func tiles(of project: Project) -> ShownTiles {
        let moving = project.sheets.map(\.moving)
        guard moving.contains(where: { !$0.isEmpty }) else { return ShownTiles() }
        let key = Key(meshes: project.shownLayers.map(\.layer.mesh.revision), moving: moving)
        if let known, known.key == key { return known.tiles }
        let tiles = ShownTiles(project)
        known = (key, tiles)
        return tiles
    }
}
