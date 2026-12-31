import Foundation
import simd
import Testing
@testable import Tile3D

/// What tests want to know about unwrapped faces.
nonisolated enum Unwrapped {
    /// Every layer of a scene that can have a texture of its own, with all of its faces.
    static func everything(in project: Project) -> [UUID: Set<Int>] {
        Dictionary(uniqueKeysWithValues: project.allLayers.filter(\.canUnwrap).map { ($0.id, Set($0.mesh.faces.indices)) })
    }

    /// How many spots of a texture several faces of one layer show. Looks at one spot in every pixel, which is on no edge.
    static func shared(in project: Project, on sheet: UUID) -> Int {
        guard let size = project.sheet(sheet) else { return 0 }
        var result = 0
        for layer in project.allLayers {
            var count = [UInt8](repeating: 0, count: size.width * size.height)
            for face in layer.mesh.faces where face.sheet == sheet {
                let outline = (0..<face.count).map { face.uv(at: $0) }, area = face.pixelArea.intersection(size.bounds)
                for y in area.y..<max(area.maxY, area.y) { for x in area.x..<max(area.maxX, area.x) where Mesh.contains(SIMD2(Float(x) + 0.47, Float(y) + 0.51), in: outline) { count[y * size.width + x] += 1 } }
            }
            result += count.count { $0 > 1 }
        }
        return result
    }

    /// Spots all over a face, with what they show.
    static func look(_ face: Face, of project: Project, _ pictures: [UUID: PixelImage]) -> [RGBA] {
        guard let picture = pictures[face.sheet], case let area = face.pixelArea else { return [] }
        return face.triangles.flatMap { triangle in
            (0..<9).flatMap { a in
                (0..<9 - a).map { b in
                    let share = (Float(a) + 0.31) / 9, other = (Float(b) + 0.27) / 9, place = face.uv(at: triangle.0) * (1 - share - other) + face.uv(at: triangle.1) * share + face.uv(at: triangle.2) * other
                    return picture[min(max(Int(place.x.rounded(.down)), area.x), area.maxX - 1), min(max(Int(place.y.rounded(.down)), area.y), area.maxY - 1)]
                }
            }
        }
    }

    /// The share of all spots on a model that look different.
    static func difference(_ old: Project, _ new: Project) -> Double {
        let pictures = [old, new].map { Dictionary(uniqueKeysWithValues: $0.sheets.map { ($0.id, $0.composite) }) }
        var count = 0, wrong = 0
        for (a, b) in zip(old.allLayers, new.allLayers) {
            for (first, second) in zip(a.mesh.faces, b.mesh.faces) {
                for (color, other) in zip(look(first, of: old, pictures[0]), look(second, of: new, pictures[1])) {
                    count += 1
                    if color != other { wrong += 1 }
                }
            }
        }
        return Double(wrong) / Double(max(count, 1))
    }
}

nonisolated extension Unwrapped {
    /// Where a face is, no matter which number it has.
    static func key(_ mesh: Mesh, _ face: Int) -> [SIMD3<Int32>] {
        mesh.positions(of: face).map { SIMD3<Int32>(($0 * 256).rounded(.toNearestOrAwayFromZero)) }.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) } + [SIMD3<Int32>((mesh.normal(of: face) * 8).rounded(.toNearestOrAwayFromZero))]
    }

    /// The same for models whose faces may come in another order. Looks at the same places in space, and returns nil when the shapes are different.
    static func difference(_ old: Mesh, _ first: [Sheet], _ new: Mesh, _ second: [Sheet]) -> Double? {
        guard old.faces.count == new.faces.count else { return nil }
        let pictures = [first, second].map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0.composite) }) }
        func color(_ mesh: Mesh, _ index: Int, _ point: SIMD3<Float>, _ pictures: [UUID: PixelImage]) -> RGBA? {
            let face = mesh.faces[index], area = face.pixelArea
            guard let picture = pictures[face.sheet], let place = mesh.textureCoordinate(on: index, at: point) else { return nil }
            return picture[min(max(Int(place.x.rounded(.down)), area.x), area.maxX - 1), min(max(Int(place.y.rounded(.down)), area.y), area.maxY - 1)]
        }
        var known: [[SIMD3<Int32>]: [Int]] = [:], count = 0, wrong = 0
        for face in new.faces.indices { known[key(new, face), default: []].append(face) }
        for index in old.faces.indices {
            guard let others = known[key(old, index)] else { return nil }
            // Where several faces are in the same place, one of them has to be the same.
            var least = Int.max, all = 0
            for other in others {
                var different = 0
                all = 0
                for triangle in old.faces[index].triangles {
                    let (a, b, c) = (old.position(old.faces[index][triangle.0]), old.position(old.faces[index][triangle.1]), old.position(old.faces[index][triangle.2]))
                    for x in 0..<8 {
                        for y in 0..<8 - x {
                            let share = (Float(x) + 0.31) / 8, rest = (Float(y) + 0.27) / 8, point = a * (1 - share - rest) + b * share + c * rest
                            all += 1
                            if color(old, index, point, pictures[0]) != color(new, other, point, pictures[1]) { different += 1 }
                        }
                    }
                }
                least = min(least, different)
            }
            (count, wrong) = (count + all, wrong + least)
        }
        return Double(wrong) / Double(max(count, 1))
    }
}

/// Faces that get a texture of their own.
struct UnwrapTests {
    /// A sheet of 8 by 8 tiles in which no two pixels of a tile are the same, so that nothing can move without being noticed.
    static let sheet: Sheet = {
        var image = PixelImage(width: 128, height: 128)
        image.edit { out in for index in out.indices { out[index] = RGBA(r: UInt8(index % 128 * 2), g: UInt8(index / 128 * 2), b: UInt8((index / 16 % 8 + index / 2048) * 16), a: 255) } }
        return Sheet(name: "Tiles", image: image, tileSize: 16)
    }()
    static let plain = Sheet.starter(palette: Palette.standard)

    static func project(_ mesh: Mesh, _ sheets: [Sheet] = [sheet]) -> Project {
        var layer = ModelLayer(name: "Thing", mesh: mesh)
        layer.mesh.weld()
        return Project(layers: [layer], sheets: sheets, palette: Palette.standard)
    }

    static func tile(_ x: Float, _ y: Float) -> [SIMD2<Float>] { [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero].map { $0 + SIMD2(x, y) * 16 } }

    /// Blocks of one unit without anything between them. Each side has another tile.
    static func blocks(_ places: [SIMD3<Float>], _ sheet: Sheet = sheet) -> Mesh {
        var mesh = Mesh()
        for place in places { mesh.addBlock(at: place, size: 1, uv: { tile(Float(BlockSide.allCases.firstIndex(of: $0)!), 1) }, sheet: sheet.id) }
        return mesh
    }

    static func solid(_ kind: SolidKind, _ size: SIMD3<Float>, detail: Int = 8, _ sheet: Sheet = sheet, tile: PixelPoint = PixelPoint(x: 2, y: 3)) -> Mesh {
        Solid(kind: kind, origin: .zero, size: size, detail: detail).mesh(brush: TileBrush(area: PixelRect(x: tile.x, y: tile.y, width: 1, height: 1)), sheet: sheet, tileLength: 1)
    }

    static func unwrapped(_ project: Project, detail: Int = 1) throws -> (project: Project, sheet: Sheet) {
        var result = project
        let id = result.unwrap(Unwrapped.everything(in: project), detail: detail, wholeLayers: true, named: "Thing")
        return (result, try #require(id.flatMap(result.sheet)))
    }

    /// Where a side of a model lies.
    static func place(_ mesh: Mesh, _ direction: SIMD3<Float>) -> TextureArea { TextureArea(of: mesh.faces.indices.filter { dot(mesh.normal(of: $0), direction) > 0.9 }.map { mesh.faces[$0] })! }

    /// How many pixels a unit gets on every face, at least and at most.
    static func density(_ mesh: Mesh) -> (least: Float, most: Float) {
        let all = mesh.faces.indices.flatMap { index in
            let face = mesh.faces[index], points = mesh.positions(of: index)
            return (0..<face.count).compactMap { corner -> Float? in
                let next = (corner + 1) % face.count, length = simd_distance(points[corner], points[next])
                // Nothing small is ever exact.
                return length * 16 < 6 ? nil : simd_distance(face.uv(at: corner), face.uv(at: next)) / length
            }
        }
        return (all.min() ?? 16, all.max() ?? 16)
    }

    // MARK: Places

    /// A box folds open around its front, and all of its sides stand upright.
    @Test func aBoxFoldsOpen() throws {
        let old = Self.project(Self.blocks([.zero])), (project, sheet) = try Self.unwrapped(old), mesh = project.layers[0].mesh
        let front = Self.place(mesh, .forward), right = Self.place(mesh, .right), left = Self.place(mesh, -.right), top = Self.place(mesh, .up), bottom = Self.place(mesh, -.up)
        #expect([front, right, left, top, bottom].allSatisfy { $0.size == SIMD2(16, 16) })
        #expect(right.min == front.min + SIMD2(16, 0) && left.min == front.min - SIMD2(16, 0) && top.min == front.min - SIMD2(0, 16) && bottom.min == front.min + SIMD2(0, 16))
        #expect(sheet.width == 64 && sheet.height == 64 && sheet.isUnwrapped && sheet.tileSize == 16 && project.layers[0].texture == sheet.id)
        // The sheet that the tiles came from is still there, and nothing on it has changed.
        #expect(project.sheets.count == 2 && project.sheets[0].composite.pixels == Self.sheet.composite.pixels)
        #expect(Unwrapped.shared(in: project, on: sheet.id) == 0 && Unwrapped.difference(old, project) == 0)
    }

    /// All walls of a house are one strip. Nothing is longer than the texture is wide.
    @Test func wallsStayTogether() throws {
        let old = Self.project(Self.blocks((0..<3).flatMap { x in (0..<2).map { SIMD3(Float(x), 0, Float($0)) } })), (project, sheet) = try Self.unwrapped(old), mesh = project.layers[0].mesh
        #expect(Self.place(mesh, .forward).size == SIMD2(48, 16) && Self.place(mesh, .up).size == SIMD2(48, 32))
        #expect(Self.place(mesh, .right).min == Self.place(mesh, .forward).min + SIMD2(48, 0))
        #expect(sheet.width * sheet.height <= 128 * 128 && Unwrapped.difference(old, project) == 0 && Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// No side is ever cut in two, as long as it fits.
    @Test(arguments: [SIMD3(1, 1, 1), SIMD3(2, 2, 2), SIMD3(3, 2, 2), SIMD3(4, 1, 2), SIMD3(5, 3, 4), SIMD3(1, 6, 1)] as [SIMD3<Int>], [1, 2]) func sidesStayWhole(size: SIMD3<Int>, detail: Int) throws {
        let places = (0..<size.x).flatMap { x in (0..<size.y).flatMap { y in (0..<size.z).map { SIMD3(Float(x), Float(y), Float($0)) } } }
        let old = Self.project(Self.blocks(places)), (project, sheet) = try Self.unwrapped(old, detail: detail), mesh = project.layers[0].mesh, sizes = SIMD3<Float>(size) * Float(16 * detail)
        for (way, across, up) in [(SIMD3<Float>.forward, sizes.x, sizes.y), (.right, sizes.z, sizes.y), (.up, sizes.x, sizes.z)] {
            #expect(Self.place(mesh, way).size == SIMD2(across, up) && Self.place(mesh, -way).size == SIMD2(across, up), "\(way)")
        }
        #expect(Unwrapped.difference(old, project) == 0 && Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// Where a wall meets the grid, its tiles have more corners, some of them in the middle of an edge. They still belong together.
    @Test func roundWallsAreOneStrip() throws {
        let old = Self.project(Self.solid(.cylinder, SIMD3(3, 3, 3))), (project, sheet) = try Self.unwrapped(old), mesh = project.layers[0].mesh
        let walls = mesh.faces.indices.filter { abs(mesh.normal(of: $0).y) < 0.1 }.map { mesh.faces[$0] }, area = try #require(TextureArea(of: walls))
        #expect(walls.count > 24 && area.size == SIMD2(8 * 16, 48) && sheet.width * sheet.height <= 256 * 64)
        #expect(Unwrapped.difference(old, project) < 0.02 && Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// The steps of some stairs are one strip as well. The large wall beside them has to wait, or it would take their place.
    @Test func stepsAreOneStrip() throws {
        let (project, sheet) = try Self.unwrapped(Self.project(Self.solid(.stairs, SIMD3(3, 3, 3)))), mesh = project.layers[0].mesh
        let steps = mesh.faces.indices.filter { mesh.normal(of: $0).z > 0.9 || mesh.normal(of: $0).y > 0.9 }.map { mesh.faces[$0] }
        #expect(TextureArea(of: steps)?.size == SIMD2(48, 96) && Self.place(mesh, .right).size == SIMD2(48, 48) && Self.place(mesh, -.right).size == SIMD2(48, 48))
        #expect(sheet.width * sheet.height <= 256 * 128)
    }

    /// Two pieces never come closer than the border around them, so engines can mix colors at an edge without reaching the next one.
    @Test func piecesKeepTheirDistance() throws {
        var places: [SIMD3<Float>] = []
        for x in 0..<4 { for z in 0..<3 { places.append(SIMD3(Float(x) * 2, 0, Float(z) * 2)) } }
        let (project, sheet) = try Self.unwrapped(Self.project(Self.blocks(places))), mesh = project.layers[0].mesh
        var owners = [Int](repeating: -1, count: sheet.width * sheet.height), closest = Int.max
        let parts = mesh.pieces
        #expect(parts.count == 12)
        for (number, part) in parts.enumerated() { for face in part { let area = mesh.faces[face].pixelArea; for y in area.y..<area.maxY { for x in area.x..<area.maxX { owners[y * sheet.width + x] = number } } } }
        for y in 0..<sheet.height {
            for x in 0..<sheet.width where owners[y * sheet.width + x] >= 0 {
                #expect(x >= 2 && y >= 2 && x < sheet.width - 2 && y < sheet.height - 2)
                for step in 1...3 where x + step < sheet.width { if case let other = owners[y * sheet.width + x + step], other >= 0, other != owners[y * sheet.width + x] { closest = min(closest, step) } }
            }
        }
        #expect(closest > 3)
    }

    // MARK: Pixels

    /// On something round, all sides get the same width. Without a picture they have square pixels.
    @Test(arguments: [6, 8, 12]) func roundThingsHaveSquarePixels(sides: Int) throws {
        let (project, sheet) = try Self.unwrapped(Self.project(Self.solid(.cylinder, SIMD3(2, 1, 2), detail: sides, Self.plain), [Self.plain])), mesh = project.layers[0].mesh
        let walls = mesh.faces.indices.filter { abs(mesh.normal(of: $0).y) < 0.1 }, widths = Set(walls.map { mesh.faces[$0].uvBounds }.map { $0.max.x - $0.min.x })
        #expect(widths.allSatisfy { $0 == $0.rounded() } && walls.allSatisfy { mesh.faces[$0].uvBounds.max.y - mesh.faces[$0].uvBounds.min.y == 16 })
        let density = Self.density(mesh)
        #expect(density.least > 14 && density.most < 18.5, "\(density)")
        #expect(Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// A picture keeps all of its rows and columns, also where they are closer together or farther apart than others.
    @Test(arguments: [SolidKind.ramp, .roof, .cylinder, .pyramid, .stairs, .box, .cone, .arch], [1, 2, 4]) func picturesLookTheSame(kind: SolidKind, detail: Int) throws {
        let old = Self.project(Self.solid(kind, kind == .box ? SIMD3(3, 2, 1) : SIMD3(2, 2, 2))), (project, sheet) = try Self.unwrapped(old, detail: detail)
        #expect(sheet.tileSize == 16 * detail && project.tileLength(of: sheet) == 1)
        // Along slanted edges, half a pixel belongs to somebody else.
        #expect(Unwrapped.difference(old, project) < ([.box, .stairs, .roof].contains(kind) ? 0.001 : 0.09), "\(Unwrapped.difference(old, project))")
        #expect(Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// Whole scenes, which are full of slopes, cut tiles and tiny parts.
    @Test(arguments: StarterScene.allCases, [1, 2]) func scenesLookTheSame(_ scene: StarterScene, detail: Int) throws {
        let old = try #require(scene.open()), (project, sheet) = try Self.unwrapped(old, detail: detail)
        #expect(Unwrapped.difference(old, project) < 0.02 && Unwrapped.shared(in: project, on: sheet.id) == 0)
        #expect(project.allLayers.allSatisfy { layer in !layer.canUnwrap || layer.mesh.faces.allSatisfy { $0.sheet == sheet.id || old.sheet($0.sheet)!.moving.contains { !$0.areas.isEmpty } } })
        let bounds = SIMD2(Float(sheet.width), Float(sheet.height))
        #expect(project.allLayers.flatMap(\.mesh.faces).filter { $0.sheet == sheet.id }.allSatisfy { all($0.uvBounds.min .>= 0) && all($0.uvBounds.max .<= bounds) })
        #expect(sheet.width.nonzeroBitCount == 1 && sheet.height.nonzeroBitCount == 1)
    }

    /// Light and clear pixels come along, and so does what several layers of a sheet show together.
    @Test func everythingOnASheetComesAlong() throws {
        var tiles = Self.sheet
        tiles.layers[0].image.clear(PixelRect(x: 4, y: 20, width: 5, height: 6))
        var above = PixelLayer(name: "Above", image: PixelImage(width: 128, height: 128))
        above.image.edit { out in for x in 0..<128 { out[24 * 128 + x] = RGBA(r: 255, g: 0, b: 255, a: 128) } }
        tiles.layers.append(above)
        tiles.setGlow(200, of: PixelMask(PixelRect(x: 0, y: 26, width: 128, height: 3)))
        let old = Self.project(Self.blocks([.zero]), [tiles]), (project, sheet) = try Self.unwrapped(old), light = try #require(sheet.glow?.image)
        #expect(Unwrapped.difference(old, project) == 0 && sheet.layers.count == 1)
        // In the hole, one can see through the line above it.
        #expect(light.pixels.count { $0.a == 200 } == 6 * 48 && sheet.composite.pixels.count { $0.a > 0 && $0.a < 255 } == 5)
    }

    /// Faces that show something that moves stay what they are, because it would stand still on a texture.
    @Test func movingTilesStay() throws {
        var tiles = Self.sheet
        tiles.moving = [MovingTile(width: 16, height: 16, frames: [PixelPoint(x: 0, y: 16), PixelPoint(x: 0, y: 32)])]
        let old = Self.project(Self.blocks([.zero]), [tiles]), (project, sheet) = try Self.unwrapped(old)
        #expect(project.layers[0].mesh.faces.count { $0.sheet == tiles.id } == 1 && project.layers[0].mesh.faces.count { $0.sheet == sheet.id } == 5)
        // They do not get there later, either.
        var next = project
        next.layers[0].mesh.updateVertices([0]) { $1.position.y -= 0.1 }
        let hasRoom = next.followTextures(since: project)
        #expect(hasRoom && next.layers[0].mesh.faces.count { $0.sheet == tiles.id } == 1)
    }

    /// Nothing gets a texture that would not fit into the memory of a small iPad.
    @Test func hugeTexturesAreRefused() {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 0, 60), SIMD3(60, 0, 60), SIMD3(60, 0, 0), .zero], uv: Self.tile(1, 1), sheet: Self.sheet.id)
        var project = Self.project(mesh)
        let before = project
        #expect(project.pixelCount(ofUnwrapped: Unwrapped.everything(in: project), detail: 8) == 60.0 * 60 * 128 * 128)
        let texture = project.unwrap(Unwrapped.everything(in: project), detail: 8, wholeLayers: true, named: "")
        #expect(texture == nil && project.sheets.count == 1 && project.layers[0].mesh.revision == before.layers[0].mesh.revision)
        let coarse = project.unwrap(Unwrapped.everything(in: project), detail: 1, wholeLayers: true, named: "")
        #expect(coarse != nil)
    }

    /// A rope is long and narrow, and so is its texture.
    @Test func narrowThingsNeedLittleRoom() throws {
        var mesh = Mesh()
        for x in 0..<40 { mesh.setFace([SIMD3(Float(x), 0, 0), SIMD3(Float(x + 1), 0, 0), SIMD3(Float(x + 1), 0.25, 0), SIMD3(Float(x), 0.25, 0)], uv: [SIMD2(16, 20), SIMD2(32, 20), SIMD2(32, 16), SIMD2(16, 16)], sheet: Self.sheet.id) }
        let (project, sheet) = try Self.unwrapped(Self.project(mesh))
        #expect(sheet.width * sheet.height <= 128 * 128 && Unwrapped.shared(in: project, on: sheet.id) == 0)
    }

    /// A picture with very many pixels goes onto a coarse texture as well. It gets as many as all others there, or the texture would have to be huge.
    @Test func finePicturesFitIn() throws {
        var photo = PixelImage(width: 512, height: 512)
        photo.edit { out in for index in out.indices { out[index] = RGBA(r: UInt8(index % 251), g: UInt8(index / 512 % 256), b: 90, a: 255) } }
        let fine = Sheet(name: "Photo", image: photo, tileSize: 16), (start, sheet) = try Self.unwrapped(Self.project(Self.blocks([.zero]), [Self.sheet, fine]))
        var project = start
        project.layers[0].mesh.setFace([SIMD3(3, 0, 0), SIMD3(4, 0, 0), SIMD3(4, 1, 0), SIMD3(3, 1, 0)], uv: [SIMD2(0, 512), SIMD2(512, 512), SIMD2(512, 0), .zero], sheet: fine.id)
        let hasRoom = project.followTextures(since: start), face = try #require(project.layers[0].mesh.faces.last)
        #expect(hasRoom && face.sheet == sheet.id && face.pixelArea.width == 16 && face.pixelArea.height == 16 && project.sheet(sheet.id)!.width <= 128)
    }

    // MARK: Again

    /// More pixels show the same picture, and with fewer ones it is the one from before.
    @Test func finerAndBack() throws {
        let old = Self.project(Self.blocks([.zero, SIMD3(1, 0, 0)])), (first, sheet) = try Self.unwrapped(old), (fine, other) = try Self.unwrapped(first, detail: 4), (again, last) = try Self.unwrapped(fine)
        #expect(other.id == sheet.id && other.tileSize == 64 && fine.sheets.count == 2 && last.id == sheet.id && last.tileSize == 16)
        #expect(Unwrapped.difference(old, fine) == 0 && Unwrapped.difference(old, again) == 0)
        #expect(again.layers[0].mesh.faces == first.layers[0].mesh.faces && last.composite.pixels == sheet.composite.pixels)
    }

    /// Several layers of a texture keep what was drawn on each of them.
    @Test func layersOfATextureStayApart() throws {
        var (project, sheet) = try Self.unwrapped(Self.project(Self.blocks([.zero])))
        var above = PixelLayer(name: "Above", image: PixelImage(width: sheet.width, height: sheet.height))
        let place = Self.place(project.layers[0].mesh, .forward)
        above.image[Int(place.min.x) + 3, Int(place.min.y) + 5] = .white
        project.sheets[1].layers.append(above)
        let (next, other) = try Self.unwrapped(project, detail: 2), there = Self.place(next.layers[0].mesh, .forward)
        #expect(other.layers.map(\.name) == ["Layer 1", "Above"] && other.layers[1].image.pixels.count { $0.a > 0 } == 4)
        #expect(other.layers[1].image[Int(there.min.x) + 6, Int(there.min.y) + 10] == .white && other.layers[0].image[Int(there.min.x) + 6, Int(there.min.y) + 10] != .white)
        sheet = other
    }

    /// Only some faces: they get a texture, and all others keep their tiles.
    @Test func singleFaces() throws {
        let old = Self.project(Self.blocks([.zero]))
        var project = old
        let mesh = old.layers[0].mesh, front = mesh.faces.indices.first { mesh.normal(of: $0).z > 0.9 }!, top = mesh.faces.indices.first { mesh.normal(of: $0).y > 0.9 }!
        let first = project.unwrap([old.layers[0].id: [front]], detail: 2, wholeLayers: false, named: "Door")
        let id = try #require(first)
        #expect(project.layers[0].texture == nil && project.layers[0].mesh.faces.count { $0.sheet == id } == 1 && Unwrapped.difference(old, project) == 0)
        // The next one goes onto the same texture, and nothing there has to move.
        let before = project.layers[0].mesh.faces[front], second = project.unwrap([old.layers[0].id: [top]], detail: 2, wholeLayers: false, named: "Window")
        #expect(second == id && project.sheets.count == 2 && project.layers[0].mesh.faces[front] == before && Unwrapped.difference(old, project) == 0)
        #expect(Unwrapped.shared(in: project, on: id) == 0 && project.layers[0].mesh.faces.count { $0.sheet == Self.sheet.id } == 4)
        // One that is as fine as something else needs another one.
        let fine = project.unwrap([old.layers[0].id: [top]], detail: 8, wholeLayers: false, named: "Window")
        #expect(fine != id && project.sheets.count == 3 && Unwrapped.difference(old, project) == 0)
    }
}
