import Foundation
import simd

/// What makes a sheet the texture of unwrapped faces. Each of them has pixels of its own there, which no other face of its layer shows.
///
/// People paint on such a sheet like on any other one, but it has no tiles that could be chosen. The app finds a place for every face, and
/// keeps up with all that happens to the model.
nonisolated struct Unwrapping: Codable, Hashable, Sendable {
    /// How many of its pixels lie along a single one of the other sheets.
    var detail = 1

    static let details = [1, 2, 4, 8]
    static let symbol = "rectangle.3.group"
}

nonisolated extension Sheet {
    var isUnwrapped: Bool { unwrapping != nil }
    /// How large a tile is in the pixels of all other sheets.
    var plainTileSize: Int { tileSize / max(unwrapping?.detail ?? 1, 1) }
}

/// Faces of one layer that need a place on a texture.
nonisolated struct UnwrapJob {
    var object: Int
    var layer: Int
    var faces: [Int]
    /// Where some of them were on the texture until they got another picture.
    var places: [Int: [SIMD2<Double>]] = [:]
}

nonisolated extension Project {
    /// How many pixels of a sheet make one unit in space.
    func pixelsPerUnit(of sheet: Sheet) -> Float { Float(pixelsPerUnit * max(sheet.unwrapping?.detail ?? 1, 1)) }

    // MARK: Unwrapping

    /// Gives faces a texture on which each of them has its own pixels. They look the same as before. Whole layers take everything along that comes
    /// later. Returns the sheet, or nil when it would be too large.
    ///
    /// Everything that is chosen together shares one texture. Faces that have one already get a new place on it, unless others are on it as well.
    mutating func unwrap(_ chosen: [UUID: Set<Int>], detail: Int, wholeLayers: Bool, named name: String) -> UUID? {
        let sources = TextureSources(sheets)
        var jobs: [UnwrapJob] = [], twins: Set<UUID> = []
        for object in objects.indices {
            for layer in objects[object].layers.indices {
                let own = objects[object].layers[layer]
                guard let faces = chosen[own.id], own.canUnwrap else { continue }
                // Linked copies follow each other by themselves.
                if objects[object].link != nil, let twin = own.twin, !twins.insert(twin).inserted { continue }
                let list = faces.filter { own.mesh.faces.indices.contains($0) && !sources.moves(own.mesh.faces[$0]) }.sorted()
                if !list.isEmpty { jobs.append(UnwrapJob(object: object, layer: layer, faces: list)) }
            }
        }
        guard !jobs.isEmpty else { return nil }

        let plain = mostUsedSheet(ofLayers: Set(jobs.map { objects[$0.object].layers[$0.layer].id })).flatMap(sheet)?.plainTileSize ?? pixelsPerUnit
        var known = unwrappedSheets(of: jobs)
        // Some faces go to the texture that their layer has already, as long as that is as fine as they should be.
        if !wholeLayers { known = known.filter { sheet($0.sheet)?.unwrapping?.detail == detail } }
        let target = wholeLayers ? known.count == 1 && known[0].isComplete ? known[0] : nil : known.first
        let before = self
        var index: Int, startsOver = true
        if let target {
            (index, startsOver) = (sheetIndex(target.sheet)!, target.isComplete)
        } else {
            sheets.append(Sheet(name: name, width: 1, height: 1, tileSize: plain * detail))
            index = sheets.count - 1
        }
        if startsOver { (sheets[index].unwrapping, sheets[index].tileSize) = (Unwrapping(detail: detail), plain * detail) }
        guard lay(jobs, onSheet: index, startsOver: startsOver, sources) else {
            self = before
            return nil
        }
        let id = sheets[index].id
        if wholeLayers { for job in jobs { objects[job.object].layers[job.layer].texture = id } }
        return id
    }

    /// The textures that some faces and the others in their layers are on, the one with most of them first. One is complete when nobody else is on it.
    func unwrappedSheets(of jobs: [UnwrapJob]) -> [(sheet: UUID, isComplete: Bool)] {
        let own = Set(sheets.filter(\.isUnwrapped).map(\.id))
        guard !own.isEmpty else { return [] }
        var counts: [UUID: Int] = [:], left: Set<UUID> = []
        let lists = Dictionary(uniqueKeysWithValues: jobs.map { (objects[$0.object].layers[$0.layer].id, Set($0.faces)) }), twins = twins(of: jobs)
        for layer in allLayers where !twins.contains(layer.id) {
            let list = lists[layer.id]
            for (index, face) in layer.mesh.faces.enumerated() where own.contains(face.sheet) {
                if list?.contains(index) != true { left.insert(face.sheet) }
                if list != nil { counts[face.sheet, default: 0] += 1 }
            }
        }
        return counts.sorted { ($0.value, $1.key.uuidString) > ($1.value, $0.key.uuidString) }.map { ($0.key, !left.contains($0.key)) }
    }

    /// The layers in linked copies that will look the same as those of some jobs in a moment.
    private func twins(of jobs: [UnwrapJob]) -> Set<UUID> {
        var result: Set<UUID> = []
        for job in jobs {
            guard let group = objects[job.object].link?.group, let twin = objects[job.object].layers[job.layer].twin else { continue }
            for object in objects.indices where object != job.object && objects[object].link?.group == group {
                result.formUnion(objects[object].layers.filter { $0.twin == twin }.map(\.id))
            }
        }
        return result
    }

    /// How large the texture for some layers would be, in pixels, without the room between its pieces.
    func pixelCount(ofUnwrapped chosen: [UUID: Set<Int>], detail: Int) -> Double {
        let density = Double(pixelsPerUnit * detail)
        return allLayers.reduce(0) { sum, layer in
            guard let faces = chosen[layer.id], layer.canUnwrap else { return sum }
            return faces.reduce(sum) { sum, index in
                guard layer.mesh.faces.indices.contains(index), case let points = layer.mesh.positions(of: index) else { return sum }
                let size = points.count == 4 ? cross(points[2] - points[0], points[3] - points[1]) : cross(points[1] - points[0], points[2] - points[0])
                return sum + Double(simd_length(size)) / 2 * density * density
            }
        }
    }

    // MARK: Places

    /// Finds a place on a texture for some faces, and draws what they show there. Returns false when there is no room. `keepsPixels` is for work that
    /// nobody has asked for: then no face ever gets fewer pixels than it had.
    mutating func lay(_ jobs: [UnwrapJob], onSheet index: Int, startsOver: Bool, keepsPixels: Bool = false, _ sources: TextureSources) -> Bool {
        let target = sheets[index], density = pixelsPerUnit(of: target), border = TextureRoom.measures(for: target).border
        var sources = sources
        var flat = jobs.map { job in
            let mesh = objects[job.object].layers[job.layer].mesh
            return Dictionary(uniqueKeysWithValues: job.faces.map { ($0, FlatFace($0, of: mesh, density: density, isPlain: sources.isPlain(mesh.faces[$0]), keepsPixels: keepsPixels && mesh.faces[$0].sheet == target.id)) })
        }
        var others = startsOver ? [] : outlines(onSheet: target.id, without: jobs), stays: [(owner: Int, face: Int, place: [SIMD2<Double>])] = []
        if !startsOver, jobs.contains(where: { !$0.places.isEmpty }) {
            var ground = OutlineGrid(cell: 24)
            for outline in others { ground.add(outline, number: 0) }
            for (owner, job) in jobs.enumerated() {
                for (face, place) in job.places.sorted(by: { $0.key < $1.key }) where flat[owner][face]?.canLie(at: place) == true && !ground.isTaken(place) {
                    ground.add(place, number: 0)
                    others.append(place)
                    stays.append((owner, face, place))
                    flat[owner][face] = nil
                }
            }
        }
        // Pieces may be about as long as the texture is going to be wide. How large that is only shows once they are there, so shorter ones get a try.
        let area = flat.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.area } }, widest = flat.reduce(0) { $1.values.reduce($0) { max($0, $1.length) } }
        let usual = max(area.squareRoot() * 1.5, startsOver ? 0 : Double(min(target.width, target.height) - 2 * border)), side = pow(2, (log2(max(area, 1)) / 2).rounded(.up))
        var best: (pieces: [TexturePiece], owners: [Int], size: PixelSize, places: [SIMD2<Int>])?
        for length in startsOver ? [usual, side - Double(2 * border)] : [usual] {
            // When all of them are shorter than that, nothing would change.
            if let best, !best.pieces.contains(where: { Double(max($0.size.x, $0.size.y)) > length }) { continue }
            var pieces: [TexturePiece] = [], owners: [Int] = []
            for (number, flat) in flat.enumerated() {
                let own = TexturePieces(flat, of: objects[jobs[number].object].layers[jobs[number].layer].mesh, longest: min(max(length, widest + 1), Double(TextureRoom.longest - 2 * border))).pieces
                pieces += own
                owners += [Int](repeating: number, count: own.count)
            }
            guard let (size, places) = startsOver ? TextureRoom.arrange(pieces, for: target) : Self.places(for: pieces, beside: others, on: target) else { continue }
            // A smaller texture is worth a few more pieces, but not twice as many.
            if let best, best.size.width * best.size.height <= size.width * size.height || best.pieces.count * 3 / 2 < pieces.count { continue }
            best = (pieces, owners, size, places)
        }
        guard let (pieces, owners, size, places) = best else { return false }

        // Everything is read from the sheets as they were.
        var items: [TextureMoves.Item] = [], next = jobs.map { objects[$0.object].layers[$0.layer].mesh.faces }, left: [[SIMD2<Double>]] = []
        func move(_ face: Int, of owner: Int, to outline: [SIMD2<Double>]) {
            let old = next[owner][face]
            items.append(TextureMoves.Item(sheet: old.sheet, old: old.outline, new: outline))
            if old.sheet == target.id { left.append(old.outline) }
            next[owner][face].sheet = target.id
            for (corner, point) in outline.enumerated() { next[owner][face].setUV(SIMD2<Float>(point), at: corner) }
        }
        for (owner, face, place) in stays { move(face, of: owner, to: place) }
        for (piece, (owner, place)) in zip(pieces, zip(owners, places)) {
            for (face, outline) in zip(piece.faces, piece.outlines) { move(face, of: owner, to: outline.map { $0 + SIMD2<Double>(place) }) }
        }
        let sizes = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, PixelSize(width: $0.width, height: $0.height)) }), moves = TextureMoves(items, from: sizes, onto: size).moves
        draw(moves, from: sources, onSheet: index, size: size, startsOver: startsOver)
        for (job, faces) in zip(jobs, next) { objects[job.object].layers[job.layer].mesh.edit { $1 = faces } }
        if !startsOver { clear(left, onSheet: index) }
        return true
    }

    /// The outlines of all faces on a texture but some.
    private func outlines(onSheet id: UUID, without jobs: [UnwrapJob] = []) -> [[SIMD2<Double>]] {
        let lists = Dictionary(uniqueKeysWithValues: jobs.map { (objects[$0.object].layers[$0.layer].id, Set($0.faces)) }), twins = twins(of: jobs)
        var result: [[SIMD2<Double>]] = []
        for layer in allLayers where !twins.contains(layer.id) {
            let list = lists[layer.id]
            for (index, face) in layer.mesh.faces.enumerated() where face.sheet == id && list?.contains(index) != true { result.append(face.outline) }
        }
        return result
    }

    /// Finds room beside what is on a texture. When there is none, the texture gets twice as large.
    private static func places(for pieces: [TexturePiece], beside others: [[SIMD2<Double>]], on sheet: Sheet) -> (size: PixelSize, places: [SIMD2<Int>])? {
        var size = PixelSize(width: sheet.width, height: sheet.height)
        while max(size.width, size.height) <= TextureRoom.longest {
            var room = TextureRoom(size, for: sheet)
            for outline in others { room.take(outline) }
            if let places = room.place(pieces) { return (size, places) }
            if size.width > size.height { size.height *= 2 } else { size.width *= 2 }
        }
        return nil
    }

    /// Brings pixels to their new places. Each layer of the texture keeps what was drawn there, and what comes from elsewhere goes onto the lowest
    /// one that can be seen.
    private mutating func draw(_ moves: [UUID: [TextureMoves.Move]], from sources: TextureSources, onSheet index: Int, size: PixelSize, startsOver: Bool) {
        let old = sheets[index], base = (old.layers.first { $0.isVisible && $0.opacity > 0 } ?? old.layers[0]).id
        var result = old
        (result.width, result.height, result.ownHeight) = (size.width, size.height, nil)
        if result.glow == nil, moves.contains(where: { id, _ in id != old.id && sources.sheets[id]?.glow != nil }) { result.glow = PixelLayer(name: "", image: PixelImage(width: old.width, height: old.height)) }
        let bitmaps = Dictionary(uniqueKeysWithValues: old.bitmaps.map { ($0.id, $0.image) }), light = result.glow?.id
        result.updateBitmaps { layer in
            let own = bitmaps[layer.id] ?? layer.image, isGlow = layer.id == light
            var image = startsOver ? PixelImage(width: size.width, height: size.height) : own.width == size.width && own.height == size.height ? own : own.resized(width: size.width, height: size.height)
            for (id, moves) in moves {
                if id == old.id {
                    image.take(moves, from: own)
                } else if let picture = isGlow ? sources.sheets[id]?.glow : layer.id == base ? sources.sheets[id]?.colors : nil {
                    image.take(moves, from: picture)
                } else {
                    // Nothing of what was here before belongs to a face that is new.
                    image.clear(moves)
                }
            }
            layer.image = image
        }
        sheets[index] = result
        sheets[index].dropLostGlow()
    }

    /// Takes away what nobody shows any more.
    mutating func clear(_ outlines: [[SIMD2<Double>]], onSheet index: Int) {
        guard !outlines.isEmpty else { return }
        let sheet = sheets[index], isShown = shownPixels(of: sheet)
        var lost: [TextureMoves.Move] = []
        for outline in outlines {
            outline.eachRow { y, columns in
                guard y >= 0, y < sheet.height else { return }
                for x in max(columns.lowerBound, 0)..<max(min(columns.upperBound, sheet.width), max(columns.lowerBound, 0)) where !isShown[y * sheet.width + x] {
                    lost.append(TextureMoves.Move(to: Int32(y * sheet.width + x), from: 0))
                }
            }
        }
        guard !lost.isEmpty else { return }
        sheets[index].updateBitmaps { $0.image.clear(lost) }
    }

    /// Which pixels of a texture some face shows, row by row.
    func shownPixels(of sheet: Sheet) -> [Bool] {
        var result = [Bool](repeating: false, count: sheet.width * sheet.height)
        result.withUnsafeMutableBufferPointer { result in
            for layer in allLayers {
                for face in layer.mesh.faces where face.sheet == sheet.id {
                    face.outline.eachRow { y, columns in
                        guard y >= 0, y < sheet.height, case let start = max(columns.lowerBound, 0), case let end = min(columns.upperBound, sheet.width), start < end else { return }
                        (result.baseAddress! + y * sheet.width + start).update(repeating: true, count: end - start)
                    }
                }
            }
        }
        return result
    }
}

nonisolated extension ModelLayer {
    /// Whether its faces can have a texture of their own. Levels are made of tiles, and collisions have no picture.
    var canUnwrap: Bool { !isFolder && !isMade && !isCollision && !mesh.isEmpty }
}

private nonisolated extension FlatFace {
    /// How long it is, in pixels.
    var length: Double { simd_reduce_max(outline.reduce(outline[0], simd_max) - outline.reduce(outline[0], simd_min)) }
}
