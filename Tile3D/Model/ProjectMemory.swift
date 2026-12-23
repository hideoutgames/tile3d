import Foundation

/// An earlier state of a project, as the undo history keeps it.
///
/// Of every picture and every mesh it only holds the part that has changed since. Without this, a hundred strokes on a big
/// sheet would fill the memory with a hundred copies of the sheet, and the history could not be as long as people expect.
nonisolated struct ProjectMemory: Sendable {
    private var project: Project
    /// By the id of the pixel layer. A picture without an entry has not changed.
    private var pictures: [UUID: Picture] = [:]
    /// By the id of the model layer. A mesh without an entry has not changed.
    private var meshes: [UUID: MeshMemory] = [:]

    private enum Picture {
        case part(PixelImage, x: Int, y: Int, Revision)
        case whole(PixelImage)

        /// Nil when nothing has changed.
        init?(_ old: PixelImage, comparedTo new: PixelImage?) {
            guard let new, new.width == old.width, new.height == old.height else {
                self = .whole(old)
                return
            }
            if new.revision == old.revision { return nil }
            let area = new.difference(from: old)
            self = area.width * area.height * 2 > old.width * old.height
                ? .whole(old) : .part(old.cropped(to: area), x: area.x, y: area.y, old.revision)
        }

        func restored(from new: PixelImage) -> PixelImage {
            switch self {
            case .whole(let image): return image
            case .part(let part, let x, let y, let revision):
                var image = new
                image.rewind(part, x: x, y: y, to: revision)
                return image
            }
        }
    }

    private static let placeholder = PixelImage(width: 1, height: 1)

    init(_ past: Project, comparedTo present: Project) {
        project = past
        let shapes = present.meshesByLayer
        for object in past.objects.indices {
            for layer in past.objects[object].layers.indices {
                let old = past.objects[object].layers[layer]
                project.objects[object].layers[layer].mesh = Mesh()
                if shapes[old.id]?.revision != old.mesh.revision { meshes[old.id] = MeshMemory(old.mesh, comparedTo: shapes[old.id] ?? Mesh()) }
            }
        }
        let known = present.picturesByLayer
        for sheet in past.sheets.indices {
            for old in past.sheets[sheet].bitmaps { pictures[old.id] = Picture(old.image, comparedTo: known[old.id]) }
            project.sheets[sheet].updateBitmaps { $0.image = Self.placeholder }
        }
    }

    /// How many points and faces it takes to remember this state.
    var shapeCount: Int { meshes.values.reduce(0) { $0 + $1.count } }

    /// How many pixels it takes to remember this state.
    var pixelCount: Int {
        pictures.values.reduce(0) { sum, picture in
            switch picture {
            case .part(let image, _, _, _), .whole(let image): sum + image.pixels.count
            }
        }
    }

    /// The past state again, with everything that did not change taken from the present.
    func restored(from present: Project) -> Project {
        var result = project
        let shapes = present.meshesByLayer
        for object in result.objects.indices {
            for layer in result.objects[object].layers.indices {
                let id = result.objects[object].layers[layer].id, current = shapes[id] ?? Mesh()
                result.objects[object].layers[layer].mesh = meshes[id]?.restored(from: current) ?? current
            }
        }
        let known = present.picturesByLayer
        for sheet in result.sheets.indices {
            let blank = PixelImage(width: result.sheets[sheet].width, height: result.sheets[sheet].height)
            result.sheets[sheet].updateBitmaps { layer in
                let current = known[layer.id] ?? blank
                layer.image = pictures[layer.id]?.restored(from: current) ?? current
            }
        }
        return result
    }
}

/// An earlier state of a mesh, without the points and faces at the beginning and the end that are still the same.
private nonisolated struct MeshMemory: Sendable {
    private struct Part<Element: Equatable & Sendable>: Sendable {
        let start: Int, end: Int
        let middle: [Element]

        init(_ old: [Element], comparedTo new: [Element]) {
            let shared = min(old.count, new.count)
            var start = 0, end = 0
            old.withUnsafeBufferPointer { old in
                new.withUnsafeBufferPointer { new in
                    while start < shared, old[start] == new[start] { start += 1 }
                    while end < shared - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
                }
            }
            (self.start, self.end, middle) = (start, end, Array(old[start..<old.count - end]))
        }

        func restored(from new: [Element]) -> [Element] { new.prefix(start) + middle + new.suffix(end) }
    }

    private let vertices: Part<Vertex>
    private let faces: Part<Face>
    private let revision: Revision

    var count: Int { vertices.middle.count + faces.middle.count }

    init(_ old: Mesh, comparedTo new: Mesh) {
        (vertices, faces, revision) = (Part(old.vertices, comparedTo: new.vertices), Part(old.faces, comparedTo: new.faces), old.revision)
    }

    func restored(from new: Mesh) -> Mesh {
        Mesh(vertices: vertices.restored(from: new.vertices), faces: faces.restored(from: new.faces), revision: revision)
    }
}

private nonisolated extension Project {
    var meshesByLayer: [UUID: Mesh] { Dictionary(allLayers.map { ($0.id, $0.mesh) }) { first, _ in first } }

    var picturesByLayer: [UUID: PixelImage] {
        Dictionary(sheets.flatMap(\.bitmaps).map { ($0.id, $0.image) }) { first, _ in first }
    }
}
