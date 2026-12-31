import Foundation

/// An earlier state of a project, as the undo history keeps it.
///
/// Of every picture and every mesh it only holds the part that has changed since. Without this, a hundred strokes on a big
/// sheet would fill the memory with a hundred copies of the sheet, and the history could not be as long as people expect.
nonisolated struct ProjectMemory: Sendable {
    fileprivate var project: Project
    /// By the id of the pixel layer. A picture without an entry has not changed.
    fileprivate var pictures: [UUID: Picture] = [:]
    /// By the id of the model layer. A mesh without an entry has not changed.
    fileprivate var meshes: [UUID: MeshMemory] = [:]
    /// Whether the step moved the camera for pictures. People also move that while they look at one, which is no step, and nothing else that
    /// is taken back may move it again.
    fileprivate var movesCamera = false

    fileprivate enum Picture {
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
        movesCamera = past.camera != nil || present.camera != nil ? past.camera?.hasSamePlace(as: present.camera) != true : false
        let shapes = present.meshesByLayer
        for object in past.objects.indices {
            for layer in past.objects[object].layers.indices {
                let old = past.objects[object].layers[layer]
                project.objects[object].layers[layer].mesh = Mesh()
                // A level only takes a moment to make again.
                if old.isMade { continue }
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

    /// The past state again, with everything that did not change taken from the present. For `mesher`, see `restoreLevels`.
    func restored(from present: Project, using mesher: LevelMesher? = nil) -> Project {
        var result = project
        if movesCamera { result.camera?.isVisible = present.camera?.isVisible ?? true } else { result.camera = present.camera }
        let shapes = present.meshesByLayer
        for object in result.objects.indices {
            for layer in result.objects[object].layers.indices {
                let id = result.objects[object].layers[layer].id, current = shapes[id] ?? Mesh()
                result.objects[object].layers[layer].mesh = meshes[id]?.restored(from: current) ?? current
            }
        }
        result.restoreLevels(from: present, using: mesher)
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
    struct Part<Element: Equatable & Sendable>: Sendable {
        let start: Int, end: Int
        let middle: [Element]

        init(start: Int, end: Int, middle: [Element]) { (self.start, self.end, self.middle) = (start, end, middle) }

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

        func restored(from new: [Element]) -> [Element] { new.prefix(max(start, 0)) + middle + new.suffix(max(end, 0)) }
    }

    let vertices: Part<Vertex>
    let faces: Part<Face>
    private let revision: Revision

    /// Reads one from a file. Nobody knows its number any more, so it gets a new one.
    init(vertices: Part<Vertex>, faces: Part<Face>) { (self.vertices, self.faces, revision) = (vertices, faces, Revision()) }

    var count: Int { vertices.middle.count + faces.middle.count }

    init(_ old: Mesh, comparedTo new: Mesh) {
        (vertices, faces, revision) = (Part(old.vertices, comparedTo: new.vertices), Part(old.faces, comparedTo: new.faces), old.revision)
    }

    func restored(from new: Mesh) -> Mesh {
        Mesh(vertices: vertices.restored(from: new.vertices), faces: faces.restored(from: new.faces), revision: revision)
    }
}

// MARK: Storage

/// Steps of the history in a form that can be written to a file.
///
/// Everything that is neither a picture nor a mesh is kept as text. A step only says what is different from the one after it, because
/// most of them change a few letters at most. The text of the last step is complete, so nothing else is needed to read them.
nonisolated struct StoredSteps: Codable, Sendable {
    private var steps: [Step]

    private struct Step: Codable, Sendable {
        var text: Difference
        var pictures: [Bitmap] = []
        var meshes: [Shape] = []
        /// Nil for all steps that have left the camera where it was.
        var movesCamera: Bool?
    }

    /// The part of a text between a beginning and an end that it shares with another one.
    private struct Difference: Codable, Sendable {
        var start = 0
        var end = 0
        var middle: Data

        init(_ text: Data, comparedTo other: Data) {
            let shared = min(text.count, other.count)
            var start = 0, end = 0
            text.withUnsafeBytes { a in
                other.withUnsafeBytes { b in
                    while start < shared, a[start] == b[start] { start += 1 }
                    while end < shared - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
                }
            }
            (self.start, self.end, middle) = (start, end, text.subdata(in: start..<text.count - end))
        }

        func text(after other: Data) throws -> Data {
            guard start >= 0, end >= 0, start + end <= other.count else { throw CocoaError(.fileReadCorruptFile) }
            return other.prefix(start) + middle + other.suffix(end)
        }
    }

    private struct Bitmap: Codable, Sendable {
        var layer: UUID
        var width: Int
        var height: Int
        var pixels: Data
        /// Where it belongs, for a part of a picture.
        var place: PixelPoint?
    }

    private struct Shape: Codable, Sendable {
        var layer: UUID
        var vertices: StoredVertices
        var faces: StoredFaces
        /// How many points and faces there are before and after those that are saved.
        var vertexStart: Int
        var vertexEnd: Int
        var faceStart: Int
        var faceEnd: Int
    }

    /// The step that is taken back first comes last.
    init(_ memories: [ProjectMemory]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var next = Data()
        steps = try memories.reversed().map { memory in
            let text = try encoder.encode(memory.project)
            defer { next = text }
            var step = Step(text: Difference(text, comparedTo: next))
            step.pictures = memory.pictures.map { layer, picture in
                switch picture {
                case .whole(let image): Bitmap(layer: layer, width: image.width, height: image.height, pixels: image.pixels.bytes)
                case .part(let image, let x, let y, _):
                    Bitmap(layer: layer, width: image.width, height: image.height, pixels: image.pixels.bytes, place: PixelPoint(x: x, y: y))
                }
            }
            step.meshes = memory.meshes.map { layer, mesh in
                Shape(
                    layer: layer, vertices: StoredVertices(mesh.vertices.middle), faces: StoredFaces(mesh.faces.middle), vertexStart: mesh.vertices.start,
                    vertexEnd: mesh.vertices.end, faceStart: mesh.faces.start, faceEnd: mesh.faces.end)
            }
            step.movesCamera = memory.movesCamera ? true : nil
            return step
        }.reversed()
    }

    var memories: [ProjectMemory] {
        get throws {
            let decoder = JSONDecoder()
            var next = Data()
            return try steps.reversed().map { step in
                next = try step.text.text(after: next)
                var memory = ProjectMemory(try decoder.decode(Project.self, from: next))
                memory.movesCamera = step.movesCamera ?? false
                for bitmap in step.pictures {
                    let pixels = [RGBA](bytes: bitmap.pixels)
                    guard bitmap.width > 0, bitmap.height > 0, pixels.count == bitmap.width * bitmap.height else { throw CocoaError(.fileReadCorruptFile) }
                    let image = PixelImage(width: bitmap.width, height: bitmap.height, pixels: pixels)
                    memory.pictures[bitmap.layer] = bitmap.place.map { .part(image, x: $0.x, y: $0.y, Revision()) } ?? .whole(image)
                }
                for shape in step.meshes {
                    memory.meshes[shape.layer] = MeshMemory(
                        vertices: .init(start: shape.vertexStart, end: shape.vertexEnd, middle: shape.vertices.vertices),
                        faces: .init(start: shape.faceStart, end: shape.faceEnd, middle: try shape.faces.faces))
                }
                return memory
            }.reversed()
        }
    }
}

private nonisolated extension ProjectMemory {
    /// Without pictures and meshes, which come later.
    init(_ project: Project) { self.project = project }
}

private nonisolated extension Project {
    var meshesByLayer: [UUID: Mesh] { Dictionary(allLayers.map { ($0.id, $0.mesh) }) { first, _ in first } }

    var picturesByLayer: [UUID: PixelImage] {
        Dictionary(sheets.flatMap(\.bitmaps).map { ($0.id, $0.image) }) { first, _ in first }
    }
}
