import CoreGraphics
import Foundation
import Metal
import simd
import Testing
import UIKit
@testable import Tile3D

/// Scenes and pictures for checking how things look.
@MainActor
enum Look {
    nonisolated static let folder = ProcessInfo.processInfo.environment["PICTURES"].map { URL(filePath: $0) }

    static func save(_ image: PixelImage, _ name: String) throws {
        guard let folder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try image.pngData.write(to: folder.appending(path: "\(name).png"))
    }

    static func project(at url: URL) throws -> Project { try ProjectPackage.read(FileWrapper(url: url)) }

    static func colors(dark: Bool = false) -> CanvasColors {
        CanvasColors(UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
    }

    static func camera(_ project: Project, yaw: Float = 0.6, pitch: Float = 0.5, closer: Float = 1) -> OrbitCamera {
        var camera = OrbitCamera(yaw: yaw, pitch: pitch)
        if let bounds = project.bounds { camera.frame(bounds) }
        camera.distance /= closer
        return camera
    }

    static func frame(_ project: Project, _ camera: OrbitCamera, dark: Bool = false) -> SceneFrame {
        SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: colors(dark: dark))
    }

    /// Prepares everything that the canvas shows.
    static func encode(
        _ frame: SceneFrame, width: Int = 1210, height: Int = 834, scale: Int = 2, detail: ImageDetail = .full
    ) throws -> (texture: any MTLTexture, commands: any MTLCommandBuffer) {
        let renderer = try #require(Renderer.pictures), commands = try #require(renderer.makeCommandBuffer())
        let result = try #require(renderer.pipelines.texture(Renderer.colorFormat, width: width * scale, height: height * scale, storage: .shared))
        renderer.draw(frame, size: CGSize(width: width * scale, height: height * scale), scale: Float(scale), detail: detail, commands: commands) { result }
        return (result, commands)
    }

    static func canvas(_ frame: SceneFrame, width: Int = 1210, height: Int = 834, scale: Int = 2, detail: ImageDetail = .full) throws -> PixelImage {
        let (texture, commands) = try encode(frame, width: width, height: height, scale: scale, detail: detail)
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.error == nil)
        return Renderer.image(from: texture)
    }

    // MARK: Scenes

    static func tile(_ column: Int, _ row: Int, size: Int = 16) -> [SIMD2<Float>] {
        let low = SIMD2(Float(column * size), Float(row * size)), length = Float(size)
        return [low + SIMD2(0, length), low + SIMD2(length, length), low + SIMD2(length, 0), low]
    }

    static func cube() -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh.addBlock(at: SIMD3(-0.5, 0, -0.5), size: 1, uv: { _ in tile(1, 2) }, sheet: sheet)
        return project
    }

    /// A small tower on an island, from textured blocks.
    static func castle() -> Project {
        var project = Project.blocks()
        let stone = project.sheets[0].id, sand = project.sheets[1].id
        func block(_ x: Int, _ y: Int, _ z: Int, _ column: Int, _ row: Int, _ sheet: UUID) {
            project.layers[0].mesh.addBlock(at: SIMD3(Float(x), Float(y), Float(z)), size: 1, uv: { _ in tile(column, row, size: 18) }, sheet: sheet)
        }
        for x in -3..<4 { for z in -3..<4 where abs(x) + abs(z) < 6 { block(x, 0, z, 1, 1, sand) } }
        for y in 1..<5 { for x in -1..<2 { for z in -1..<2 where x != 0 || z != 0 { block(x, y, z, 2, 1, stone) } } }
        for (x, z) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] { block(x, 5, z, 1, 1, stone) }
        for x in 2..<4 { block(x, 1, 2, 1, 1, stone) }
        block(3, 2, 2, 1, 1, stone)
        block(-3, 1, 1, 1, 1, stone)
        return project
    }

    /// The same shapes in plain white, where nothing but light is left.
    static func plaster() -> Project {
        var project = castle()
        let sheet = Project.starter().sheets[0]
        project.sheets = [sheet]
        project.pixelsPerUnit = 16
        let mesh = project.layers[0].mesh
        project.layers[0].mesh = Mesh(vertices: mesh.vertices, faces: mesh.faces.map { face in
            var face = face
            face.sheet = sheet.id
            for (corner, uv) in tile(0, 7).enumerated() { face.setUV(uv, at: corner) }
            return face
        })
        return project
    }

    /// Glass, leaves and slopes on a floor.
    static func garden() -> Project {
        var project = Project.starter()
        let colors = project.sheets[0].id
        var image = PixelImage(width: 64, height: 16)
        image.edit { out in
            for y in 0..<16 {
                for x in 0..<16 {
                    let isFrame = x == 0 || y == 0 || x == 15 || y == 15
                    out[y * 64 + x] = isFrame ? RGBA(r: 235, g: 240, b: 250, a: 255) : RGBA(r: 120, g: 190, b: 240, a: x + y > 12 && x + y < 16 ? 150 : 90)
                    let leaf = (x * 7 + y * 13 + x * y) % 5
                    out[y * 64 + 16 + x] = leaf < 2 ? .clear : leaf == 2 ? RGBA(r: 60, g: 130, b: 60, a: 255) : RGBA(r: 100, g: 180, b: 80, a: 255)
                    out[y * 64 + 32 + x] = (x + y) % 2 == 0 ? .black : .white
                    out[y * 64 + 48 + x] = RGBA(r: 255, g: 0, b: 255, a: 255)
                }
            }
        }
        let sheet = Sheet(name: "Garden", image: image, tileSize: 16)
        project.sheets.append(sheet)
        func quad(_ points: [SIMD3<Float>], _ column: Int, _ id: UUID, row: Int = 0) { project.layers[0].mesh.setFace(points, uv: tile(column, row), sheet: id) }
        for x in -4..<4 {
            for z in -3..<3 {
                let x = Float(x), z = Float(z)
                quad([SIMD3(x, 0, z + 1), SIMD3(x + 1, 0, z + 1), SIMD3(x + 1, 0, z), SIMD3(x, 0, z)], 6, colors, row: 1)
            }
        }
        for side in 0..<3 {
            project.layers[0].mesh.addBlock(at: SIMD3(-3 + Float(side) * 0.0, Float(side == 1 ? 1 : 0), side == 2 ? 1 : 0), size: 1, uv: { _ in tile(0, 0) }, sheet: sheet.id)
        }
        project.layers[0].mesh.addBlock(at: SIMD3(1, 1, -1), size: 1, uv: { _ in tile(1, 0) }, sheet: sheet.id)
        project.layers[0].mesh.addBlock(at: SIMD3(1.25, 0, -0.75), size: 0.5, uv: { _ in tile(0, 6) }, sheet: colors)
        project.layers[0].mesh.addBlock(at: SIMD3(-1.5, 0, -2.5), size: 1.5, uv: { _ in tile(3, 1) }, sheet: colors)
        quad([SIMD3(2.5, 0, 2), SIMD3(3.5, 0, 2), SIMD3(3.5, 1, 1), SIMD3(2.5, 1, 1)], 2, sheet.id)
        quad([SIMD3(-0.5, 0, 2.5), SIMD3(0.8, 0, 2), SIMD3(0.8, 1, 2), SIMD3(-0.5, 1, 2.5)], 1, sheet.id)
        return project
    }

    /// Rolling ground with as many tiles as asked for.
    static func hills(tiles: Int) -> Project {
        var project = Project.blocks()
        let sheet = project.sheets[0].id, side = Int(Double(tiles).squareRoot())
        var vertices: [Vertex] = [], faces: [Face] = []
        func height(_ x: Int, _ z: Int) -> Float { (sin(Float(x) * 0.21) * cos(Float(z) * 0.17) * 3).rounded() + 4 }
        for z in 0...side { for x in 0...side { vertices.append(Vertex(position: SIMD3(Float(x - side / 2), height(x, z), Float(z - side / 2)))) } }
        for z in 0..<side {
            for x in 0..<side {
                let a = z * (side + 1) + x, b = a + side + 1
                var face = Face(corners: SIMD4(Int32(b), Int32(b + 1), Int32(a + 1), Int32(a)), uv: .zero, sheet: sheet)
                for (corner, uv) in tile((x + z) % 4, (x / 5 + z / 7) % 4, size: 18).enumerated() { face.setUV(uv, at: corner) }
                faces.append(face)
            }
        }
        project.layers[0].mesh = Mesh(vertices: vertices, faces: faces)
        return project
    }
}

@MainActor
struct LookTests {
    /// The color that most of a small area has.
    private func color(_ image: PixelImage, _ point: SIMD3<Float>, _ camera: OrbitCamera) throws -> RGBA {
        let place = try #require(camera.project(point, in: CGSize(width: image.width, height: image.height)))
        return image[Int(place.x), Int(place.y)]
    }

    private func brightness(_ color: RGBA) -> Float { dot(color.vector.xyz, SIMD3(0.3, 0.59, 0.11)) }

    private func picture(_ frame: SceneFrame, side: Int = 400) throws -> PixelImage {
        try #require(Renderer.pictures?.picture(of: frame, width: side, height: side))
    }

    @Test func colorsStayExactWithoutLight() throws {
        let project = Look.cube()
        var frame = Look.frame(project, Look.camera(project))
        frame.isLit = false
        let picture = try picture(frame), painted = project.sheets[0].composite[20, 36]
        for point in [SIMD3<Float>(0, 1, 0), SIMD3(0.5, 0.5, 0), SIMD3(0, 0.5, 0.5)] {
            #expect(try color(picture, point, frame.camera) == painted)
        }
    }

    @Test func everySideOfABlockHasItsOwnTone() throws {
        let project = Look.cube()
        var frame = Look.frame(project, Look.camera(project))
        let painted = brightness(project.sheets[0].composite[20, 36])
        for quarter in 0..<4 {
            frame.camera.yaw = 0.785 + Float(quarter) * .pi / 2
            let picture = try picture(frame), back = frame.camera.back
            let sides = [SIMD3<Float>(back.x > 0 ? 0.5 : -0.5, 0.6, 0), SIMD3(0, 0.6, back.z > 0 ? 0.5 : -0.5)]
            let tones = try ([SIMD3(0, 1, 0)] + sides).map { brightness(try color(picture, $0, frame.camera)) / painted }.sorted()
            #expect(tones[2] > 0.97)
            #expect(tones[2] - tones[1] > 0.08)
            #expect(tones[1] - tones[0] > 0.06)
            #expect(tones[0] > 0.5)
        }
    }

    /// The grid for drawing is there wherever people look: close up, and far away from the middle of the world.
    @Test func gridsForDrawingAreNeverOutOfSight() throws {
        let project = Look.cube()
        for (target, distance) in [(SIMD3<Float>(0, 1, 0), Float(12)), (SIMD3(0.5, 2, 0.5), 1.5), (SIMD3(40, 6, -25), 12), (SIMD3(-9, 1, 300), 60)] {
            for orientation in [WorkPlane.Orientation.floor, .front, .side] {
                for isFlat in [false, true] {
                    var camera = OrbitCamera(target: target, yaw: 0.7, pitch: 0.5, distance: distance), plane = WorkPlane(orientation)
                    camera.isOrthographic = isFlat
                    // Somebody has moved it a little toward the viewer.
                    plane.move(to: target + plane.normal * distance * 0.2)
                    var frame = Look.frame(project, camera)
                    frame.overlay.showsGrid = true
                    let before = try Look.canvas(frame, width: 300, height: 200, scale: 1)
                    frame.plane = plane
                    let after = try Look.canvas(frame, width: 300, height: 200, scale: 1)
                    var seen = 0
                    for y in 70..<130 {
                        for x in 100..<200 {
                            let old = before[x, y], new = after[x, y]
                            if abs(Int(old.r) - Int(new.r)) > 2 || abs(Int(old.b) - Int(new.b)) > 2 { seen += 1 }
                        }
                    }
                    #expect(seen > 4500, "\(orientation) at \(target) from \(distance): \(seen) of 6000")
                }
            }
        }
    }

    /// However far away somebody goes, the floor has lines, and never so many that all of it gets gray.
    @Test func theGridNeverEnds() throws {
        var frame = Look.frame(Look.cube(), OrbitCamera(target: .zero, yaw: 0.6, pitch: 0.6))
        for isFlat in [false, true] {
            frame.camera.isOrthographic = isFlat
            for distance in [Float(12), 60, 400, 1_500, 6_000, 25_000, OrbitCamera.distanceRange.upperBound] {
                frame.camera.distance = distance
                frame.overlay.showsGrid = false
                let before = try Look.canvas(frame, width: 300, height: 200)
                frame.overlay.showsGrid = true
                let after = try Look.canvas(frame, width: 300, height: 200), all = before.width * (before.height - 200)
                var lines = 0
                for y in 200..<before.height { for x in 0..<before.width where abs(Int(before[x, y].g) - Int(after[x, y].g)) > 5 { lines += 1 } }
                #expect(all / 60..<all / 3 ~= lines, "\(lines) of \(all) from \(distance), \(isFlat)")
            }
        }
    }

    @Test func shadowsFallAwayFromTheSun() throws {
        let project = Look.cube()
        var frame = Look.frame(project, Look.camera(project, pitch: 1.2))
        let sun = frame.light.direction, away = -SIMD3(sun.x, 0, sun.z) / sun.y
        let shaded = SIMD3<Float>(0.3, 0, -0.3) + away * 0.9, lit = -away * 1.6
        var picture = try picture(frame)
        #expect(try color(picture, shaded, frame.camera).a > 60)
        #expect(try color(picture, lit, frame.camera).a < 8)
        frame.light.castsShadows = false
        picture = try self.picture(frame)
        #expect(try color(picture, shaded, frame.camera) == .clear)
    }

    /// At the foot of a wall, a shadow can be thinner than the pixels of the map that knows about it. In a flat view it is still one line, and it
    /// must not turn into a row of dashes that wander along the wall while the view turns.
    @Test(arguments: [0.04, 0.055, 0.08] as [Float]) func thinShadowsHaveNoGaps(pitch: Float) throws {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh.addBlocks(at: SIMD3(-6, 0, -1), count: SIMD3(12, 2, 1), size: 1, uv: { _, _ in Look.tile(0, 7) }, sheet: sheet)
        for x in -8..<8 {
            for z in -3..<4 {
                let x = Float(x), z = Float(z)
                project.layers[0].mesh.setFace([SIMD3(x, 0, z + 1), SIMD3(x + 1, 0, z + 1), SIMD3(x + 1, 0, z), SIMD3(x, 0, z)], uv: Look.tile(0, 7), sheet: sheet)
            }
        }
        // The sun stands high behind the wall, so only a narrow strip in front of it is in the dark.
        let sun = SceneLight(yaw: .pi - 0.4, pitch: 1.3), reach = 2 / tan(sun.pitch) * cos(0.4), size = CGSize(width: 605, height: 417)
        for turn in 0..<4 {
            for isFine in [true, false] {
                var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 0.5, 0.5), yaw: 0.05 + Float(turn) * 0.011, pitch: pitch, distance: 14))
                frame.light = sun
                let image = try Look.canvas(frame, width: 605, height: 417, scale: 2, detail: ImageDetail(isFine: isFine))
                func brightness(_ x: Float, _ z: Float) throws -> UInt8 {
                    let place = try #require(frame.camera.project(SIMD3(x, 0, z), in: size))
                    return image[Int(place.x * 2), Int(place.y * 2)].g
                }
                let gaps = try stride(from: Float(-5), to: 5, by: 0.05).count { try brightness($0, reach / 2) > 205 }
                #expect(gaps == 0, "\(gaps) of 200 places are bright in turn \(turn)")
                #expect(try brightness(0, reach * 3) > 235)
            }
        }
    }

    /// Shadows and darkened corners have to follow the parts of a posed model.
    @Test func shadowsFollowThePose() throws {
        let project = Look.cube()
        var frame = Look.frame(project, Look.camera(project, pitch: 1.2))
        frame.camera.distance *= 2
        let away = SIMD3<Float>(2, 0, 0)
        frame.layerTransforms[project.layers[0].id] = simd_float4x4(translation: away)
        let sun = frame.light.direction, below = -SIMD3(sun.x, 0, sun.z) / sun.y * 0.7
        let picture = try picture(frame)
        #expect(try color(picture, below, frame.camera).a < 8)
        #expect(try color(picture, below + away, frame.camera).a > 60)
    }

    /// Bones of different objects have the same numbers, and still each object follows its own.
    @Test func objectsFollowTheirOwnBones() throws {
        var project = Look.cube()
        var bone = 0
        project.objects[0].skeleton = Skeleton()
        bone = project.objects[0].skeleton.add(parent: nil, head: .zero, tail: .up)
        project.objects[0].layers[0].mesh.updateVertices(0..<8) { $1.setWeight(1, of: bone) }
        var friend = project.objects[0].copied(named: "Friend")
        friend.transform(by: simd_float4x4(translation: SIMD3(3, 0, 0)))
        project.objects.append(friend)
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(1.5, 1.5, 0), yaw: 0, pitch: 0, distance: 14))
        frame.light.shadesGround = false
        func isThere(_ x: Float, _ y: Float) throws -> Bool { try color(picture(frame), SIMD3(x, y, 0.5), frame.camera).a > 128 }
        #expect(try isThere(0, 0.5) && isThere(3, 0.5) && !isThere(3, 2.5))

        frame.apply { _ in .rest }
        frame.objectPoses[friend.id] = { $0 == .bone(bone) ? Pose(translation: SIMD3(0, 2, 0)) : .rest }
        #expect(try isThere(0, 0.5) && !isThere(3, 0.5) && isThere(3, 2.5))
        frame.apply { $0 == .bone(bone) ? Pose(translation: SIMD3(0, 1, 0)) : .rest }
        #expect(try !isThere(0, 0.2) && isThere(0, 1.5) && isThere(3, 2.5))
        frame.objectTransforms[friend.id] = simd_float4x4(translation: SIMD3(0, -2, 0))
        #expect(try isThere(0, 1.5) && isThere(3, 0.5) && !isThere(3, 2.5))
        frame.project.objects[1].isVisible = false
        #expect(try isThere(0, 1.5) && !isThere(3, 0.5))
    }

    @Test func neighborsOnTheSheetNeverShowThrough() throws {
        var project = Project.starter()
        for size in [16, 18] {
            var image = PixelImage(width: size * 3, height: size * 3, fill: RGBA(r: 255, g: 0, b: 255, a: 255))
            for y in size..<size * 2 { for x in size..<size * 2 { image[x, y] = RGBA(r: 0, g: 200, b: 0, a: 255) } }
            let sheet = Sheet(name: "Middle", image: image, tileSize: size)
            project.sheets = [sheet]
            project.layers[0].mesh = Mesh()
            project.layers[0].mesh.addBlock(at: SIMD3(-0.5, 0, -0.5), size: 1, uv: { _ in Look.tile(1, 1, size: size) }, sheet: sheet.id)
            for (side, pitch) in [(400, 0.5), (60, 0.5), (24, 0.3), (9, 0.9), (400, 0.03)] as [(Int, Float)] {
                var frame = Look.frame(project, Look.camera(project, pitch: pitch))
                frame.isLit = false
                #expect(try picture(frame, side: side).pixels.allSatisfy { $0.r < 4 && $0.b < 4 })
            }
        }
    }

    @Test func glassShowsWhatIsBehindIt() throws {
        var project = Project.starter()
        let colors = project.sheets[0].id
        let sheet = Sheet(name: "Glass", image: PixelImage(width: 16, height: 16, fill: RGBA(r: 255, g: 0, b: 0, a: 128)), tileSize: 16)
        project.sheets.append(sheet)
        // The glass is in the mesh before the wall, so the order of the faces does not help.
        project.layers[0].mesh.setFace([SIMD3(-1, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 2, 1), SIMD3(-1, 2, 1)], uv: Look.tile(0, 0), sheet: sheet.id)
        project.layers[0].mesh.setFace([SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 2, 0), SIMD3(-1, 2, 0)], uv: Look.tile(0, 7), sheet: colors)
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: 0, distance: 8))
        frame.isLit = false
        let behind = project.sheets[0].composite[4, 116], front = try color(picture(frame), SIMD3(0, 1, 1), frame.camera)
        #expect(front.a == 255)
        #expect(abs(Int(front.g) - Int(behind.g) * 127 / 255) < 3)
        #expect(front.r > 250)
        frame.camera.yaw = .pi
        #expect(try color(picture(frame), SIMD3(0, 1, 0), frame.camera) == behind)
    }

    @Test func largePicturesHaveNoSeams() throws {
        let project = Look.plaster(), renderer = try #require(Renderer.pictures)
        let frame = Look.frame(project, Look.camera(project))
        func draw(detail: Int) throws -> PixelImage {
            let result = try #require(renderer.compose(frame, PictureStyle(), width: 2200, height: 2200, detail: detail))
            result.commands.waitUntilCompleted()
            return Renderer.image(from: result.texture)
        }
        // Drawn in four pieces and in one.
        let pieces = try draw(detail: 2), whole = try draw(detail: 1)
        for x in stride(from: 700, to: 1500, by: 7) {
            #expect(abs(Int(pieces[x, 2047].r) - Int(whole[x, 2047].r)) < 6)
        }
        let different = zip(pieces.pixels, whole.pixels).count { abs(Int($0.r) - Int($1.r)) > 12 || abs(Int($0.a) - Int($1.a)) > 12 }
        #expect(different < pieces.pixels.count / 200)
    }
}

/// What makes the canvas fast must not change what it shows.
@MainActor
struct CanvasSpeedTests {
    /// Everything that the graphics chip reads about a face.
    private func faces(of mesh: SceneMesh, count: Int) -> [[UInt8]] {
        let point = 16, corner = 28
        return (0..<count).map { face in
            Array(UnsafeRawBufferPointer(start: mesh.points.contents() + face * 4 * point, count: 4 * point))
                + Array(UnsafeRawBufferPointer(start: mesh.corners.contents() + face * 4 * corner, count: 4 * corner))
        }
    }

    /// The faces of every batch, in the order in which they are drawn.
    private func order(of mesh: SceneMesh) -> [[UInt32]] {
        let numbers = mesh.order.contents().assumingMemoryBound(to: UInt32.self)
        return mesh.batches.flatMap { batch in [batch.solid, batch.cutouts].map { range in range.map { numbers[$0] } } }
    }

    @Test(arguments: [false, true]) func smallEditsMatchANewMesh(isSmooth: Bool) throws {
        let renderer = try #require(Renderer.pictures), commands = try #require(renderer.makeCommandBuffer())
        let project = Look.garden()
        let sheets = try project.sheets.map { ($0.id, try #require(SheetTexture($0, showing: $0.composite, on: renderer.pipelines, commands: commands))) }
        commands.commit()
        let memory = FrameMemory(renderer.device)
        var mesh = project.layers[0].mesh
        if isSmooth { mesh.updateFaces { $1.isSmooth = $0 % 4 > 0 } }
        var last = try #require(SceneMesh(mesh, joints: [:], sheets: sheets, memory: memory))
        let colors = project.sheets[0].id, garden = project.sheets[1].id, glass = Int(try #require(last.glass.first).index)
        let edits: [(inout Mesh) -> Void] = [
            { $0.setPosition(SIMD3(0.2, 3, 0.1), of: 5) },
            // A corner of a tile that lets light through.
            { mesh in mesh.setPosition(SIMD3(0.3, 2, 0.2), of: mesh.faces[glass][1]) },
            { $0.update(face: 3) { $0.uv += 1 } },
            { $0.update(face: 4) { $0.sheet = garden } },
            { $0.update(face: 7) { $0.setTint(RGBA(r: 10, g: 20, b: 30, a: 255), at: 2) } },
            { $0.setFace([SIMD3(9, 0, 0), SIMD3(10, 0, 0), SIMD3(10, 1, 0)], uv: Array(Look.tile(0, 0).prefix(3)), sheet: garden) },
            { $0.setFace([SIMD3(9, 0, 2), SIMD3(10, 0, 2), SIMD3(10, 1, 2), SIMD3(9, 1, 2)], uv: Look.tile(2, 3), sheet: colors) },
            { $0.flip([1, 2]) },
            { $0.update(face: 9) { $0.isSmooth.toggle() } },
            { $0.removeFaces([$0.faces.count - 1]) },
            { $0.removeFaces([0, 20]) }
        ]
        for edit in edits {
            edit(&mesh)
            let new = try #require(SceneMesh(mesh, joints: [:], sheets: sheets, memory: memory, after: last))
            let fresh = try #require(SceneMesh(mesh, joints: [:], sheets: sheets, memory: memory))
            #expect(faces(of: new, count: mesh.faces.count) == faces(of: fresh, count: mesh.faces.count))
            #expect(order(of: new) == order(of: fresh))
            #expect(Set(new.glass.map(\.index)) == Set(fresh.glass.map(\.index)))
            #expect(Set(new.glass.map(\.center)) == Set(fresh.glass.map(\.center)))
            #expect(new.rest == fresh.rest)
            last = new
        }
    }

    @Test func weightsFollowSmallEdits() throws {
        let renderer = try #require(Renderer.pictures), memory = FrameMemory(renderer.device)
        var mesh = Look.cube().layers[0].mesh
        mesh.updateVertices(mesh.vertices.indices) { $1.setWeight(1, of: 3) }
        let last = try #require(SceneMesh(mesh, joints: [3: 0, 9: 1], sheets: [], memory: memory))
        mesh.updateVertices([0]) { $1.setWeight(1, of: 9) }
        let new = try #require(SceneMesh(mesh, joints: [3: 0, 9: 1], sheets: [], memory: memory, after: last))
        let fresh = try #require(SceneMesh(mesh, joints: [3: 0, 9: 1], sheets: [], memory: memory))
        func bytes(_ mesh: SceneMesh) throws -> [UInt8] { Array(UnsafeRawBufferPointer(start: try #require(mesh.influences).contents(), count: 6 * 4 * 24)) }
        #expect(try bytes(new) == bytes(fresh))
    }

    /// Fewer pixels while the camera moves must not change where things are or how bright they look.
    @Test func movingImagesMatchThoseAtRest() throws {
        for project in [Look.castle(), Look.plaster()] {
            var frame = Look.frame(project, Look.camera(project))
            frame.overlay.showsGrid = true
            frame.edgeOpacity = 0.14
            func blocks(_ detail: ImageDetail) throws -> [Float] {
                let picture = try Look.canvas(frame, width: 640, height: 480, detail: detail)
                var sums = [Float](repeating: 0, count: 80 * 60)
                for (index, pixel) in picture.pixels.enumerated() {
                    sums[index / 1280 / 16 * 80 + index % 1280 / 16] += (Float(pixel.r) + Float(pixel.g) + Float(pixel.b)) / 3 / 256
                }
                return sums
            }
            let rest = try blocks(.full)
            for detail in [ImageDetail(pixels: 0.75, isFine: false), ImageDetail(pixels: 0.6, isFine: false), ImageDetail(shadowSize: 1024, isFine: false)] {
                let differences = try zip(blocks(detail), rest).map { abs($0 - $1) }
                #expect(differences.reduce(0, +) / Float(differences.count) < 0.5)
                #expect(differences.max()! < 12)
            }
        }
    }

    /// The chip takes its time on purpose when there is little to do. Only images that come late are a reason to leave something out.
    @Test func lateImagesGetLessDetail() {
        var pace = CanvasPace(), camera = OrbitCamera(), time = 0.0
        func draw(late: Bool = false, duration: Double = 0.012, moves: Bool = true, pause: Double = 1 / 60.0, isHeld: Bool = false) -> ImageDetail {
            time += pause
            if moves { camera.yaw += 0.01 }
            let kind = pace.next(camera, at: time, isHeld: isHeld), detail = pace.detail(for: kind)
            pace.add(delay: late ? 0.06 : 0.03, duration: duration, of: kind)
            return detail
        }
        #expect(draw() == .full)
        for _ in 0..<Pace.count * 4 { #expect(draw(duration: 0.015).pixels == 1) }
        // When the chip had nothing to do, something else was late, and fewer pixels would not help.
        for _ in 0..<Pace.count * 4 { #expect(draw(late: true, duration: 0.002).pixels == 1) }
        for _ in 0..<Pace.count { #expect(draw(late: true).pixels == 1) }
        #expect(draw(late: true).pixels == 0.75)
        // An image after a short rest has everything, and so does one in which only the model changes.
        #expect(draw(pause: 0.12) == .full)
        #expect(draw(moves: false).pixels == 1)
        // A finger that stops for a moment does not make the image jump to and fro.
        #expect(draw().pixels == 0.75 && draw(pause: 0.3, isHeld: true).pixels == 0.75 && draw(pause: 0.5, isHeld: true) == .full)
        // Later on it tries again, but not all the time.
        for _ in 0..<Pace.count * 10 { #expect(draw().pixels == 0.75) }
        for _ in 0..<Pace.count * 8 { _ = draw() }
        #expect(draw().pixels == 1)
    }
}

@MainActor
@Suite(.enabled(if: Look.folder != nil))
struct LookPictures {
    private let keep = ProcessInfo.processInfo.environment["PROJECTS"].map { URL(filePath: $0) }

    @Test func scenes() throws {
        for (name, project) in [("cube", Look.cube()), ("castle", Look.castle()), ("plaster", Look.plaster()), ("garden", Look.garden())] {
            for dark in [false, true] {
                var frame = Look.frame(project, Look.camera(project), dark: dark)
                frame.overlay.showsGrid = true
                frame.edgeOpacity = 0.14
                try Look.save(Look.canvas(frame), "\(name)\(dark ? "-dark" : "")")
            }
        }
        for (name, project) in [("cube", Look.cube()), ("castle", Look.castle()), ("garden", Look.garden())] {
            try Look.save(#require(Renderer.thumbnail(of: project)), "thumbnail-\(name)")
        }
        var empty = Look.frame(.starter(), OrbitCamera())
        empty.camera.frame((SIMD3(-2, 0, -2), SIMD3(2, 1, 2)))
        empty.overlay.showsGrid = true
        try Look.save(Look.canvas(empty), "empty")
        empty.colors = Look.colors(dark: true)
        try Look.save(Look.canvas(empty), "empty-dark")
    }

    @Test func starters() throws {
        for scene in StarterScene.allCases {
            guard let project = scene.open() else { continue }
            for dark in [false, true] {
                var frame = Look.frame(project, Look.camera(project, closer: 1.4), dark: dark)
                if let bounds = project.sceneBounds { frame.camera.frame(bounds) }
                frame.camera.distance /= 1.5
                frame.overlay.showsGrid = true
                frame.edgeOpacity = 0.14
                try Look.save(Look.canvas(frame), "starter-\(scene.rawValue)\(dark ? "-dark" : "")")
            }
        }
    }

    @Test func projects() throws {
        guard let keep else { return }
        for name in ["Untitled 5", "Figure Walk", "Figure Layers"] {
            let project = try Look.project(at: keep.appending(path: "\(name).tile3d"))
            var frame = Look.frame(project, Look.camera(project))
            frame.overlay.showsGrid = true
            frame.edgeOpacity = 0.14
            try Look.save(Look.canvas(frame), name)
        }
    }

    @Test func closeUps() throws {
        var frame = Look.frame(Look.plaster(), Look.camera(Look.plaster()))
        frame.camera.target = SIMD3(1.5, 1.2, 1.5)
        frame.camera.distance = 5
        frame.edgeOpacity = 0.14
        try Look.save(Look.canvas(frame), "close-plaster")
        frame.project = Look.castle()
        try Look.save(Look.canvas(frame), "close-castle")
        frame.camera.distance = 1.5
        try Look.save(Look.canvas(frame), "closest-castle")
        frame = Look.frame(Look.garden(), Look.camera(Look.garden()))
        frame.camera.distance = 5
        frame.camera.target = SIMD3(1.5, 1, 0)
        try Look.save(Look.canvas(frame), "close-garden")
    }

    @Test func helpers() async throws {
        let size = CGSize(width: 1210, height: 834)
        func save(_ editor: Editor, _ name: String, dark: Bool = false) throws {
            try Look.save(Look.canvas(editor.sceneFrame(camera: editor.camera, colors: Look.colors(dark: dark), size: size, isPreview: false)), name)
        }
        func touch(_ point: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
            CanvasTouch(location: editor.camera.project(point, in: size)!, size: size, camera: editor.camera)
        }
        let editor = Editor(document: ProjectDocument(project: Look.castle()))
        editor.camera.distance = 11
        editor.modeling.tool = .select
        editor.modeling.tap(touch(SIMD3(3.5, 3, 2.5), editor))
        try save(editor, "select-face")
        editor.modeling.elementKind = .edge
        try save(editor, "select-edges")
        editor.modeling.elementKind = .point
        try save(editor, "select-points")
        try save(editor, "select-points-dark", dark: true)
        editor.modeling.tool = .block
        editor.modeling.hover(touch(SIMD3(0.5, 3.5, 2), editor))
        try save(editor, "preview-block")
        editor.modeling.tool = .tile
        editor.modeling.hover(touch(SIMD3(4.5, 0, 3.5), editor))
        try save(editor, "preview-tile")
        guard let keep else { return }
        let figure = Editor(document: ProjectDocument(project: try Look.project(at: keep.appending(path: "Figure Walk.tile3d"))))
        figure.mode = .rig
        try save(figure, "rig")
        figure.mode = .animate
        try save(figure, "animate")
        // The controller answers a new canvas size a moment later.
        try await Task.sleep(for: .milliseconds(600))
        try save(figure, "animate")
    }

    @Test func renders() async throws {
        let size = CGSize(width: 1210, height: 834), area = CGRect(x: 60, y: 110, width: 660, height: 660)
        func save(_ project: Project, _ name: String, kind: ExportKind = .picture, dark: Bool = false, _ change: (inout RenderSettings) -> Void) async throws {
            let editor = Editor(document: ProjectDocument(project: project)), saved = editor.export.render
            defer { editor.export.render = saved }
            editor.mode = .export
            editor.export.render = RenderSettings()
            change(&editor.export.render)
            editor.export.kind = kind
            editor.export.place(area, in: size)
            try await Task.sleep(for: .milliseconds(450))
            try Look.save(Look.canvas(editor.sceneFrame(camera: editor.camera, colors: Look.colors(dark: dark), size: size, isPreview: false)), "render-\(name)")
            editor.export.start(named: name)
            while editor.export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
            guard let url = editor.export.sharedFile?.url, let folder = Look.folder else { return }
            let target = folder.appending(path: "file-\(name).\(url.pathExtension)")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: url, to: target)
        }
        try await save(Look.castle(), "plain") { $0.background = .none }
        try await save(Look.castle(), "outline") { $0.hasOutline = true; $0.background = .gradient; $0.sunYaw = 0.9; $0.sunPitch = 0.5 }
        try await save(Look.castle(), "sticker", dark: true) { $0.hasOutline = true; $0.outlineColor = .white; $0.outlineWidth = 0.015; $0.background = .color; $0.plainColor = RGBA(r: 255, g: 170, b: 120, a: 255) }
        try await save(Look.castle(), "pixels") { $0.isPixelated = true; $0.pixelCount = 128; $0.background = .none }
        try await save(Look.castle(), "pixels-outline") { $0.isPixelated = true; $0.pixelCount = 96; $0.hasOutline = true; $0.background = .gradient }
        try await save(Look.garden(), "garden") { $0.hasOutline = true; $0.background = .none }
        try await save(Look.garden(), "garden-pixels") { $0.isPixelated = true; $0.pixelCount = 160; $0.background = .none }
        try await save(Look.castle(), "sprites", kind: .sprites) { $0.isPixelated = true; $0.hasOutline = true; $0.spriteSide = 64 }
        try await save(Look.castle(), "turn", kind: .video) { $0.videoFormat = .gif; $0.turnSeconds = 2; $0.background = .gradient }
        try await save(Look.castle(), "turn-pixels", kind: .video) { $0.videoFormat = .gif; $0.turnSeconds = 2; $0.isPixelated = true; $0.hasOutline = true; $0.background = .none }
        guard let keep else { return }
        let figure = try Look.project(at: keep.appending(path: "Figure Walk.tile3d"))
        try await save(figure, "walk", kind: .sprites) { $0.isPixelated = true; $0.hasOutline = true; $0.spriteSide = 48 }
        try await save(figure, "figure") { $0.isPixelated = true; $0.pixelCount = 64; $0.hasOutline = true }
    }

    @Test func largest() async throws {
        let project = Look.castle(), renderer = try #require(Renderer.pictures), start = ContinuousClock.now
        let frame = Look.frame(project, Look.camera(project))
        let style = PictureStyle(background: .gradient(.white, .black), outline: .init(color: .black, width: 0.006))
        let texture = try await renderer.texture(of: frame, style: style, width: 8192, height: 8192)
        let drawn = ContinuousClock.now
        let data = await Renderer.pngData(from: texture)
        let text = "drawn in \((drawn - start) / .seconds(1)) s, written in \((ContinuousClock.now - drawn) / .seconds(1)) s, \(data.count) bytes"
        try text.write(to: #require(Look.folder).appending(path: "largest.txt"), atomically: true, encoding: .utf8)
    }

    @Test func grids() throws {
        var frame = Look.frame(Look.castle(), Look.camera(Look.castle()))
        frame.overlay.showsGrid = true
        frame.snapStep = 1 / 18
        for (name, distance, pitch) in [("near", 3, 0.6), ("middle", 30, 0.3), ("far", 150, 0.5), ("farthest", 400, 0.2), ("flat", 20, 0.04), ("top", 20, 1.5), ("below", 20, -0.4)] as [(String, Float, Float)] {
            frame.camera.distance = distance
            frame.camera.pitch = pitch
            try Look.save(Look.canvas(frame), "grid-\(name)")
        }
        frame.camera = Look.camera(Look.castle())
        frame.showsVerticalGrid = true
        try Look.save(Look.canvas(frame), "grid-walls")
        frame.showsVerticalGrid = false
        frame.camera.isOrthographic = true
        try Look.save(Look.canvas(frame), "grid-orthographic")
        frame.camera.pitch = 0.05
        try Look.save(Look.canvas(frame), "grid-orthographic-flat")
        frame.camera = Look.camera(Look.castle(), pitch: 0.2)
        frame.plane = WorkPlane(facing: .forward, through: SIMD3(0, 2, 3))
        try Look.save(Look.canvas(frame), "grid-front")
        frame.fadingPlane = frame.plane
        frame.fadingPlaneOpacity = 0.4
        frame.plane = WorkPlane(facing: .right, through: SIMD3(1, 3, 0))
        frame.planeOpacity = 0.6
        try Look.save(Look.canvas(frame), "grid-changing")
        frame.fadingPlane = nil
        frame.plane = WorkPlane(facing: .up, through: SIMD3(0, 2, 0))
        frame.planeOpacity = 1
        try Look.save(Look.canvas(frame), "grid-raised")
        frame = Look.frame(.starter(), OrbitCamera())
        frame.overlay.showsGrid = true
        for step in 0..<3 {
            frame.camera.yaw = 0.6 + Float(step) * 0.5
            frame.camera.target.x = Float(step) * 2
            try Look.save(Look.canvas(frame), "grid-turn-\(step)")
        }
    }

    @Test func speed() throws {
        let project = Look.hills(tiles: 20_000)
        var frame = Look.frame(project, Look.camera(project)), lines: [String] = []
        frame.overlay.showsGrid = true
        frame.edgeOpacity = 0.14
        try Look.save(Look.canvas(frame), "hills")

        func measure(_ name: String, scale: Int = 2, _ change: (inout SceneFrame) -> Void) throws {
            var gpu: [Double] = [], cpu: [Double] = []
            for _ in 0..<40 {
                change(&frame)
                let start = ContinuousClock.now
                let commands = try Look.encode(frame, scale: scale).commands
                cpu.append((ContinuousClock.now - start) / .milliseconds(1))
                commands.commit()
                commands.waitUntilCompleted()
                gpu.append((commands.gpuEndTime - commands.gpuStartTime) * 1000)
            }
            func middle(_ values: [Double]) -> String { values.sorted()[values.count / 2].formatted(.number.precision(.fractionLength(2))) }
            lines.append("\(name): graphics \(middle(gpu)) ms, at best \(gpu.min()!.formatted(.number.precision(.fractionLength(2)))) ms, processor \(middle(cpu)) ms")
        }
        let square = CGRect(x: 40, y: 80, width: 740, height: 740)
        try measure("turning") { $0.camera.yaw += 0.03 }
        try measure("turning, large", scale: 4) { $0.camera.yaw += 0.03 }
        try measure("still") { _ in }
        try measure("still, large", scale: 4) { _ in }
        frame.isLit = false
        try measure("without light") { $0.camera.yaw += 0.03 }
        try measure("without light, large", scale: 4) { $0.camera.yaw += 0.03 }
        frame.isLit = true
        frame.camera.distance = 14
        try measure("close") { $0.camera.yaw += 0.03 }
        try measure("close, large", scale: 4) { $0.camera.yaw += 0.03 }
        try measure("posing") { $0.layerTransforms[$0.project.layers[0].id] = simd_float4x4(translation: SIMD3(0, $0.camera.yaw, 0)) }
        try measure("painting") { $0.project.sheets[0].layers[0].image[3, 3] = RGBA(r: UInt8.random(in: 0...255), g: 0, b: 0, a: 255) }
        try measure("editing") { $0.project.layers[0].mesh.update(face: 5) { $0.setTint(.black, at: 0) } }
        frame.picture = FramedPicture(area: square, style: PictureStyle(background: .color(.white), outline: .init(color: .black, width: 0.006)))
        try measure("framed") { $0.camera.yaw += 0.03 }
        frame.picture = FramedPicture(area: square, style: PictureStyle(outline: .init(color: .black, width: 0.006), isPixelated: true), pixelSize: (256, 256))
        try measure("framed pixels") { $0.camera.yaw += 0.03 }
        try lines.joined(separator: "\n").write(to: #require(Look.folder).appending(path: "speed.txt"), atomically: true, encoding: .utf8)
    }
}
