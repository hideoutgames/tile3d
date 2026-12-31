import Foundation
import simd

nonisolated extension ImportScene {
    /// The export puts a border around every tile. Its pictures say which sheet they come from, so files of this app bring back what people
    /// have worked on. Anything that does not suit such a note stays the way it is in the file.
    mutating func restoreSheets() {
        for index in pictures.indices {
            let users = Set(materials.indices.filter { materials[$0].picture == index }), lights = Set(users.compactMap { materials[$0].lightPicture })
            guard !users.isEmpty, !lights.contains(index), let (note, image) = note(of: index) else { continue }
            let lightNotes = lights.map { light in (light, materials.contains { $0.picture == light } ? nil : self.note(of: light)) }
            guard lightNotes.allSatisfy({ $1?.note == note }), let corners = corners(at: users, note) else { continue }
            updateParts { $0.corners = corners[$1] }
            (pictures[index].image, pictures[index].tileSize, pictures[index].isRestored) = (note.sheet(from: image, isLight: false), note.tileSize, true)
            pictures[index].unwrapping = note.detail.map { Unwrapping(detail: $0) }
            for (light, found) in lightNotes { pictures[light].image = found.map { note.sheet(from: $0.image, isLight: true) } }
        }
    }

    private func note(of index: Int) -> (note: SheetNote, image: PixelImage)? {
        guard pictures.indices.contains(index), pictures[index].image == nil, PNG.note(in: pictures[index].data) != nil,
              let image = PixelImage(data: pictures[index].data), let note = SheetNote(in: pictures[index].data, of: image) else { return nil }
        return (note, image)
    }

    /// The corners of every part, with those that show the picture back on the sheet. Nil when something shows more than one area.
    private func corners(at users: Set<Int>, _ note: SheetNote) -> [[Corner]]? {
        let owners = note.owners, size = note.pictureSize
        var result: [[Corner]] = []
        for part in parts {
            var corners = part.corners
            for polygon in part.polygons where users.contains(Int(polygon.material)) {
                let area = part.area(of: polygon), low = area.low * size, high = area.high * size, middle = (low + high) / 2
                guard all(middle .>= 0), all(middle .< size) else { return nil }
                let owner = Int(owners[Int(middle.y) * Int(size.x) + Int(middle.x)])
                guard owner >= 0, note.holds(low, high, in: owner) else { return nil }
                for corner in Int(polygon.start)..<Int(polygon.start + polygon.count) { corners[corner].uv = note.home(of: corners[corner].uv * size, in: owner) / note.sheetSize }
            }
            result.append(corners)
        }
        return result
    }
}
