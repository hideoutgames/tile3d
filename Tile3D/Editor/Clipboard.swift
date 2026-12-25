import Observation
import simd
import UIKit

/// What people copy within the app, also from one project into another. It is a small project of its own, with the sheets that it needs.
@MainActor
enum Clipboard {
    enum Content: String, CaseIterable {
        case objects, layers, tiles, cells

        fileprivate var type: String { "no.hideout.tile3d.\(rawValue)" }
    }

    /// What is there right now. Looking for the kind of it asks nobody anything.
    static var content: Content? { Content.allCases.first { UIPasteboard.general.contains(pasteboardTypes: [$0.type]) } }

    /// Leaves out sheets that nothing in the project needs. Returns whether it worked.
    static func put(_ project: Project, as content: Content) -> Bool {
        var copy = project
        // Some tiles of a level are hidden below others.
        let used = copy.usedSheets.union(copy.allLayers.flatMap { $0.level?.paints.map(\.sheet) ?? [] })
        copy.sheets.removeAll { !used.contains($0.id) }
        guard let data = (try? ProjectPackage.write(copy))?.serializedRepresentation else { return false }
        UIPasteboard.general.setData(data, forPasteboardType: content.type)
        return true
    }

    static func take(_ content: Content) -> Project? {
        guard let data = UIPasteboard.general.data(forPasteboardType: content.type), let wrapper = FileWrapper(serializedRepresentation: data) else { return nil }
        return try? ProjectPackage.read(wrapper)
    }
}

/// Lets views follow what can be pasted, also when it comes from another window or app.
@Observable @MainActor
final class ClipboardWatch {
    static let shared = ClipboardWatch()

    private(set) var content = Clipboard.content
    private(set) var hasPicture = UIPasteboard.general.hasImages

    private init() {
        for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
        }
    }

    private func look() { (content, hasPicture) = (Clipboard.content, UIPasteboard.general.hasImages) }
}

extension Editor {
    /// Puts something on the clipboard and says so, because nothing on the canvas changes.
    func putOnClipboard(_ project: Project, as content: Clipboard.Content) {
        if Clipboard.put(project, as: content) { notice = Notice(text: "Copied", symbol: "doc.on.doc") }
    }

    /// Copies tiles of one layer.
    func copyTiles(_ tiles: Set<Int>, ofLayer id: UUID) {
        guard var object = project.object(ofLayer: id), var layer = object.layers.first(where: { $0.id == id }), !tiles.isEmpty else { return }
        (layer.mesh, layer.parent, layer.pivot) = (layer.mesh.extracting(tiles), nil, nil)
        object.layers = [layer]
        putOnClipboard(project.keeping(object), as: .tiles)
    }

    /// Adds the copied tiles to the active layer and returns their numbers. They appear where they were, or beside it when that place is taken.
    func pasteTiles(withTwinsAcross mirror: Mirror?) -> Set<Int> {
        guard let copied = Clipboard.take(.tiles) else { return [] }
        goIntoFolder()
        guard let layer = activeLayer, layer.isEditable else {
            notice = .cannotChange(activeLayer)
            return []
        }
        var pasted: Set<Int> = []
        change(.paste) { project in
            guard var tiles = project.adoptObjects(of: copied).first?.layers.first?.mesh, let index = project.layerIndex(layer.id) else { return }
            // Bones belong to an object.
            if copied.activeObjectID != project.activeObjectID { tiles.removeWeights() }
            let mesh = project.layers[index].mesh, first = mesh.faces.count
            let way = mesh.freeWay(for: tiles, by: .right * (activeSheet.map(project.tileLength) ?? 1))
            tiles.updateVertices(tiles.vertices.indices) { $1.position += way }
            project.layers[index].mesh.append(tiles)
            if let mirror { project.layers[index].mesh.append(tiles.missing(across: mirror) { project.skeleton.counterparts(in: $0) }) }
            pasted = Set(first..<first + tiles.faces.count)
        }
        return pasted
    }
}

nonisolated extension Project {
    /// The same project with nothing but one object in it.
    func keeping(_ object: SceneObject) -> Project {
        var copy = self
        (copy.objects, copy.activeObjectID, copy.folders, copy.lights) = ([object], object.id, [], [])
        copy.objects[0].folder = nil
        return copy
    }
}

nonisolated extension Mesh {
    /// How far another mesh has to go until none of its tiles lies on one of these, in whole steps. Two blocks can still stand side by side,
    /// because their walls look into opposite directions.
    func freeWay(for other: Mesh, by step: SIMD3<Float>) -> SIMD3<Float> {
        var places = PointIndex(capacity: faces.count), count: Float = 0
        for face in faces.indices { places.insert(face, at: center(of: face)) }
        func isTaken(_ face: Int) -> Bool {
            let way = step * count, corners = other.positions(of: face).map { $0 + way }, normal = other.normal(of: face)
            return places.closest(to: other.center(of: face) + way) { own in
                let points = positions(of: own)
                return points.count == corners.count && dot(self.normal(of: own), normal) > 0
                    && corners.allSatisfy { corner in points.contains { simd_distance($0, corner) < Self.weldDistance } }
            } != nil
        }
        while other.faces.indices.contains(where: isTaken) { count += 1 }
        return step * count
    }
}
