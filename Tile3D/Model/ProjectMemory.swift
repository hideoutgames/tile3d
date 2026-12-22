import Foundation

/// An earlier state of a project, as the undo history keeps it.
///
/// Of every picture it only holds the part that has changed since. Without this, a hundred strokes on a big sheet
/// would fill the memory with a hundred copies of the sheet.
nonisolated struct ProjectMemory: Sendable {
    private var project: Project
    /// By the id of the pixel layer. A picture without an entry has not changed.
    private var pictures: [UUID: Picture] = [:]

    private enum Picture {
        case part(PixelImage, x: Int, y: Int, Revision)
        case whole(PixelImage)
    }

    private static let placeholder = PixelImage(width: 1, height: 1)

    init(_ past: Project, comparedTo present: Project) {
        project = past
        let known = present.picturesByLayer
        for sheet in past.sheets.indices {
            for layer in past.sheets[sheet].layers.indices {
                let old = past.sheets[sheet].layers[layer]
                project.sheets[sheet].layers[layer].image = Self.placeholder
                guard let new = known[old.id], new.width == old.image.width, new.height == old.image.height else {
                    pictures[old.id] = .whole(old.image)
                    continue
                }
                if new.revision == old.image.revision { continue }
                let area = new.difference(from: old.image)
                if area.width * area.height * 2 > old.image.width * old.image.height {
                    pictures[old.id] = .whole(old.image)
                } else {
                    pictures[old.id] = .part(old.image.cropped(to: area), x: area.x, y: area.y, old.image.revision)
                }
            }
        }
    }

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
        let known = present.picturesByLayer
        for sheet in result.sheets.indices {
            for layer in result.sheets[sheet].layers.indices {
                let id = result.sheets[sheet].layers[layer].id
                let blank = PixelImage(width: result.sheets[sheet].width, height: result.sheets[sheet].height)
                switch pictures[id] {
                case .whole(let image): result.sheets[sheet].layers[layer].image = image
                case .part(let part, let x, let y, let revision):
                    var image = known[id] ?? blank
                    image.rewind(part, x: x, y: y, to: revision)
                    result.sheets[sheet].layers[layer].image = image
                case nil: result.sheets[sheet].layers[layer].image = known[id] ?? blank
                }
            }
        }
        return result
    }
}

private nonisolated extension Project {
    var picturesByLayer: [UUID: PixelImage] {
        Dictionary(sheets.flatMap(\.layers).map { ($0.id, $0.image) }) { first, _ in first }
    }
}
