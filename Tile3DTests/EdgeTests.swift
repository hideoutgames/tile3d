import Foundation
import simd
import Testing
@testable import Tile3D

/// Models that are hard to put into a texture with clean edges.
enum EdgeSample: String, CaseIterable, CustomTestStringConvertible {
    case cottage, tower, island, room, hero, pond, litPond, garden, turned, pieces, blocks, colors

    var testDescription: String { rawValue }

    @MainActor var project: Project {
        switch self {
        case .cottage: StarterScene.cottage.open()!
        case .tower: StarterScene.tower.open()!
        case .island: StarterScene.island.open()!
        case .room: StarterScene.room.open()!
        case .hero: StarterScene.hero.open()!
        case .pond: Self.waterside
        case .litPond: Self.lit(Self.waterside)
        case .garden: Self.greenhouse
        case .turned: Self.uneven
        case .pieces: Self.halves
        case .blocks: Self.stones
        case .colors: Self.plainColors
        }
    }

    /// Water, fire and grass that move.
    private static var waterside: Project {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        project.animate(Waterside.fire, onSheet: 0, with: .flicker)
        project.animate(Waterside.grass, onSheet: 0, with: .sway)
        return project
    }

    private static func lit(_ project: Project) -> Project {
        var project = project
        for area in project.sheets[0].moving[1].areas { project.sheets[0].setGlow(200, of: PixelMask(area)) }
        project.sheets[0].setGlow(90, of: PixelMask(PixelRect(x: 3, y: 2, width: 20, height: 9)))
        project.sheets[0].dropLostGlow()
        return project
    }

    /// Glass, leaves and plain colors from two sheets.
    @MainActor private static var greenhouse: Project { Look.garden() }

    static func square(_ x: Float, _ y: Float = 0) -> [SIMD3<Float>] { [SIMD3(x, y, 0), SIMD3(x + 1, y, 0), SIMD3(x + 1, y + 1, 0), SIMD3(x, y + 1, 0)] }

    static func corners(_ x: Float, _ y: Float, _ width: Float, _ height: Float) -> [SIMD2<Float>] { [SIMD2(x, y + height), SIMD2(x + width, y + height), SIMD2(x + width, y), SIMD2(x, y)] }

    /// Tiles that are turned, mirrored and cut, that show several tiles at once, that do not follow the pixels, and that show nothing but a point.
    private static var uneven: Project {
        var project = Project(layers: [ModelLayer(name: "Tiles")], sheets: [.tileSet], palette: [])
        let sheet = project.sheets[0].id, tile = corners(96, 0, 16, 16)
        func add(_ points: [SIMD3<Float>], _ uv: [SIMD2<Float>]) { project.layers[0].mesh.setFace(points, uv: uv, sheet: sheet) }
        for turn in 0..<4 {
            add(square(Float(turn) * 2), (0..<4).map { tile[($0 + turn) % 4] })
            add(square(Float(turn) * 2, 2), (0..<4).map { tile[(7 - $0 - turn) % 4] })
        }
        // Two tiles side by side, and four of them, which others show as well.
        add([SIMD3(0, 4, 0), SIMD3(2, 4, 0), SIMD3(2, 5, 0), SIMD3(0, 5, 0)], corners(96, 0, 32, 16))
        add([SIMD3(3, 4, 0), SIMD3(5, 4, 0), SIMD3(5, 6, 0), SIMD3(3, 6, 0)], corners(0, 48, 32, 32))
        // Neither of these follows the pixels, and the last one begins between two tiles.
        add(square(6, 4), corners(50.3, 1.7, 9.1, 12.45))
        add([SIMD3(8, 4, 0), SIMD3(9, 4.3, 0), SIMD3(8.7, 5, 0), SIMD3(8, 4.8, 0)], [SIMD2(66, 14.5), SIMD2(79.2, 10), SIMD2(75, 1.2), SIMD2(64, 3)])
        add(square(10, 4), corners(56, 72, 16, 16))
        add(Array(square(0, 7).prefix(3)), Array(corners(32, 16, 16, 16).prefix(3)))
        add(square(2, 7), Array(repeating: SIMD2(40, 40), count: 4))
        add(square(4, 7), corners(84, 20, 0, 9))
        return project
    }

    /// Halves of tiles that are next to each other on the sheet, but never on the model.
    private static var halves: Project {
        let colors = [RGBA(r: 200, g: 30, b: 30, a: 255), RGBA(r: 30, g: 60, b: 200, a: 255), RGBA(r: 40, g: 180, b: 60, a: 255), RGBA(r: 240, g: 220, b: 60, a: 255)]
        let image = PixelImage(width: 64, height: 64, pixels: (0..<64 * 64).map { place in
            var color = colors[place % 64 / 8 % 2 + place / 64 / 16 % 2 * 2]
            if (place % 64 + place / 64) % 2 == 0 { color.g += 12 }
            return color
        })
        var project = Project(layers: [ModelLayer(name: "Halves")], sheets: [Sheet(name: "Halves", image: image, tileSize: 16)], palette: [])
        for index in 0..<32 {
            let area = corners(Float(index % 8 * 8), Float(index / 8 * 16), 8, 16)
            project.layers[0].mesh.setFace(square(Float(index % 8) * 2, Float(index / 8) * 2), uv: area, sheet: project.sheets[0].id)
        }
        return project
    }

    /// Tiles of 18 pixels from two sheets.
    private static var stones: Project {
        var project = Project.blocks()
        for index in 0..<24 {
            let sheet = project.sheets[index % 2].id, uv = corners(Float(index % 9 * 18), Float(index / 9 * 18), 18, 18)
            project.layers[0].mesh.addBlock(at: SIMD3(Float(index % 6) * 2, 0, Float(index / 6) * 2), size: 1, uv: { _ in uv }, sheet: sheet)
        }
        return project
    }

    /// What most people begin with: every tile has one plain color.
    private static var plainColors: Project {
        var project = Project.starter()
        for index in 0..<9 {
            let uv = corners(Float(index % 8 * 16), Float(index * 5 % 8 * 16), 16, 16)
            project.layers[0].mesh.addBlock(at: SIMD3(Float(index), 0, 0), size: 1, uv: { _ in uv }, sheet: project.sheets[0].id)
        }
        return project
    }

    // MARK: Files

    static func file(_ project: Project, isClean: Bool = true, _ change: (inout ExportOptions) -> Void = { _ in }) throws -> Data {
        var options = ExportOptions()
        options.hasCleanEdges = isClean
        change(&options)
        return try GLBExporter.data(for: project, name: "Test", options: options)
    }

    static func model(_ project: Project, isClean: Bool = true, _ change: (inout ExportOptions) -> Void = { _ in }) throws -> EngineModel {
        try EngineModel(file(project, isClean: isClean, change))
    }
}

/// The texture of exported models, looked at the way engines do.
@MainActor
struct EdgeTests {
    // MARK: The same picture

    /// Places inside of a triangle, as shares of its corners.
    private static let spots: [SIMD3<Float>] = [SIMD3(0.34, 0.33, 0.33), SIMD3(0.9, 0.06, 0.04), SIMD3(0.05, 0.89, 0.06), SIMD3(0.07, 0.04, 0.89), SIMD3(0.48, 0.49, 0.03), SIMD3(0.02, 0.51, 0.47)]

    /// Files with and without clean edges have the same triangles in the same order, and all of them show the same, in every picture of a moving
    /// tile and with the same light.
    @Test(arguments: EdgeSample.allCases) func everythingShowsTheSameAsBefore(sample: EdgeSample) throws {
        let project = sample.project, new = try EdgeSample.model(project), old = try EdgeSample.model(project, isClean: false)
        #expect(new.triangles.count == old.triangles.count && new.materials.map(\.cutoff) == old.materials.map(\.cutoff))
        var worst = 0, different = 0, all = 0
        for (one, two) in zip(new.triangles, old.triangles) {
            for corner in [(one.a, two.a), (one.b, two.b), (one.c, two.c)] { worst = max(worst, Int(simd_distance(corner.0.place, corner.1.place) * Float(project.pixelsPerUnit) * 100)) }
            let (first, second) = (new.materials[one.material], old.materials[two.material])
            #expect(first.steps.count == second.steps.count && first.lightSteps.count == second.lightSteps.count && (first.light == nil) == (second.light == nil))
            func colors(_ model: EngineModel, _ triangle: EngineModel.Triangle, _ spot: SIMD3<Float>, _ step: Int, isLight: Bool) -> [SIMD4<Float>] {
                let material = model.materials[triangle.material], steps = isLight ? material.lightSteps : material.steps
                let picture = model.pictures[isLight ? material.light! : material.picture], uv = triangle.a.uv * spot.x + triangle.b.uv * spot.y + triangle.c.uv * spot.z + (steps.isEmpty ? .zero : steps[step])
                // Right between two pixels, either of them is fine.
                return [SIMD2<Float>(-1, -1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, 1)].map { picture.color(at: uv + $0 * 0.04 / picture.size, isSmooth: false) }
            }
            for step in 0..<max(first.steps.count, 1) {
                for spot in Self.spots {
                    for isLight in first.light == nil ? [false] : [false, true] {
                        let shown = colors(new, one, spot, step, isLight: isLight), expected = colors(old, two, spot, step, isLight: isLight)
                        // Alpha counts for clear pixels, and their color does not.
                        let isSame = shown.contains { a in expected.contains { b in abs(a.w - b.w) < 0.005 && (a.w == 0 || simd_distance(a.xyz, b.xyz) < 0.002) } }
                        all += 1
                        if !isSame { different += 1 }
                    }
                }
            }
        }
        #expect(different == 0, "\(different) of \(all) places look different")
        // Nothing has moved by more than a tenth of a pixel.
        #expect(worst <= 10)
    }

    // MARK: Clean edges

    /// The same model with a number instead of a color for every tile, in two shades. Red and green are the number.
    private static func numbered(_ project: Project) -> Project {
        var project = project
        for index in project.sheets.indices {
            let sheet = project.sheets[index], old = sheet.composite
            let pixels = old.pixels.enumerated().map { place, color in
                let x = place % old.width, y = place / old.width, number = y / sheet.tileSize * sheet.columns + x / sheet.tileSize
                return RGBA(r: UInt8(number % 16 * 16 + 8), g: UInt8(number / 16 % 16 * 16 + 8), b: (x + y) % 2 == 0 ? 60 : 200, a: color.a)
            }
            project.sheets[index].layers = [PixelLayer(name: "", image: PixelImage(width: old.width, height: old.height, pixels: pixels))]
        }
        return project
    }

    /// The share of samples along the edges of all triangles that find another tile, or a hole where none was painted. Engines read up to half
    /// a pixel of the picture that they use beyond an edge.
    private static func mistakes(_ model: EngineModel, level: Int, isSmooth: Bool) -> (colors: Double, holes: Double) {
        var all = 0, colors = 0, holes = 0
        for triangle in model.triangles {
            let material = model.materials[triangle.material], picture = model.pictures[material.picture]
            let corners = [triangle.a, triangle.b, triangle.c].map { $0.uv * picture.size }, turn = cross(corners[1] - corners[0], corners[2] - corners[0]).z
            guard abs(turn) > 0.5 else { continue }
            let own = picture.color(at: (triangle.a.uv + triangle.b.uv + triangle.c.uv) / 3, isSmooth: false)
            let low = simd_min(simd_min(corners[0], corners[1]), corners[2]), high = simd_max(simd_max(corners[0], corners[1]), corners[2])
            let isSolid = (Int(low.y)...Int(high.y - 0.05)).allSatisfy { y in (Int(low.x)...Int(high.x - 0.05)).allSatisfy { picture.image[$0, y].a > 250 } }
            for side in 0..<3 {
                let way = corners[(side + 1) % 3] - corners[side], length = simd_length(way), out = SIMD2(way.y, -way.x) / max(length, 1e-6) * (turn > 0 ? 1 : -1)
                guard length > 0.5 else { continue }
                for share in stride(from: Float(0.1), through: 0.9, by: 0.2) {
                    for beyond in [Float(-0.25), 0, 0.25, 0.5] {
                        let color = picture.color(at: (corners[side] + way * share + out * beyond * Float(1 << level)) / picture.size, level: level, isSmooth: isSmooth)
                        all += 1
                        if color.w < material.cutoff ?? 0 {
                            if isSolid { holes += 1 }
                        } else if abs(color.x - own.x) > 0.012 || abs(color.y - own.y) > 0.012 {
                            colors += 1
                        }
                    }
                }
            }
        }
        return (Double(colors) / Double(max(all, 1)), Double(holes) / Double(max(all, 1)))
    }

    /// Up close, no sample finds another tile, whatever the filter. In the next smaller copy hardly any does, and from far away much fewer than before.
    @Test(arguments: [EdgeSample.cottage, .tower, .island, .room, .hero, .pond, .blocks]) func noSampleFindsTheNextTile(sample: EdgeSample) throws {
        let project = Self.numbered(sample.project), new = try EdgeSample.model(project), old = try EdgeSample.model(project, isClean: false)
        for isSmooth in [false, true] {
            for level in 0...3 {
                let now = Self.mistakes(new, level: level, isSmooth: isSmooth), before = Self.mistakes(old, level: level, isSmooth: isSmooth)
                #expect(now.colors <= [0, 0.001, 0.07, 0.42][level], "level \(level): \(now.colors) instead of \(before.colors)")
                // Alpha is treated the same way, or solid tiles would get holes at their edges.
                if level < 3 { #expect(now.holes <= before.holes + 0.001, "level \(level): \(now.holes) holes instead of \(before.holes)") }
                #expect(now.colors + now.holes <= (before.colors + before.holes) * 0.8 + 0.001, "level \(level): \(now) instead of \(before)")
            }
        }
    }

    /// Two halves of a tile have nothing to do with each other unless the model says so.
    @Test func piecesOfATileAreKeptApart() throws {
        let project = EdgeSample.pieces.project, model = try EdgeSample.model(project), picture = model.pictures[0]
        for triangle in model.triangles {
            let own = picture.color(at: (triangle.a.uv + triangle.b.uv + triangle.c.uv) / 3, isSmooth: false), corners = [triangle.a.uv, triangle.b.uv, triangle.c.uv]
            for uv in corners {
                let out = (uv - corners.reduce(.zero, +) / 3) * picture.size, way = SIMD2<Float>(out.x > 0 ? 1.5 : -1.5, out.y > 0 ? 1.5 : -1.5) / picture.size
                let color = picture.color(at: uv + way, isSmooth: true)
                #expect(abs(color.x - own.x) < 0.01 && abs(color.z - own.z) < 0.01)
            }
        }
    }

    /// A tile that somebody has cut in two is still one picture in the file.
    @Test func cutTilesStayInOnePiece() throws {
        var project = Project(layers: [ModelLayer(name: "Wall")], sheets: [.tileSet], palette: [])
        let sheet = project.sheets[0].id
        project.layers[0].mesh.setFace([SIMD3(0, 0, 0), SIMD3(0.5, 0, 0), SIMD3(0.5, 1, 0), SIMD3(0, 1, 0)], uv: EdgeSample.corners(96, 0, 8, 16), sheet: sheet)
        project.layers[0].mesh.setFace([SIMD3(0.5, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0.5, 1, 0)], uv: EdgeSample.corners(104, 0, 8, 16), sheet: sheet)
        let model = try EdgeSample.model(project), picture = model.pictures[0]
        let all = model.triangles.flatMap { [$0.a, $0.b, $0.c] }.map { $0.uv * picture.size }, low = all.reduce(all[0], simd_min), high = all.reduce(all[0], simd_max)
        #expect(simd_distance(high - low, SIMD2(16, 16)) < 0.1)
        let shown = picture.image.cropped(to: PixelRect(x: Int(low.x), y: Int(low.y), width: 16, height: 16))
        #expect(shown.pixels == project.sheets[0].composite.cropped(to: PixelRect(x: 96, y: 0, width: 16, height: 16)).pixels)
    }

    /// Smooth filtering mixes in the color of clear pixels, and black ones would show as a dark rim.
    @Test func holesHaveNoDarkRim() throws {
        let project = EdgeSample.pond.project, model = try EdgeSample.model(project)
        let picture = model.pictures[0].image, clear = picture.pixels.filter { $0.a == 0 }
        #expect(!clear.isEmpty && !clear.contains(.clear))
        // Holes are still holes.
        #expect(picture.pixels.count { $0.a == 0 } > 100 && model.materials.contains { $0.cutoff == 0.5 })
    }

    // MARK: Sizes

    /// Every tile of a sheet, one block each.
    private static func fullModel(tileSize: Int, side: Int) -> Project {
        let image = PixelImage(width: side, height: side, pixels: (0..<side * side).map { place in
            let x = place % side, y = place / side, tile = y / tileSize * 31 + x / tileSize * 7
            return RGBA(r: UInt8(tile % 200 + 20), g: UInt8((x * 5 + y * 3) % 100 + 60), b: UInt8(tile * 3 % 180), a: 255)
        })
        var project = Project(layers: [ModelLayer(name: "All")], sheets: [Sheet(name: "All", image: image, tileSize: tileSize)], palette: [])
        var vertices: [Vertex] = [], faces: [Face] = []
        for index in 0..<(side / tileSize) * (side / tileSize) {
            let first = Int32(vertices.count), place = SIMD2(Float(index % (side / tileSize) * tileSize), Float(index / (side / tileSize) * tileSize))
            vertices += EdgeSample.square(Float(index % 100) * 2, Float(index / 100) * 2).map { Vertex(position: $0) }
            var face = Face(corners: SIMD4(first, first + 1, first + 2, first + 3), uv: .zero, sheet: project.sheets[0].id)
            for (corner, uv) in EdgeSample.corners(place.x, place.y, Float(tileSize), Float(tileSize)).enumerated() { face.setUV(uv, at: corner) }
            faces.append(face)
        }
        project.layers[0].mesh = Mesh(vertices: vertices, faces: faces)
        return project
    }

    /// Even when a model shows a whole sheet, no side gets more than twice as long, and large pictures only twice as large as a whole.
    @Test(arguments: [(8, 128), (8, 1024), (16, 128), (16, 512), (16, 2048), (18, 162), (24, 240), (32, 256), (64, 512), (128, 2048), (256, 4096)])
    func texturesStaySmall(tileSize: Int, side: Int) throws {
        let project = Self.fullModel(tileSize: tileSize, side: side), picture = try EdgeSample.model(project).pictures[0].image
        var longest = 1
        while longest < side { longest *= 2 }
        #expect(max(picture.width, picture.height) <= min(longest * 2, 8192) && picture.width * picture.height <= max(1 << 20, side * side * 2))
        // Some engines resize pictures of any other size.
        if picture.width != side { #expect([picture.width, picture.height].allSatisfy { $0 & ($0 - 1) == 0 }) }
    }

    @Test func sheetsStayTheSameWhereNothingIsGained() throws {
        // Plain colors need no border, because there is enough of each color around the middle of its tile.
        let colors = EdgeSample.colors.project
        #expect(try EdgeSample.model(colors).pictures[0].image.pixels == colors.sheets[0].composite.pixels)
        // Nothing is next to a picture that every tile shows as a whole.
        let crate = Self.fullModel(tileSize: 32, side: 32)
        #expect(try EdgeSample.model(crate).pictures[0].image.pixels == crate.sheets[0].composite.pixels)
        // A model with a few tiles does not have to bring the rest of the sheet along.
        var few = Project(layers: [ModelLayer(name: "Few")], sheets: [.tileSet], palette: [])
        few.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in EdgeSample.corners(96, 0, 16, 16) }, sheet: few.sheets[0].id)
        #expect(try EdgeSample.model(few).pictures[0].image.width == 32)
    }

    /// People open these pictures in a drawing app. Everything is in the same order as on the sheet, and nothing is there twice.
    @Test func tilesKeepTheirOrder() throws {
        for (tileSize, side) in [(16, 128), (32, 256), (18, 162)] {
            let project = Self.fullModel(tileSize: tileSize, side: side), model = try EdgeSample.model(project), size = model.pictures[0].size
            let places = stride(from: 0, to: model.triangles.count, by: 2).map { index in simd_min(simd_min(model.triangles[index].a.uv, model.triangles[index].b.uv), model.triangles[index].c.uv) * size }
            for (index, place) in places.enumerated().dropFirst() {
                let before = places[index - 1]
                #expect(place.y > before.y + 1 || abs(place.y - before.y) < 1 && place.x > before.x + Float(tileSize))
            }
            // Whole sheets keep their columns too.
            #expect(places.count { $0.x < Float(tileSize) } == side / tileSize)
        }
    }
}

/// Files of this app become what they were again.
@MainActor
struct EdgeImportTests {
    private static func read(_ data: Data, _ name: String = "Test.glb") async throws -> Project { try await Importing.read(data, name) }

    /// Another app may pass on the picture without the note.
    private static func withoutNote(_ data: Data) -> Data {
        var data = data
        while let range = data.range(of: Data("tEXtTile3D".utf8)) { data.replaceSubrange(range, with: Data("tEXxTile3D".utf8)) }
        return data
    }

    @Test(arguments: EdgeSample.allCases, [false, true]) func sheetsAndTilesComeBack(sample: EdgeSample, isFBX: Bool) async throws {
        let project = sample.project
        func back(isClean: Bool) async throws -> Project {
            var options = ExportOptions()
            options.hasCleanEdges = isClean
            return isFBX ? try await Self.read(FBXExporter.data(for: project, name: "Test", options: options), "Test.fbx") : try await Self.read(GLBExporter.data(for: project, name: "Test", options: options))
        }
        let new = try await back(isClean: true), old = try await back(isClean: false)
        #expect(new.sheets.map { [$0.width, $0.height, $0.tileSize] } == project.sheets.filter { project.usedSheets.contains($0.id) }.map { [$0.width, $0.height, $0.tileSize] })
        #expect(new.allLayers.map(\.name) == old.allLayers.map(\.name) && new.allLayers.map(\.mesh.faces.count) == old.allLayers.map(\.mesh.faces.count))
        // Plain colors get a tidy sheet of their own when nobody knows the one that they come from.
        guard sample != .colors else { return }
        var furthest: Float = 0, different = 0
        for (one, two) in zip(new.allLayers, old.allLayers) {
            for (first, second) in zip(one.mesh.faces, two.mesh.faces) {
                #expect(first.count == second.count && first.tints == second.tints)
                guard let sheet = new.sheet(first.sheet), let other = old.sheet(second.sheet) else { continue }
                let (colors, others) = (sheet.composite, other.composite)
                // Tiles that show less than a pixel or a plain color find a place of their own on it.
                let isAnywhere = simd_reduce_min(second.uvBounds.max - second.uvBounds.min) < 1.01 || others.isPlain(in: second.pixelArea)
                for corner in 0..<first.count where !isAnywhere { furthest = max(furthest, simd_reduce_max(simd_abs(first.uv(at: corner) - second.uv(at: corner)))) }
                first.forEachPixel(in: colors.bounds) { x, y in if colors[x, y] != others[x, y] || sheet.glow(at: PixelPoint(x: x, y: y)) != other.glow(at: PixelPoint(x: x, y: y)) { different += 1 } }
            }
        }
        #expect(different == 0 && furthest < 0.07, "\(different) pixels, \(furthest)")
    }

    @Test func aCrateStillHasSixTiles() async throws {
        var project = Project(layers: [ModelLayer(name: "Crate")], sheets: [.tileSet], palette: [])
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in EdgeSample.corners(96, 0, 16, 16) }, sheet: project.sheets[0].id)
        let data = try EdgeSample.file(project), picture = project.sheets[0].composite.cropped(to: PixelRect(x: 96, y: 0, width: 16, height: 16))
        for file in [data, Self.withoutNote(data)] {
            let back = try await Self.read(file), mesh = back.layers[0].mesh, sheet = back.sheets[0].composite
            #expect(mesh.faces.count == 6 && mesh.vertices.count == 8 && back.pixelsPerUnit == 16)
            #expect(mesh.faces.allSatisfy { sheet.cropped(to: $0.pixelArea).pixels == picture.pixels })
            #expect(simd_distance(mesh.bounds!.max - mesh.bounds!.min, .one) < 1e-5)
        }
    }

    /// Without the note, the model still looks the same, on a sheet with borders.
    @Test(arguments: [EdgeSample.cottage, .room, .hero, .blocks]) func modelsLookTheSameWithoutTheNote(sample: EdgeSample) async throws {
        let data = try EdgeSample.file(sample.project), new = try await Self.read(Self.withoutNote(data)), old = try await Self.read(EdgeSample.file(sample.project, isClean: false))
        #expect(new.allLayers.map(\.mesh.faces.count) == old.allLayers.map(\.mesh.faces.count) && new.pixelsPerUnit == old.pixelsPerUnit)
        for (one, two) in zip(new.allLayers, old.allLayers) {
            #expect(simd_distance(one.mesh.bounds!.max, two.mesh.bounds!.max) < 2e-3)
            for index in one.mesh.faces.indices {
                let first = Importing.color(new, one.mesh, index, SIMD2(0.31, 0.29)).color, second = Importing.color(old, two.mesh, index, SIMD2(0.31, 0.29)).color
                #expect(first == second || first.a == 0 && second.a == 0)
            }
        }
    }

    /// Nothing in a file can be trusted, and that includes the note.
    @Test func damagedNotesDoNoHarm() async throws {
        let data = try EdgeSample.file(EdgeSample.turned.project), start = try #require(data.range(of: Data("tEXtTile3D".utf8))?.upperBound)
        let length = try #require(data[start...].firstIndex(of: UInt8(ascii: "}"))) - start
        var dice = Dice(7)
        for round in 0..<60 {
            var file = data
            for _ in 0..<(1 + round % 4) {
                let digit = Array("0123456789,-]}e".utf8)[dice.roll(0...14)]
                file[start + dice.roll(1...length)] = digit
            }
            let back = try await Self.read(file)
            try Importing.expectUsable(back)
            #expect(back.allLayers.reduce(0) { $0 + $1.mesh.faces.count } == EdgeSample.turned.project.layers[0].mesh.faces.count)
        }
        // Numbers that no sheet can have
        let text = String(decoding: data[start + 1...start + length], as: UTF8.self)
        #expect(PNG.note(in: PNG.encode(PixelImage(width: 8, height: 8), note: text)) == text && PNG.note(in: PNG.encode(PixelImage(width: 8, height: 8))) == nil)
        for (old, new) in [("\"areas\":[", "\"areas\":[9223372036854775807,1,2,3,4,5,6,7,"), ("\"sheet\":[", "\"sheet\":[-4,"), ("\"tile\":16", "\"tile\":0"), ("\"picture\":[", "\"picture\":[1,")] {
            let note = text.replacing(old, with: new), image = PixelImage(width: 64, height: 64)
            #expect(note != text && SheetNote(in: PNG.encode(image, note: note), of: image) == nil)
        }
    }
}

/// Tiles that lie on others.
struct TileStackTests {
    private static let sheet = Sheet.tileSet

    private static func layer(_ name: String, _ build: (inout Mesh) -> Void) -> ModelLayer {
        var layer = ModelLayer(name: name)
        build(&layer.mesh)
        return layer
    }

    private static func project(_ layers: [ModelLayer]) -> Project { Project(layers: layers, sheets: [sheet], palette: []) }

    private static let wall = layer("Wall") { mesh in
        for x in 0..<4 { for y in 0..<4 { mesh.setFace(EdgeSample.square(Float(x), Float(y)), uv: EdgeSample.corners(64, 48, 16, 16), sheet: sheet.id) } }
    }

    private static func poster(_ name: String = "Poster", at place: SIMD2<Float> = SIMD2(1.25, 1.5), isTurnedAway: Bool = false) -> ModelLayer {
        layer(name) { mesh in
            for x in 0..<2 {
                let corners = EdgeSample.square(place.x + Float(x), place.y)
                mesh.setFace(isTurnedAway ? corners.reversed() : corners, uv: EdgeSample.corners(96, 0, 16, 16), sheet: sheet.id)
            }
        }
    }

    /// How far every point of each part is in front of where it was, in pixels.
    private static func heights(_ project: Project, along axis: Int = 2, _ change: (inout ExportOptions) -> Void = { _ in }) throws -> [String: Set<Int>] {
        var options = ExportOptions()
        change(&options)
        let scene = try ExportScene(project, options: options, rotation: .quaternion)
        return Dictionary(uniqueKeysWithValues: scene.parts.compactMap { part in
            part.mesh.map { mesh in (part.name, Set(mesh.faces.indices.flatMap { face in
                zip(mesh.faces[face].indices, part.original!.faces[face].indices).map { Int(((mesh.position($0) - part.original!.position($1))[axis] * 16 / options.scale * 1000).rounded()) }
            })) }
        })
    }

    @Test func theUpperOneIsAFiftiethOfAPixelInFront() throws {
        #expect(try Self.heights(Self.project([Self.wall, Self.poster()])) == ["Wall": [0], "Poster": [20]])
        // Whatever is drawn last is on top, whichever layer that is.
        #expect(try Self.heights(Self.project([Self.poster(), Self.wall]))["Poster"] == [0])
        let three = try Self.heights(Self.project([Self.wall, Self.poster(), Self.poster("Note", at: SIMD2(1.5, 1.75))]))
        #expect(three["Poster"] == [20] && three["Note"] == [40])
        // The distance belongs to the pixels, so it grows with the model.
        #expect(try Self.heights(Self.project([Self.wall, Self.poster()])) { $0.scale = 12 } == ["Wall": [0], "Poster": [20]])
        #expect(try Self.heights(Self.project([Self.wall, Self.poster()])) { $0.hasCleanEdges = true; $0.includesRig = false }["Poster"] == [20])
    }

    @Test func surfacesStayClosed() throws {
        // Only a part of this layer lies on the wall. All of its tiles still share their points.
        let ledge = Self.layer("Ledge") { mesh in
            for x in 2..<7 { mesh.setFace(EdgeSample.square(Float(x), 1), uv: EdgeSample.corners(0, 0, 16, 16), sheet: Self.sheet.id) }
        }
        let project = Self.project([Self.wall, ledge]), scene = try ExportScene(project, options: ExportOptions(), rotation: .quaternion)
        let mesh = try #require(scene.parts.first { $0.name == "Ledge" }?.mesh)
        #expect(mesh.vertices.count == 12 && Set(mesh.vertices.map { ($0.position.z * 800).rounded() }) == [0, 1])
        // A block that is flush with the wall gets a little deeper, and its sides go along.
        let block = Self.layer("Block") { $0.addBlock(at: SIMD3(1, 1, -1), size: 1, uv: { _ in EdgeSample.corners(0, 0, 16, 16) }, sheet: Self.sheet.id) }
        let flush = try ExportScene(Self.project([Self.wall, block]), options: ExportOptions(), rotation: .quaternion).parts.first { $0.name == "Block" }!.mesh!
        #expect(flush.vertices.count == 8 && flush.vertices.count { $0.position.z > 0 } == 4)
    }

    @Test func blocksThatTouchStayWhereTheyAre() throws {
        func block(_ name: String, _ place: SIMD3<Float>) -> ModelLayer { Self.layer(name) { $0.addBlock(at: place, size: 1, uv: { _ in EdgeSample.corners(0, 0, 16, 16) }, sheet: Self.sheet.id) } }
        let project = Self.project([block("A", .zero), block("B", .right), block("C", .up), block("D", SIMD3(0.5, 0.25, 1))])
        for axis in 0..<3 { #expect(try Self.heights(project, along: axis).values.allSatisfy { $0 == [0] }) }
    }

    /// A tile reaches into several cells of the table that finds the others, and must not take itself for one of them.
    @Test func tilesOnTheirOwnStayWhereTheyAre() {
        for number in 0..<300 {
            let place = SIMD3(Float(number % 10) * 1.7, Float(number / 10) * 0.9, Float(number % 7) * 2.3)
            var mesh = Mesh()
            mesh.setFace(EdgeSample.square(0).map { $0 + place }, uv: EdgeSample.corners(0, 0, 16, 16), sheet: Self.sheet.id)
            var stack = TileStack([mesh], pixel: 1 / 16)
            #expect(stack.add(&mesh, normals: mesh.normals, at: .zero) == nil)
        }
    }

    /// Something flat on the back of a wall is meant to be seen from there.
    @Test func postersOnTheInsideStandOutToo() throws {
        #expect(try Self.heights(Self.project([Self.wall, Self.poster(isTurnedAway: true)])) == ["Wall": [0], "Poster": [-20]])
    }

    /// Two things in the same layer, where the canvas also draws the later one on top.
    @Test func tilesOfOneLayerAreStackedToo() throws {
        var layer = Self.wall
        layer.mesh.append(Self.poster().mesh)
        #expect(try Self.heights(Self.project([layer])) == ["Wall": [0, 20]])
        // This one shares two points with a tile that it covers, so it gets some of its own.
        var shelf = Self.layer("Shelf") { mesh in
            mesh.setFace(EdgeSample.square(0), uv: EdgeSample.corners(0, 0, 16, 16), sheet: Self.sheet.id)
            mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0.5, 0), SIMD3(0, 0.5, 0)], uv: EdgeSample.corners(96, 0, 16, 8), sheet: Self.sheet.id)
        }
        #expect(shelf.mesh.vertices.count == 6)
        shelf.mesh.updateVertices([0]) { $1.setWeight(1, of: 0) }
        let mesh = try ExportScene(Self.project([shelf]), options: ExportOptions(), rotation: .quaternion).parts[0].mesh!
        #expect(mesh.faces[0].indices.allSatisfy { mesh.position($0).z == 0 } && mesh.faces[1].indices.allSatisfy { mesh.position($0).z > 0.001 })
    }

    /// Bent ground with a path on top: both consist of the same uneven tiles.
    @Test func unevenGroundWorksToo() throws {
        func height(_ x: Int, _ z: Int) -> Float { sin(Float(x) * 0.9) * cos(Float(z) * 1.3) * 0.4 }
        let ground = Self.layer("Ground") { mesh in
            for x in 0..<6 { for z in 0..<6 {
                mesh.setFace([(x, z + 1), (x + 1, z + 1), (x + 1, z), (x, z)].map { SIMD3(Float($0.0), height($0.0, $0.1), Float($0.1)) }, uv: EdgeSample.corners(0, 0, 16, 16), sheet: Self.sheet.id)
            } }
        }
        var path = ground
        (path.id, path.name) = (UUID(), "Path")
        path.mesh.removeFaces(Set(path.mesh.faces.indices.filter { $0 % 6 > 2 }))
        let scene = try ExportScene(Self.project([ground, path]), options: ExportOptions(), rotation: .quaternion), raised = scene.parts[1]
        for (index, face) in raised.mesh!.faces.enumerated() {
            for (a, b, c) in face.triangles {
                let old = [a, b, c].map { raised.original!.position(raised.original!.faces[index][$0]) }, new = [a, b, c].map { raised.mesh!.position(face[$0]) }
                let normal = simd_normalize(cross(old[1] - old[0], old[2] - old[0]))
                // Every corner is far enough in front of every triangle that it belongs to, and not much farther.
                #expect(zip(old, new).allSatisfy { dot($1 - $0, normal) > 0.0012 && simd_distance($0, $1) < 0.0025 })
            }
        }
        #expect(Set(raised.mesh!.faces.flatMap(\.indices)).count == raised.original!.vertices.count)
    }

    /// Bones take their tiles along, so what lies on top at rest stays there.
    @Test func charactersKeepTheirWeights() throws {
        var body = RigidPartTests.rigged(Body.grown, .person), patch = body.layers[0]
        (patch.id, patch.name) = (UUID(), "Patch")
        patch.mesh = patch.mesh.extracting(patch.mesh.faces.indices.filter { patch.mesh.normal(of: $0).z > 0.9 })
        body.layers.append(patch)
        let scene = try ExportScene(body, options: ExportOptions(), rotation: .quaternion), part = try #require(scene.parts.first { $0.name == "Patch" }), mesh = try #require(part.mesh)
        #expect(part.rig != nil && part.influences.count == mesh.vertices.count)
        #expect(mesh.faces.indices.allSatisfy { index in dot(mesh.position(mesh.faces[index][0]) - part.original!.position(part.original!.faces[index][0]), part.normals[index]) > 0 })
        try ImportRoundTripTests.Format.allCases.forEach { _ = try $0.write(body) }
    }

    // MARK: On the screen

    /// How many pixels show the wall right where the poster is.
    private static func flicker(_ project: Project, isClean: Bool) throws -> Int {
        let model = try EdgeSample.model(project, isClean: isClean) { $0.isDoubleSided = true }
        var wrong = 0
        for step in 0..<6 {
            let camera = OrbitCamera(target: SIMD3(2, 2, 0), yaw: Float(step) * 0.21 - 0.5, pitch: 0.1 + Float(step) * 0.07, distance: 6 + Float(step) * 4)
            let image = model.draw(camera, width: 200, height: 200, filter: EngineFilter(isSmooth: false, hasCopies: false))
            for (index, number) in image.triangles.enumerated() where number >= 0 {
                let ray = camera.ray(through: CGPoint(x: Double(index % 200) + 0.5, y: Double(index / 200) + 0.5), in: CGSize(width: 200, height: 200)), place = ray.point(at: -ray.origin.z / ray.direction.z)
                let isPoster = place.x > 1.3 && place.x < 3.2 && place.y > 1.55 && place.y < 2.45, triangle = model.triangles[Int(number)]
                // The wall consists of 32 triangles and comes first.
                if isPoster, Int(number) < 32, triangle.a.place.z == 0 { wrong += 1 }
            }
        }
        return wrong
    }

    @Test func nothingFlickers() throws {
        var project = Self.project([Self.wall, Self.poster()])
        // Corners at uneven places, like after moving something by hand, are what chips round differently.
        project.layers[1].mesh.updateVertices(0..<6) { $1.position += SIMD3(0.013, 0.027, 0) }
        #expect(try Self.flicker(project, isClean: false) > 100)
        #expect(try Self.flicker(project, isClean: true) == 0)
    }
}
