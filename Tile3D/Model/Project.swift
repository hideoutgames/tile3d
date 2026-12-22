import Foundation
import simd

/// Everything a document contains.
nonisolated struct Project: Codable, Sendable {
    static let currentVersion = 1

    var version = Project.currentVersion
    /// Sheet pixels per unit in space. Every tile keeps this pixel density.
    var pixelsPerUnit = 16
    var layers: [ModelLayer]
    var sheets: [Sheet]
    var palette: [RGBA]
    /// Empty for models without a rig.
    var skeleton = Skeleton()
    var clips: [Clip] = []

    var hasRig: Bool { !skeleton.bones.isEmpty }
    var isEmpty: Bool { layers.allSatisfy(\.mesh.isEmpty) }

    /// The size of one tile of a sheet in space.
    func tileLength(of sheet: Sheet) -> Float { Float(sheet.tileSize) / Float(pixelsPerUnit) }

    func sheet(_ id: UUID) -> Sheet? { sheets.first { $0.id == id } }
    func layerIndex(_ id: UUID?) -> Int? { layers.firstIndex { $0.id == id } }
    func sheetIndex(_ id: UUID?) -> Int? { sheets.firstIndex { $0.id == id } }
    func clipIndex(_ id: UUID?) -> Int? { clips.firstIndex { $0.id == id } }

    /// The space taken up by visible layers.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let all = layers.filter(\.isVisible).compactMap(\.mesh.bounds)
        guard let first = all.first else { return nil }
        return all.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
    }

    /// Points faces at another sheet while keeping the same tile numbers, even when the tile sizes differ.
    mutating func swapSheet(_ old: UUID?, for new: UUID, inLayers layerIDs: Set<UUID>) {
        guard let target = sheet(new) else { return }
        for layer in layers.indices where layerIDs.contains(layers[layer].id) {
            for face in layers[layer].mesh.faces.indices {
                let current = layers[layer].mesh.faces[face].sheet
                guard current != new, old == nil || current == old, let source = sheet(current) else { continue }
                let ratio = Float(target.tileSize) / Float(source.tileSize)
                layers[layer].mesh.update(face: face) {
                    $0.sheet = new
                    $0.uv *= ratio
                }
            }
        }
    }

    /// Only the sheets that some layer uses.
    var usedSheets: Set<UUID> { Set(layers.flatMap { $0.mesh.faces.map(\.sheet) }) }

    /// The sheet that most of the model shows, or the first one.
    var mostUsedSheet: UUID? {
        var counts: [UUID: Int] = [:]
        for layer in layers {
            for face in layer.mesh.faces { counts[face.sheet, default: 0] += 1 }
        }
        return sheets.max { counts[$0.id, default: 0] < counts[$1.id, default: 0] }.flatMap { counts[$0.id] == nil ? nil : $0.id } ?? sheets.first?.id
    }

    static func starter() -> Project {
        let palette = Palette.standard
        return Project(layers: [ModelLayer(name: String(localized: "Layer 1"))], sheets: [.starter(palette: palette)], palette: palette)
    }
}

/// A part of the model with its own mesh.
nonisolated struct ModelLayer: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    var isLocked = false
    var mesh = Mesh()

    /// The point this layer turns around when it is animated on its own. Nil means the middle of the layer.
    var pivot: SIMD3<Float>?

    /// The layer that this one follows when it is animated.
    var parent: UUID?

    /// Set for things that belong to the scene and not to the body, such as the ground below a character.
    var ignoresBones: Bool?

    var isEditable: Bool { isVisible && !isLocked }

    var pivotPoint: SIMD3<Float> {
        if let pivot { return pivot }
        guard let bounds = mesh.bounds else { return .zero }
        return (bounds.min + bounds.max) / 2
    }

    /// Moves the layer in model space the way a pose asks for.
    func matrix(for pose: Pose) -> simd_float4x4 {
        simd_float4x4(translation: pivotPoint + pose.translation, rotation: pose.rotation, scale: pose.scale)
            * simd_float4x4(translation: -pivotPoint)
    }
}

// MARK: Sheets

/// A tile sheet that faces take their texture from.
nonisolated struct Sheet: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var tileSize: Int
    var width: Int
    var height: Int
    /// Bottom layer first.
    var layers: [PixelLayer]

    var columns: Int { max(1, width / tileSize) }
    var rows: Int { max(1, height / tileSize) }
    var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    func layerIndex(_ id: UUID?) -> Int? { layers.firstIndex { $0.id == id } }

    init(name: String, width: Int, height: Int, tileSize: Int) {
        (self.name, self.width, self.height, self.tileSize) = (name, width, height, tileSize)
        layers = [PixelLayer(name: String(localized: "Layer 1"), image: PixelImage(width: width, height: height))]
    }

    init(name: String, image: PixelImage, tileSize: Int) {
        (self.name, width, height, self.tileSize) = (name, image.width, image.height, tileSize)
        layers = [PixelLayer(name: String(localized: "Layer 1"), image: image)]
    }

    /// Changes whenever the visible result could change.
    var contentKey: [AnyHashable] {
        layers.flatMap { [$0.image.revision, $0.isVisible, $0.opacity] as [AnyHashable] }
    }

    /// All visible layers merged into one bitmap.
    var composite: PixelImage {
        let visible = layers.filter { $0.isVisible && $0.opacity > 0 }
        if visible.count == 1, visible[0].opacity >= 1 { return visible[0].image }
        var result = PixelImage(width: width, height: height)
        result.edit { out in
            for layer in visible {
                for index in out.indices where layer.image.pixels[index].a > 0 {
                    out[index] = layer.image.pixels[index].over(out[index], opacity: layer.opacity)
                }
            }
        }
        return result
    }

    mutating func resize(width: Int, height: Int) {
        (self.width, self.height) = (width, height)
        for index in layers.indices { layers[index].image = layers[index].image.resized(width: width, height: height) }
    }

    /// Plain color tiles, so that a new model can be built right away.
    static func starter(palette: [RGBA]) -> Sheet {
        let tile = 16, columns = 8, rows = 8
        var image = PixelImage(width: tile * columns, height: tile * rows)
        image.edit { out in
            for y in 0..<tile * rows {
                for x in 0..<tile * columns {
                    let index = (y / tile) * columns + x / tile
                    if index < palette.count { out[y * tile * columns + x] = palette[index] }
                }
            }
        }
        return Sheet(name: String(localized: "Colors"), image: image, tileSize: tile)
    }
}

nonisolated struct PixelLayer: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    var isLocked = false
    var opacity: Float = 1
    /// Stored as a PNG next to the project file.
    var image: PixelImage

    private enum CodingKeys: String, CodingKey { case id, name, isVisible, isLocked, opacity }

    init(name: String, image: PixelImage) {
        (self.name, self.image) = (name, image)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isVisible = try container.decode(Bool.self, forKey: .isVisible)
        isLocked = try container.decode(Bool.self, forKey: .isLocked)
        opacity = try container.decode(Float.self, forKey: .opacity)
        image = PixelImage(width: 1, height: 1)
    }
}

nonisolated enum Palette {
    /// Eight hues in five steps from light to dark, then wood, slate and neutral tones.
    static let standard: [RGBA] = {
        var colors: [RGBA] = []
        for (light, strength) in zip([0.90, 0.79, 0.66, 0.52, 0.38], [0.07, 0.13, 0.16, 0.14, 0.09]) {
            for hue in [245.0, 295, 345, 25, 55, 90, 140, 190] {
                colors.append(oklch(lightness: light, chroma: strength, hue: hue))
            }
        }
        for step in 0..<8 { colors.append(oklch(lightness: 0.86 - 0.08 * Double(step), chroma: 0.055, hue: 60)) }
        for step in 0..<8 { colors.append(oklch(lightness: 0.86 - 0.075 * Double(step), chroma: 0.045, hue: 230)) }
        for step in 0..<8 { colors.append(oklch(lightness: 1 - 0.12 * Double(step), chroma: 0.006, hue: 270)) }
        return colors
    }()

    /// Converts a perceptual color to sRGB, lowering its strength until it fits.
    static func oklch(lightness: Double, chroma: Double, hue: Double) -> RGBA {
        var chroma = chroma
        while true {
            let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
            let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
            let linear = [
                4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
            ]
            if chroma < 0.005 || linear.allSatisfy({ $0 >= -0.001 && $0 <= 1.001 }) {
                let bytes = linear.map { value -> UInt8 in
                    let value = min(max(value, 0), 1)
                    let encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
                    return UInt8((encoded * 255).rounded())
                }
                return RGBA(r: bytes[0], g: bytes[1], b: bytes[2], a: 255)
            }
            chroma *= 0.96
        }
    }
}
