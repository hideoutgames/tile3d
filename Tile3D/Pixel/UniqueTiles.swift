import Foundation
import simd

/// One face of the scene, no matter which layer or object it is in.
nonisolated struct FaceID: Hashable, Sendable {
    var layer: UUID
    var face: Int
}

nonisolated extension Project {
    /// Finds a layer in any object.
    func place(ofLayer id: UUID) -> (object: Int, layer: Int)? {
        for object in objects.indices {
            if let layer = objects[object].layers.firstIndex(where: { $0.id == id }) { return (object, layer) }
        }
        return nil
    }

    func mesh(ofLayer id: UUID) -> Mesh? { place(ofLayer: id).map { objects[$0.object].layers[$0.layer].mesh } }

    func face(_ id: FaceID) -> Face? {
        guard let place = place(ofLayer: id.layer), objects[place.object].layers[place.layer].mesh.faces.indices.contains(id.face) else { return nil }
        return objects[place.object].layers[place.layer].mesh.faces[id.face]
    }

    /// Everything visible in the order in which it is drawn, which begins with the active object.
    var shownLayers: [(object: SceneObject, layer: ModelLayer)] {
        let active = activeObject
        return ([active] + objects.filter { $0.isVisible && $0.id != active.id }).flatMap { object in
            object.layers.filter { $0.isShown && !$0.mesh.isEmpty }.map { (object, $0) }
        }
    }
}

/// Gives faces their own copy of the tile they show, so that painting them leaves the rest of the model alone.
nonisolated extension Project {
    static let largestSheet = 8192

    /// Other faces that show some of the same pixels, in all objects. Linked copies always look the same, so theirs do not count.
    func faces(sharingTileWith id: FaceID, limit: Int = .max) -> [FaceID] {
        guard let face = face(id) else { return [] }
        let area = face.pixelArea, twins = twins(ofLayer: id.layer).subtracting([id.layer])
        var result: [FaceID] = []
        for layer in allLayers where !layer.isCollision && !twins.contains(layer.id) {
            for (index, other) in layer.mesh.faces.enumerated() where other.sheet == face.sheet {
                guard layer.id != id.layer || index != id.face, !other.pixelArea.intersection(area).isEmpty, other.textureOverlaps(face) else { continue }
                result.append(FaceID(layer: layer.id, face: index))
                if result.count == limit { return result }
            }
        }
        return result
    }

    /// Copies the tile of a face to a free place of its sheet and shows it there. The sheet grows when it is full.
    ///
    /// Returns how far the pixels have moved, or nil when there is no more room.
    mutating func makeUnique(_ id: FaceID) -> PixelPoint? {
        guard let face = face(id), let owner = place(ofLayer: id.layer), let index = sheetIndex(face.sheet) else { return nil }
        let tiles = sheets[index].tiles(touching: face.pixelArea)
        guard !tiles.isEmpty, let place = freePlace(for: PixelSize(width: tiles.width, height: tiles.height), sheet: index) else { return nil }
        let size = sheets[index].tileSize
        let source = PixelRect(x: tiles.x * size, y: tiles.y * size, width: tiles.width * size, height: tiles.height * size)
        let offset = PixelPoint(x: (place.x - tiles.x) * size, y: (place.y - tiles.y) * size)
        sheets[index].updateBitmaps { layer in
            let copy = layer.image.cropped(to: source)
            layer.image.stamp(copy, x: source.x + offset.x, y: source.y + offset.y)
        }
        objects[owner.object].layers[owner.layer].mesh.update(face: id.face) { face in
            for corner in 0..<face.count { face.setUV(face.uv(at: corner) + SIMD2(Float(offset.x), Float(offset.y)), at: corner) }
        }
        copyMotion(of: source, by: offset, onSheet: index)
        return offset
    }

    /// Finds a place of their own for tiles that are laid side by side, and makes the sheet as much larger as they need. They take along what they
    /// show, so the model looks the same as before. Returns nil when a sheet cannot be that large.
    mutating func makeRoom(for net: TextureNet, of mesh: Mesh, onSheet index: Int) -> PixelPoint? {
        let sheet = sheets[index], width = max(net.size.width * sheet.tileSize, sheet.width)
        guard width <= Self.largestSheet else { return nil }
        if width > sheet.width { sheets[index].resize(width: width, height: sheet.height) }
        guard let place = freePlace(for: net.size, sheet: index, growsBy: net.size.height) else { return nil }
        // Some of the rows at the end may have been empty before.
        let height = max((place.y + net.size.height) * sheet.tileSize, sheet.height)
        if sheets[index].height > height { sheets[index].resize(width: width, height: height) }
        sheets[index].ownHeight = sheet.ownHeight
        sheets[index].updateBitmaps { net.paint(mesh, on: &$0.image, at: place) }
        return place
    }

    /// The first tiles that are empty on every layer and not used by any object or by something that moves.
    ///
    /// A full sheet grows by a good piece, so that it does not happen again with the very next tile, or by as many rows as asked for.
    mutating func freePlace(for size: PixelSize, sheet index: Int, growsBy added: Int? = nil) -> PixelPoint? {
        let used = usedTiles(of: sheets[index]).union(sheets[index].pictureTiles)
        func find(from firstRow: Int) -> PixelPoint? {
            let sheet = sheets[index]
            for y in stride(from: firstRow, through: sheet.rows - size.height, by: 1) {
                for x in stride(from: 0, through: sheet.columns - size.width, by: 1) {
                    let block = PixelRect(x: x, y: y, width: size.width, height: size.height)
                    let isUnused = (y..<block.maxY).allSatisfy { y in (x..<block.maxX).allSatisfy { !used.contains(PixelPoint(x: $0, y: y)) } }
                    let pixels = PixelRect(x: x * sheet.tileSize, y: y * sheet.tileSize, width: size.width * sheet.tileSize, height: size.height * sheet.tileSize)
                    if isUnused, sheet.isEmpty(in: pixels) { return PixelPoint(x: x, y: y) }
                }
            }
            return nil
        }
        if let place = find(from: 0) { return place }
        // Half a tile may be left at the lower edge, and something can be on it.
        let sheet = sheets[index], rows = (sheet.height + sheet.tileSize - 1) / sheet.tileSize + (added ?? max(size.height, (sheet.rows + 3) / 4))
        guard rows * sheet.tileSize <= Self.largestSheet else { return nil }
        sheets[index].resize(width: sheet.width, height: rows * sheet.tileSize)
        sheets[index].ownHeight = sheet.ownHeight
        return find(from: max(sheet.rows - size.height, 0))
    }
}

nonisolated extension Face {
    private var texturePoints: [SIMD2<Float>] { (0..<count).map { uv(at: $0) } }

    /// Whether two faces show common pixels. Sharing only a border does not count.
    func textureOverlaps(_ other: Face) -> Bool {
        let a = texturePoints, b = other.texturePoints
        return !a.isSeparated(from: b) && !b.isSeparated(from: a)
    }

    /// Whether a pixel shows on this face, at least partly.
    func shows(_ pixel: PixelPoint) -> Bool {
        let x = Float(pixel.x), y = Float(pixel.y)
        let square = [SIMD2(x, y), SIMD2(x + 1, y), SIMD2(x + 1, y + 1), SIMD2(x, y + 1)]
        return !texturePoints.isSeparated(from: square) && !square.isSeparated(from: texturePoints)
    }
}

private nonisolated extension [SIMD2<Float>] {
    /// Whether a straight line along one side of this convex shape keeps the other one apart.
    func isSeparated(from other: [SIMD2<Float>]) -> Bool {
        for index in indices {
            let a = self[index], side = self[(index + 1) % count] - a, length = simd_length(side)
            guard length > 1e-4 else { continue }
            let normal = SIMD2(side.y, -side.x) / length
            func span(_ points: [SIMD2<Float>]) -> (low: Float, high: Float) {
                points.reduce((.infinity, -.infinity)) { (Swift.min($0.0, dot($1 - a, normal)), Swift.max($0.1, dot($1 - a, normal))) }
            }
            let own = span(self), others = span(other)
            if own.high <= others.low + 0.02 || others.high <= own.low + 0.02 { return true }
        }
        return false
    }
}
