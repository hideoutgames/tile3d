import Foundation
import simd

/// Everything a document contains.
nonisolated struct Project: Sendable {
    static let currentVersion = 2

    /// Sheet pixels per unit in space. Every tile keeps this pixel density.
    var pixelsPerUnit = 16
    /// Shared by all objects.
    var sheets: [Sheet]
    var palette: [RGBA]
    /// Everything in the scene. There is always at least one.
    var objects: [SceneObject]
    /// What keeps some of them together in the list.
    var folders: [SceneFolder] = []
    /// Only renders show them.
    var lights: [RenderLight] = []
    /// Where pictures are taken from. Nil until somebody has looked at one or moved the camera.
    var camera: PictureCamera?
    /// The object that is being edited.
    var activeObjectID: UUID

    init(layers: [ModelLayer], sheets: [Sheet], palette: [RGBA]) {
        let object = SceneObject(name: Self.name(for: layers), layers: layers)
        (objects, activeObjectID, self.sheets, self.palette) = ([object], object.id, sheets, palette)
    }

    /// A layer that stands on its own has the same name inside and outside. Several are in a folder.
    private static func name(for layers: [ModelLayer]) -> String { layers.count > 1 ? String(localized: "Folder") : layers.first?.name ?? String(localized: "Layer 1") }

    // MARK: The active object

    private var active: Int { objects.count == 1 ? 0 : objects.firstIndex { $0.id == activeObjectID } ?? 0 }

    var layers: [ModelLayer] {
        get { objects[active].layers }
        _modify {
            let index = active
            yield &objects[index].layers
        }
    }

    /// Empty for objects without a rig.
    var skeleton: Skeleton {
        get { objects[active].skeleton }
        _modify {
            let index = active
            yield &objects[index].skeleton
        }
    }

    var clips: [Clip] {
        get { objects[active].clips }
        _modify {
            let index = active
            yield &objects[index].clips
        }
    }

    var hasRig: Bool { !skeleton.bones.isEmpty }
    var isEmpty: Bool { activeObject.isEmpty }

    /// The size of one tile of a sheet in space.
    func tileLength(of sheet: Sheet) -> Float { Float(sheet.tileSize) / pixelsPerUnit(of: sheet) }

    func sheet(_ id: UUID) -> Sheet? { sheets.first { $0.id == id } }
    func layerIndex(_ id: UUID?) -> Int? { layers.firstIndex { $0.id == id } }
    func sheetIndex(_ id: UUID?) -> Int? { sheets.firstIndex { $0.id == id } }
    func clipIndex(_ id: UUID?) -> Int? { clips.firstIndex { $0.id == id } }

    /// The space taken up by everything that can be seen.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let all = layers.filter(\.isShown).compactMap(\.mesh.bounds)
        guard let first = all.first else { return nil }
        return all.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
    }

    /// Points faces at another sheet while keeping the same tile numbers, even when the tile sizes differ. Counting starts over where the
    /// other sheet ends. The layers may belong to any object.
    mutating func swapSheet(_ old: UUID?, for new: UUID, inLayers layerIDs: Set<UUID>) {
        guard let target = sheet(new) else { return }
        // Faces with pixels of their own have no tile that could be the same on another sheet, unless that is all there is left.
        let sizes = Dictionary(uniqueKeysWithValues: sheets.filter { !$0.isUnwrapped || $0.id == old }.map { ($0.id, Float($0.tileSize)) })
        for object in objects.indices {
            for layer in objects[object].layers.indices where layerIDs.contains(objects[object].layers[layer].id) {
                objects[object].layers[layer].level?.updatePaints { paint in
                    guard paint.sheet != new, old == nil || paint.sheet == old, let size = sizes[paint.sheet] else { return }
                    paint.move(to: new, tileSize: target.tileSize, from: Int(size))
                    let area = paint.area, low = SIMD2(Float(area.x), Float(area.y)), shift = target.shift(for: (low, low + SIMD2(Float(area.width), Float(area.height))))
                    (paint.x, paint.y) = (paint.x + Int(shift.x), paint.y + Int(shift.y))
                }
                if var shape = objects[object].layers[layer].shape, shape.sheet != new, old == nil || shape.sheet == old {
                    shape.show(shape.brush.area, of: target)
                    let mesh = shape.mesh(on: target)
                    // Nothing could be cut out of an empty tile, so the old outline stays, as ordinary tiles.
                    objects[object].layers[layer].shape = mesh.isEmpty ? nil : shape
                    if !mesh.isEmpty {
                        objects[object].layers[layer].mesh = mesh
                        continue
                    }
                }
                objects[object].layers[layer].mesh.edit { _, faces in
                    for face in faces.indices {
                        let current = faces[face].sheet
                        guard current != new, old == nil || current == old, let size = sizes[current] else { continue }
                        faces[face].sheet = new
                        faces[face].uv *= Float(target.tileSize) / size
                        let shift = target.shift(for: faces[face].uvBounds)
                        if shift != .zero { faces[face].uv += SIMD8(lowHalf: SIMD4(lowHalf: shift, highHalf: shift), highHalf: SIMD4(lowHalf: shift, highHalf: shift)) }
                    }
                }
            }
        }
    }

    /// Only the sheets that some object uses.
    var usedSheets: Set<UUID> { Set(allLayers.flatMap { $0.mesh.faces.map(\.sheet) }) }

    /// The sheets that can be seen on some layers. Collisions have no picture.
    func sheets(ofLayers ids: Set<UUID>) -> Set<UUID> {
        var result: Set<UUID> = [], last: UUID?
        for layer in allLayers where ids.contains(layer.id) && !layer.isCollision {
            // Most faces show the same sheet as the one before.
            for face in layer.mesh.faces where face.sheet != last {
                last = face.sheet
                result.insert(face.sheet)
            }
        }
        return result
    }

    func layerIDs(ofObjects ids: Set<UUID>) -> Set<UUID> { Set(objects.filter { ids.contains($0.id) }.flatMap { $0.layers.map(\.id) }) }

    /// The sheet that most of the model shows, or most of some layers, or the first one.
    func mostUsedSheet(ofLayers ids: Set<UUID>? = nil) -> UUID? {
        var counts: [UUID: Int] = [:]
        for layer in allLayers where !layer.isCollision && ids?.contains(layer.id) != false {
            for face in layer.mesh.faces { counts[face.sheet, default: 0] += 1 }
        }
        return sheets.max { counts[$0.id, default: 0] < counts[$1.id, default: 0] }.flatMap { counts[$0.id] == nil ? nil : $0.id } ?? sheets.first?.id
    }

    static func starter() -> Project {
        let palette = Palette.standard
        return Project(layers: [ModelLayer(name: String(localized: "Layer 1"))], sheets: [.starter(palette: palette)], palette: palette)
    }
}

nonisolated extension Project: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, pixelsPerUnit, sheets, palette, objects, folders, lights, camera, activeObject
        // Files from before there were several objects.
        case layers, skeleton, clips
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Int.self, forKey: .version) <= Project.currentVersion else { throw CocoaError(.fileReadUnknown) }
        pixelsPerUnit = try container.decode(Int.self, forKey: .pixelsPerUnit)
        sheets = try container.decode([Sheet].self, forKey: .sheets)
        palette = try container.decode([RGBA].self, forKey: .palette)
        folders = try container.decodeIfPresent([SceneFolder].self, forKey: .folders) ?? []
        lights = try container.decodeIfPresent([RenderLight].self, forKey: .lights) ?? []
        camera = try? container.decodeIfPresent(PictureCamera.self, forKey: .camera)
        if let stored = try container.decodeIfPresent([SceneObject].self, forKey: .objects), let first = stored.first {
            let active = try container.decodeIfPresent(UUID.self, forKey: .activeObject)
            objects = stored
            activeObjectID = stored.contains { $0.id == active } ? active! : first.id
        } else {
            let layers = try container.decode([ModelLayer].self, forKey: .layers), object = SceneObject(
                name: Self.name(for: layers), layers: layers,
                skeleton: try container.decodeIfPresent(Skeleton.self, forKey: .skeleton) ?? Skeleton(),
                clips: try container.decodeIfPresent([Clip].self, forKey: .clips) ?? [])
            (objects, activeObjectID) = ([object], object.id)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Project.currentVersion, forKey: .version)
        try container.encode(pixelsPerUnit, forKey: .pixelsPerUnit)
        try container.encode(sheets, forKey: .sheets)
        try container.encode(palette, forKey: .palette)
        try container.encode(objects, forKey: .objects)
        if !folders.isEmpty { try container.encode(folders, forKey: .folders) }
        if !lights.isEmpty { try container.encode(lights, forKey: .lights) }
        try container.encodeIfPresent(camera, forKey: .camera)
        try container.encode(activeObjectID, forKey: .activeObject)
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

    /// How the layer has been moved since it was copied from another one. Nil for layers that are no copies.
    var sinceCopy: SceneObject.Movement?

    /// How far the layer was turned and scaled since it was made. Nil when it was not.
    var stance: Stance?

    /// The same for this layer in all linked copies of its object.
    var twin: UUID?

    /// What happens to the tiles before anybody sees them. Nil when nothing does.
    var modifiers: Modifiers?

    /// Set for shapes that only exist for a game, and never in a picture.
    var collision: Collision?

    /// Set for a part of a level. Its tiles are made from this.
    var level: LevelMap?

    /// Set for a shape. Its tiles are made from this until somebody changes one of them.
    var shape: LayerShape?

    /// The sheet that all of its faces have pixels of their own on, those that come later as well. Nil for layers that are made of tiles. Some of
    /// their faces may still be on such a sheet.
    var texture: UUID?

    /// Set for layers that only keep others together, which follow it. They have no tiles.
    var folder: LayerFolder?
    var isFolder: Bool { folder != nil }

    /// Whether the layer can be moved as a whole.
    var isMovable: Bool { isVisible && !isLocked }
    /// Whether a tap can take it in hand as a whole. Its tiles may still belong to a level.
    var isReachable: Bool { isMovable && !isFolder }
    /// Whether tools can change its tiles.
    var isEditable: Bool { isMovable && !isFolder && !isMade }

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
    /// Where the sheet shines by itself, such as the glass of a lamp. Only the alpha of its pixels counts. Nil without any light.
    var glow: PixelLayer?
    /// Tiles that show several pictures one after another, such as water.
    var moving: [MovingTile] = []
    /// The height before pictures of moving tiles made the sheet grow. Nil when they did not.
    var ownHeight: Int?
    /// Nil as long as nobody has moved a line of the mirror.
    var mirrorLines: MirrorLines?
    /// Set for the texture of unwrapped faces. It has no tiles that could be chosen.
    var unwrapping: Unwrapping?

    var columns: Int { max(1, width / tileSize) }
    var rows: Int { max(1, height / tileSize) }

    /// How far tiles have to move to be on the sheet, always by whole ones. Those that belong together stay together.
    func shift(for area: (min: SIMD2<Float>, max: SIMD2<Float>)) -> SIMD2<Float> {
        let first = ((area.min + 0.01) / Float(tileSize)).rounded(.down), end = ((area.max - 0.01) / Float(tileSize)).rounded(.up)
        let count = SIMD2(Float(columns), Float(rows)), wrapped = first - (first / count).rounded(.down) * count
        return (simd_max(simd_min(wrapped, count - (end - first)), .zero) - first) * Float(tileSize)
    }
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

    /// Every bitmap that belongs to the sheet.
    var bitmaps: [PixelLayer] { layers + [glow].compactMap(\.self) }

    /// Changes every bitmap that belongs to the sheet, for whatever moves or copies whole tiles.
    mutating func updateBitmaps(_ change: (inout PixelLayer) -> Void) {
        for index in layers.indices { change(&layers[index]) }
        if glow != nil { change(&glow!) }
    }

    mutating func resize(width: Int, height: Int) {
        (self.width, self.height) = (width, height)
        updateBitmaps { $0.image = $0.image.resized(width: width, height: height) }
        moving = moving.compactMap { $0.cut(toWidth: width, height: height) }
        ownHeight = nil
    }

    static let paletteColumns = 8

    /// Plain color tiles, so that a new model can be built right away.
    static func starter(palette: [RGBA], name: String = String(localized: "Colors"), tileSize: Int = 16) -> Sheet {
        Sheet(name: name, image: .tiles(palette, size: tileSize, columns: paletteColumns), tileSize: tileSize)
    }
}

nonisolated extension Sheet {
    private enum CodingKeys: String, CodingKey { case id, name, tileSize, width, height, layers, glow, moving, ownHeight, mirrorLines, unwrapping }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        tileSize = try container.decode(Int.self, forKey: .tileSize)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        layers = try container.decode([PixelLayer].self, forKey: .layers)
        glow = try container.decodeIfPresent(PixelLayer.self, forKey: .glow)
        moving = try container.decodeIfPresent([MovingTile].self, forKey: .moving) ?? []
        ownHeight = try container.decodeIfPresent(Int.self, forKey: .ownHeight)
        mirrorLines = try container.decodeIfPresent(MirrorLines.self, forKey: .mirrorLines)
        unwrapping = try container.decodeIfPresent(Unwrapping.self, forKey: .unwrapping)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(tileSize, forKey: .tileSize)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(layers, forKey: .layers)
        try container.encodeIfPresent(glow, forKey: .glow)
        if !moving.isEmpty { try container.encode(moving, forKey: .moving) }
        try container.encodeIfPresent(ownHeight, forKey: .ownHeight)
        try container.encodeIfPresent(mirrorLines, forKey: .mirrorLines)
        try container.encodeIfPresent(unwrapping, forKey: .unwrapping)
    }
}

nonisolated struct PixelLayer: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    var isLocked = false
    /// Drawing only changes pixels that already have a color.
    var locksAlpha = false
    var opacity: Float = 1
    /// Stored as a PNG next to the project file.
    var image: PixelImage

    private enum CodingKeys: String, CodingKey { case id, name, isVisible, isLocked, locksAlpha, opacity }

    init(name: String, image: PixelImage) {
        (self.name, self.image) = (name, image)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isVisible = try container.decode(Bool.self, forKey: .isVisible)
        isLocked = try container.decode(Bool.self, forKey: .isLocked)
        locksAlpha = try container.decodeIfPresent(Bool.self, forKey: .locksAlpha) ?? false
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
