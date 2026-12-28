import Metal
import simd

/// The layout that `Glow.metal` reads.
nonisolated struct LampUniforms: Equatable {
    var place: SIMD4<Float>
    var power: SIMD4<Float>
    var facing: SIMD4<Float>

    /// Real lamps are a lot brighter than the colors on a screen. This is how much.
    private static let strength: Float = 16
    /// Light that is weaker than this cannot be seen, so it ends there.
    private static let weakest: Float = 0.008

    /// By day the sun is so much brighter that little of a lamp is left to see. `floor` tells how much of the floor a lamp can see.
    init(_ lamp: Lamp, night: Float, floor: Float, level: Float = 1) {
        let sun = 0.2 + 0.8 * night, reach = Self.reach(of: lamp)
        place = SIMD4(lamp.place, max(lamp.width, 1e-4))
        // It reaches just as far when it is darker. Otherwise its edge would move as well.
        power = SIMD4(lamp.power * Self.strength / .pi * sun * level, 1 / (reach * reach * sun))
        facing = SIMD4(lamp.facing, floor)
    }

    /// How far a lamp shines at night.
    static func reach(of lamp: Lamp) -> Float { max(lamp.power.max() * strength / .pi / weakest, 0.01).squareRoot() }
}

/// The light of a sheet on the graphics chip, with the same smaller copies as the sheet itself.
private struct GlowTexture {
    let texture: MTLTexture
    let light: SheetLight
    /// Changes with everything but the time.
    let revision = Revision()
    private let tileSize: Int
    private let colors: Revision
    private let glow: Revision
    /// The light at the moment that the texture shows.
    private var moving: MovingGlow
    private var shown: Revision

    /// Goes on with the texture of an older version when only a part has changed.
    init?(_ sheet: Sheet, beside sheetTexture: SheetTexture, after old: GlowTexture?, at levels: LightLevels, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        guard let glow = sheet.glow?.image, let light = SheetLight(sheet) else { return nil }
        let colors = sheet.composite
        moving = old?.moving ?? MovingGlow()
        let picture = moving.picture(of: glow, at: levels)
        var area = glow.bounds
        if let old, old.tileSize == sheet.tileSize, old.texture.width == glow.width, old.texture.height == glow.height {
            texture = old.texture
            if let changed = colors.area(changedSince: old.colors), let lit = glow.area(changedSince: old.glow) {
                area = moving.area.map { changed.union(lit).union($0) } ?? changed.union(lit)
            }
        } else {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: RenderPipelines.sheetFormat, width: glow.width, height: glow.height, mipmapped: true)
            descriptor.mipmapLevelCount = sheetTexture.solid.mipmapLevelCount
            descriptor.usage = [.shaderRead, .renderTarget]
            guard let new = pipelines.device.makeTexture(descriptor: descriptor) else { return nil }
            texture = new
        }
        (self.light, tileSize, self.colors, self.glow, shown) = (light, sheet.tileSize, colors.revision, glow.revision, picture.revision)
        draw(area, of: picture, colors, beside: sheetTexture, on: pipelines, commands: commands)
    }

    /// The same light at another moment.
    mutating func show(_ sheet: Sheet, beside sheetTexture: SheetTexture, at levels: LightLevels, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        guard let glow = sheet.glow?.image else { return }
        let picture = moving.picture(of: glow, at: levels)
        guard picture.revision != shown else { return }
        draw(picture.area(changedSince: shown) ?? glow.bounds, of: picture, sheet.composite, beside: sheetTexture, on: pipelines, commands: commands)
        shown = picture.revision
    }

    /// Everything happens in its turn on the graphics chip, because images that still show an earlier moment may be on their way.
    private func draw(_ area: PixelRect, of glow: PixelImage, _ colors: PixelImage, beside sheetTexture: SheetTexture, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        let count = area.width * area.height
        guard !area.isEmpty, let buffer = pipelines.device.makeBuffer(length: count * MemoryLayout<RGBA>.stride, options: .storageModeShared),
              let encoder = commands.makeBlitCommandEncoder() else { return }
        let out = buffer.contents().bindMemory(to: RGBA.self, capacity: count)
        glow.pixels.withUnsafeBufferPointer { glow in
            colors.pixels.withUnsafeBufferPointer { pixels in
                for y in 0..<area.height {
                    for x in 0..<area.width {
                        let index = (area.y + y) * colors.width + area.x + x, strength = glow[index].a
                        out[y * area.width + x] = strength == 0 ? .clear : pixels[index].glowing(strength)
                    }
                }
            }
        }
        encoder.copy(
            from: buffer, sourceOffset: 0, sourceBytesPerRow: area.width * 4, sourceBytesPerImage: count * 4, sourceSize: MTLSize(width: area.width, height: area.height, depth: 1),
            to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: area.x, y: area.y, z: 0))
        encoder.endEncoding()
        sheetTexture.shrink(texture, around: area, on: pipelines, commands: commands)
    }

    /// Whether anything on the sheet gets darker and brighter.
    var isMoving: Bool { moving.area != nil }

    func shows(_ sheet: Sheet) -> Bool { colors == sheet.composite.revision && glow == sheet.glow?.image.revision && tileSize == sheet.tileSize }
}

/// What a renderer knows about everything that shines by itself.
final class SceneGlow {
    private let pipelines: RenderPipelines
    private var sheets: [UUID: GlowTexture] = [:]
    private var lamps: [UUID: (mesh: Revision, sheets: [Revision], found: MeshLamps)] = [:]
    /// Stands for sheets without any light.
    let dark: MTLTexture

    init?(_ pipelines: RenderPipelines) {
        guard let dark = pipelines.texture(RenderPipelines.sheetFormat, width: 1, height: 1, storage: .shared) else { return nil }
        dark.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [0, 0, 0, 0] as [UInt8], bytesPerRow: 4)
        (self.pipelines, self.dark) = (pipelines, dark)
    }

    /// Nil when nothing on a sheet shines.
    subscript(sheet: UUID) -> MTLTexture? { sheets[sheet]?.texture }
    /// Changes with everything that shines on any sheet.
    private(set) var revisions: [Revision] = []
    var isDark: Bool { revisions.isEmpty }

    /// Whether light on any sheet gets darker and brighter.
    var isMoving: Bool { sheets.values.contains(where: \.isMoving) }

    func update(_ sheet: Sheet, beside texture: SheetTexture, at levels: LightLevels, commands: MTLCommandBuffer) {
        guard sheet.glow != nil else { return sheets[sheet.id] = nil }
        if sheets[sheet.id]?.shows(sheet) == true {
            sheets[sheet.id]?.show(sheet, beside: texture, at: levels, on: pipelines, commands: commands)
        } else {
            sheets[sheet.id] = GlowTexture(sheet, beside: texture, after: sheets[sheet.id], at: levels, on: pipelines, commands: commands)
        }
    }

    /// Forgets everything that is gone.
    func finishUpdate(of project: Project) {
        if sheets.count > 0 { sheets = sheets.filter { project.sheet($0.key) != nil } }
        revisions = project.sheets.compactMap { sheets[$0.id]?.revision }
        if revisions.isEmpty { lamps = [:] } else if lamps.count > project.objects.reduce(0, { $0 + $1.layers.count }) { lamps = [:] }
    }

    /// How much of the floor each lamp can see. Without this, a lamp in a room would light the floor outside.
    ///
    /// Asking takes a while with a large model, so while something moves the last answer has to do, from whichever lamp was closest.
    func views(of lamps: [Lamp], over floor: Float, past layers: [(layer: ModelLayer, matrix: simd_float4x4)], isFine: Bool) -> [Float] {
        let key = ViewKey(lamps: lamps, meshes: layers.map(\.layer.mesh.revision), matrices: layers.map(\.matrix), floor: floor)
        if key == views.key { return views.found }
        if !isFine, !views.found.isEmpty {
            return lamps.map { lamp in views.found[views.key.lamps.indices.min { distance_squared(views.key.lamps[$0].place, lamp.place) < distance_squared(views.key.lamps[$1].place, lamp.place) }!] }
        }
        let tree = TriangleTree(layers.map { layer, matrix in
            let shining = self.lamps[layer.id]?.found.faces ?? [], mesh = layer.mesh
            guard matrix != .identity || !shining.isEmpty else { return mesh }
            return Mesh(
                vertices: mesh.vertices.map { Vertex(position: matrix.transform(point: $0.position)) },
                faces: mesh.faces.indices.filter { !shining.contains($0) }.map { mesh.faces[$0] })
        })
        views = (key, lamps.map { $0.view(of: floor, within: LampUniforms.reach(of: $0), past: tree) })
        return views.found
    }

    private struct ViewKey: Equatable {
        var lamps: [Lamp] = []
        var meshes: [Revision] = []
        var matrices: [simd_float4x4] = []
        var floor: Float = 0
    }

    private var views: (key: ViewKey, found: [Float]) = (ViewKey(), [])

    /// Everything that shines on a layer, where it is at rest.
    func lamps(of layer: ModelLayer) -> [Lamp] {
        guard !isDark else { return [] }
        let known = lamps[layer.id]
        if let known, known.mesh == layer.mesh.revision, known.sheets == revisions { return known.found.lamps }
        let found = MeshLamps(layer.mesh, lights: sheets.mapValues(\.light), after: known?.found)
        lamps[layer.id] = (layer.mesh.revision, revisions, found)
        return found.lamps
    }
}
