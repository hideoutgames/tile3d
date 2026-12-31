import Foundation
import simd

/// Gives everything beside the faces of a texture the color at their edge.
///
/// From far away, several pixels come together in one. With nothing beside a slanted edge, it would fray there, and tiles with holes also take
/// longer to draw. People never see any of this: on the flat sheet, only the faces have colors.
nonisolated struct TextureSurroundings: Sendable {
    private let width: Int
    private let height: Int
    /// Pixels side by side that no face shows.
    private struct Gap {
        var start: Int32
        var count: Int32
        /// Where the list of sources goes on with them.
        var first: Int32
    }

    private var gaps: [Gap] = []
    /// For every pixel in a gap, the one that its color comes from.
    private var sources: [Int32] = []
    /// Where the gaps of each row begin.
    private var rows: [Int] = []
    /// Everything that takes its color from a block of pixels.
    private var reach: [PixelRect]
    private let columns: Int
    private static let block = 32

    init(around isShown: [Bool], width: Int, height: Int) {
        (self.width, self.height, columns) = (width, height, (width + Self.block - 1) / Self.block)
        reach = [PixelRect](repeating: PixelRect(x: 0, y: 0, width: 0, height: 0), count: columns * ((height + Self.block - 1) / Self.block))
        var origins = [Int32](repeating: -1, count: width * height), pending: [Int32] = []
        for index in isShown.indices where isShown[index] {
            origins[index] = Int32(index)
            let x = index % width
            // Only those at the edge have anything to give away.
            if x > 0 && !isShown[index - 1] || x < width - 1 && !isShown[index + 1] || index >= width && !isShown[index - width] || index < isShown.count - width && !isShown[index + width] { pending.append(Int32(index)) }
        }
        var next = 0
        while next < pending.count {
            let index = Int(pending[next]), origin = origins[index], x = index % width
            next += 1
            func give(_ index: Int) {
                guard origins[index] < 0 else { return }
                origins[index] = origin
                pending.append(Int32(index))
            }
            if x > 0 { give(index - 1) }
            if x < width - 1 { give(index + 1) }
            if index >= width { give(index - width) }
            if index < origins.count - width { give(index + width) }
        }
        for y in 0..<height {
            rows.append(gaps.count)
            for x in 0..<width where !isShown[y * width + x] && origins[y * width + x] >= 0 {
                let index = y * width + x, origin = Int(origins[index]), block = origin / width / Self.block * columns + origin % width / Self.block
                if gaps.count > rows[y], Int(gaps[gaps.count - 1].start + gaps[gaps.count - 1].count) == index { gaps[gaps.count - 1].count += 1 } else { gaps.append(Gap(start: Int32(index), count: 1, first: Int32(sources.count))) }
                sources.append(Int32(origin))
                reach[block] = reach[block].union(PixelRect(x: x, y: y, width: 1, height: 1))
            }
        }
        rows.append(gaps.count)
    }

    /// Everything that looks different when a part of the texture has changed.
    func area(changedBy area: PixelRect) -> PixelRect {
        let area = area.intersection(PixelRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty else { return area }
        var result = area
        for y in area.y / Self.block...(area.maxY - 1) / Self.block { for x in area.x / Self.block...(area.maxX - 1) / Self.block { result = result.union(reach[y * columns + x]) } }
        return result
    }

    /// Takes over a part of the texture, with everything around the faces filled.
    func fill(_ image: inout PixelImage, with colors: PixelImage, in area: PixelRect) {
        image.edit(in: area) { out in
            colors.pixels.withUnsafeBufferPointer { colors in
                for y in area.y..<area.maxY {
                    let start = y * width
                    (out.baseAddress! + start + area.x).update(from: colors.baseAddress! + start + area.x, count: area.width)
                    for gap in gaps[rows[y]..<rows[y + 1]] {
                        let from = max(Int(gap.start), start + area.x), to = min(Int(gap.start + gap.count), start + area.maxX), shift = Int(gap.first) - Int(gap.start)
                        for target in from..<max(to, from) { out[target] = colors[Int(sources[target + shift])] }
                    }
                }
            }
        }
    }
}

/// The textures of a scene the way the graphics chip needs them. It knows which places the faces are at, and only works that out again when one of
/// them has another place.
nonisolated struct ShownTextures {
    private struct Texture {
        /// Stands for the places of all faces, no matter who shows them.
        var places: Int
        var surroundings: TextureSurroundings
        /// Changes with the places.
        var revision = Revision()
        var image: PixelImage
        var colors: Revision
    }

    private var textures: [UUID: Texture] = [:]
    private var layers: [UUID: (mesh: Revision, places: [UUID: Set<SIMD8<Float>>])] = [:]

    /// Runs before every image, and has nothing to do in most of them.
    mutating func update(_ project: Project) {
        let own = project.sheets.filter(\.isUnwrapped)
        guard !own.isEmpty else {
            if !textures.isEmpty { (textures, layers) = ([:], [:]) }
            return
        }
        let ids = Set(own.map(\.id))
        var places: [UUID: Set<SIMD8<Float>>] = [:], known: Set<UUID> = []
        for layer in project.allLayers {
            if layers[layer.id]?.mesh != layer.mesh.revision {
                var found: [UUID: Set<SIMD8<Float>>] = [:]
                for face in layer.mesh.faces where ids.contains(face.sheet) { found[face.sheet, default: []].insert(face.uv) }
                layers[layer.id] = (layer.mesh.revision, found)
            }
            known.insert(layer.id)
            for (sheet, found) in layers[layer.id]!.places where !found.isEmpty { if places[sheet] == nil { places[sheet] = found } else { places[sheet]!.formUnion(found) } }
        }
        if layers.count > known.count { layers = layers.filter { known.contains($0.key) } }
        textures = textures.filter { ids.contains($0.key) }
        for sheet in own {
            // In any order, because the same faces can come in another one.
            let hash = (places[sheet.id] ?? []).reduce(sheet.width &* 31 &+ sheet.height) { $0 &+ $1.hashValue }
            if textures[sheet.id]?.places == hash { continue }
            let isShown = Self.pixels(places[sheet.id] ?? [], width: sheet.width, height: sheet.height), surroundings = TextureSurroundings(around: isShown, width: sheet.width, height: sheet.height), colors = sheet.composite
            var image = PixelImage(width: sheet.width, height: sheet.height)
            surroundings.fill(&image, with: colors, in: image.bounds)
            textures[sheet.id] = Texture(places: hash, surroundings: surroundings, image: image, colors: colors.revision)
        }
    }

    private static func pixels(_ places: Set<SIMD8<Float>>, width: Int, height: Int) -> [Bool] {
        var result = [Bool](repeating: false, count: width * height)
        result.withUnsafeMutableBufferPointer { result in
            for uv in places {
                // The last corner of a triangle shows nothing.
                let face = Face(corners: SIMD4(0, 1, 2, uv[6] == 0 && uv[7] == 0 ? -1 : 3), uv: uv, sheet: UUID.placeholder)
                face.outline.eachRow { y, columns in
                    guard y >= 0, y < height, case let start = max(columns.lowerBound, 0), case let end = min(columns.upperBound, width), start < end else { return }
                    (result.baseAddress! + y * width + start).update(repeating: true, count: end - start)
                }
            }
        }
        return result
    }

    /// Changes with the places of the faces. Nil for ordinary sheets.
    func revision(of sheet: UUID) -> Revision? { textures[sheet]?.revision }

    /// What the graphics chip gets to see. An ordinary sheet is what it is.
    mutating func picture(of sheet: Sheet) -> PixelImage {
        let colors = sheet.composite
        guard var texture = textures[sheet.id], texture.image.width == colors.width, texture.image.height == colors.height else { return colors }
        guard texture.colors != colors.revision else { return texture.image }
        // With only one owner left, the picture can change without being copied first.
        textures[sheet.id] = nil
        texture.surroundings.fill(&texture.image, with: colors, in: colors.area(changedSince: texture.colors).map(texture.surroundings.area) ?? colors.bounds)
        texture.colors = colors.revision
        textures[sheet.id] = texture
        return texture.image
    }
}

private nonisolated extension UUID {
    static let placeholder = UUID()
}
