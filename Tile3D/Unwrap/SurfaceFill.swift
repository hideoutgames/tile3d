import Foundation
import simd

/// Filling on a texture. There, tiles mean nothing, so colors run on from face to face.
nonisolated extension FaceTree {
    /// How far two faces may bend for a color to run on: about as much as those of something round with a dozen sides.
    private static let gentle: Float = 0.82

    /// Everything around a pixel that has the same color, as far as the surface goes on without an edge.
    func side(around start: FacePixel, in image: PixelImage) -> [PixelPoint] {
        let color = image[start.pixel.x, start.pixel.y], sheet = mesh.faces[start.face].sheet
        var areas: [Int: Area] = [:], pending = [(face: start.face, pixels: [start.pixel])], result: Set<PixelPoint> = []
        while let next = pending.popLast() {
            var area = areas[next.face] ?? Area(mesh.faces[next.face])
            let new = area.fill(from: next.pixels) { image[$0.x, $0.y] == color }
            areas[next.face] = area
            guard !new.isEmpty else { continue }
            result.formUnion(new)
            let own = mesh.faces[next.face], normal = mesh.normal(of: next.face)
            for corner in 0..<own.count {
                guard let other = neighbor(of: next.face, acrossEdgeAt: corner), mesh.faces[other].sheet == sheet,
                      dot(mesh.normal(of: other), normal) > Self.gentle || own.isSmooth && mesh.faces[other].isSmooth else { continue }
                let pixels = crossing(next.face, corner, to: other).filter { new.contains($0.from) }.map(\.to)
                if !pixels.isEmpty { pending.append((other, pixels)) }
            }
        }
        return Array(result)
    }

    /// The pixels on both sides of an edge.
    private func crossing(_ face: Int, _ corner: Int, to other: Int) -> [(from: PixelPoint, to: PixelPoint)] {
        let own = mesh.faces[face], next = mesh.faces[other], a = own[corner], b = own[(corner + 1) % own.count]
        guard let first = next.indices.firstIndex(of: a), let second = next.indices.firstIndex(of: b) else { return [] }
        let middles = [own, next].map { face in (0..<face.count).reduce(SIMD2<Float>.zero) { $0 + face.uv(at: $1) } / Float(face.count) }
        let lines = [(own.uv(at: corner), own.uv(at: (corner + 1) % own.count)), (next.uv(at: first), next.uv(at: second))]
        let count = max(Int(max(simd_distance(lines[0].0, lines[0].1), simd_distance(lines[1].0, lines[1].1)) * 2), 1)
        return (0..<count).map { step in
            let share = (Float(step) + 0.5) / Float(count)
            // A little inside of each face.
            func pixel(_ index: Int) -> PixelPoint {
                let place = simd_mix(lines[index].0, lines[index].1, SIMD2(repeating: share)), way = middles[index] - place, inside = place + way * min(0.3 / max(simd_length(way), 1e-3), 0.5)
                return PixelPoint(x: Int(inside.x.rounded(.down)), y: Int(inside.y.rounded(.down)))
            }
            return (pixel(0), pixel(1))
        }
    }

    /// The pixels of a face, and which of them are done.
    private struct Area {
        private let bounds: PixelRect
        private var isOpen: [Bool]

        init(_ face: Face) {
            let bounds = face.pixelArea
            var isOpen = [Bool](repeating: false, count: bounds.width * bounds.height)
            face.outline.eachRow { y, columns in
                guard y >= bounds.y, y < bounds.maxY else { return }
                for x in max(columns.lowerBound, bounds.x)..<max(min(columns.upperBound, bounds.maxX), max(columns.lowerBound, bounds.x)) { isOpen[(y - bounds.y) * bounds.width + x - bounds.x] = true }
            }
            (self.bounds, self.isOpen) = (bounds, isOpen)
        }

        /// Goes on from some pixels to all that hang together with them. Returns those that are new.
        mutating func fill(from starts: [PixelPoint], where belongs: (PixelPoint) -> Bool) -> Set<PixelPoint> {
            var pending = starts, result: Set<PixelPoint> = []
            while let point = pending.popLast() {
                guard bounds.contains(point.x, point.y), case let index = (point.y - bounds.y) * bounds.width + point.x - bounds.x, isOpen[index], belongs(point) else { continue }
                isOpen[index] = false
                result.insert(point)
                pending += [PixelPoint(x: point.x + 1, y: point.y), PixelPoint(x: point.x - 1, y: point.y), PixelPoint(x: point.x, y: point.y + 1), PixelPoint(x: point.x, y: point.y - 1)]
            }
            return result
        }
    }
}

nonisolated extension Mesh {
    /// Every pixel of a sheet that these faces show, when it has a certain color.
    func pixels(on sheet: UUID, of image: PixelImage, where belongs: (RGBA) -> Bool) -> [PixelPoint] {
        var isDone = [Bool](repeating: false, count: image.width * image.height), result: [PixelPoint] = []
        for face in faces where face.sheet == sheet {
            face.outline.eachRow { y, columns in
                guard y >= 0, y < image.height else { return }
                for x in max(columns.lowerBound, 0)..<max(min(columns.upperBound, image.width), max(columns.lowerBound, 0)) where !isDone[y * image.width + x] {
                    isDone[y * image.width + x] = true
                    if belongs(image.pixels[y * image.width + x]) { result.append(PixelPoint(x: x, y: y)) }
                }
            }
        }
        return result
    }
}

nonisolated extension Project {
    /// The layers in linked copies that always look the same as this one, itself included.
    func twins(ofLayer id: UUID) -> Set<UUID> {
        guard let object = object(ofLayer: id), let group = object.link?.group, let twin = object.layers.first(where: { $0.id == id })?.twin else { return [id] }
        return Set(objects.filter { $0.link?.group == group }.flatMap(\.layers).filter { $0.twin == twin }.map(\.id) + [id])
    }

    /// Copies keep showing the same pixels until somebody wants to paint only one of them. Then a layer gets a texture of its own, which has everything
    /// in the same places. Returns the new sheet, and which of its layers stands for each of the old ones.
    mutating func separateTexture(ofLayer id: UUID, from sheet: UUID) -> (sheet: Sheet, layers: [UUID: UUID])? {
        guard let old = self.sheet(sheet), old.isUnwrapped, let place = place(ofLayer: id) else { return nil }
        var new = old, names: [UUID: UUID] = [:]
        new.id = UUID()
        new.name = title(ofLayer: id)
        new.updateBitmaps { layer in
            let id = UUID()
            names[layer.id] = id
            layer.id = id
        }
        sheets.append(new)
        objects[place.object].layers[place.layer].takeTexture(new.id, insteadOf: sheet)
        // Whatever belongs to the others stays with them.
        let isShown = shownPixels(of: new)
        sheets[sheets.count - 1].updateBitmaps { layer in layer.image.edit { out in for index in out.indices where !isShown[index] { out[index] = .clear } } }
        return (sheets[sheets.count - 1], names)
    }
}

nonisolated extension ModelLayer {
    /// Shows another texture with the same places.
    mutating func takeTexture(_ new: UUID, insteadOf old: UUID) {
        if texture == old { texture = new }
        mesh.updateFaces { if $1.sheet == old { $1.sheet = new } }
    }
}
