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
    init(_ lamp: Lamp, night: Float, floor: Float) {
        let sun = 0.2 + 0.8 * night, reach = Self.reach(of: lamp)
        place = SIMD4(lamp.place, max(lamp.width, 1e-4))
        power = SIMD4(lamp.power * Self.strength / .pi * sun, 1 / (reach * reach * sun))
        facing = SIMD4(lamp.facing, floor)
    }

    /// How far a lamp shines at night.
    static func reach(of lamp: Lamp) -> Float { max(lamp.power.max() * strength / .pi / weakest, 0.01).squareRoot() }
}

/// The light of a sheet on the graphics chip, with the same smaller copies as the sheet itself.
private struct GlowTexture {
    let texture: MTLTexture
    let light: SheetLight
    let revision = Revision()
    private let tileSize: Int
    private let colors: Revision
    private let glow: Revision

    /// Goes on with the texture of an older version when only a part has changed.
    init?(_ sheet: Sheet, beside sheetTexture: SheetTexture, after old: GlowTexture?, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        guard let glow = sheet.glow?.image, let light = SheetLight(sheet) else { return nil }
        let colors = sheet.composite
        var area = glow.bounds
        if let old, old.tileSize == sheet.tileSize, old.texture.width == glow.width, old.texture.height == glow.height {
            texture = old.texture
            if let changed = colors.area(changedSince: old.colors), let lit = glow.area(changedSince: old.glow) { area = changed.union(lit) }
        } else {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: RenderPipelines.sheetFormat, width: glow.width, height: glow.height, mipmapped: true)
            descriptor.mipmapLevelCount = sheetTexture.solid.mipmapLevelCount
            descriptor.usage = [.shaderRead, .renderTarget]
            guard let new = pipelines.device.makeTexture(descriptor: descriptor) else { return nil }
            texture = new
        }
        (self.light, tileSize, self.colors, self.glow) = (light, sheet.tileSize, colors.revision, glow.revision)
        guard !area.isEmpty else { return }
        var pixels: [RGBA] = []
        pixels.reserveCapacity(area.width * area.height)
        for y in area.y..<area.maxY {
            for index in y * glow.width + area.x..<y * glow.width + area.maxX {
                let strength = glow.pixels[index].a
                pixels.append(strength == 0 ? .clear : colors.pixels[index].glowing(strength))
            }
        }
        pixels.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: area.width * 4)
        }
        sheetTexture.shrink(texture, around: area, on: pipelines, commands: commands)
    }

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

    func update(_ sheet: Sheet, beside texture: SheetTexture, commands: MTLCommandBuffer) {
        guard sheet.glow != nil else { return sheets[sheet.id] = nil }
        if sheets[sheet.id]?.shows(sheet) == true { return }
        sheets[sheet.id] = GlowTexture(sheet, beside: texture, after: sheets[sheet.id], on: pipelines, commands: commands)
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
