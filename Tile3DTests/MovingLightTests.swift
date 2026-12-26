import Foundation
import ImageIO
import simd
import Testing
@testable import Tile3D

/// Fire that flickers and gives off light at the same time.
@MainActor
struct MovingLightTests {
    private static let fire = Waterside.fire
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    /// A meadow with a fire. Its pictures come from a ready made motion, or belong to whoever drew them.
    private static func project(isDrawn: Bool = false) -> Project {
        var project = Waterside.project()
        project.animate(fire, onSheet: 0, with: .flicker)
        if isDrawn { project.sheets[0].moving[0].motion = nil }
        return project
    }

    private func editor(isDrawn: Bool) -> Editor {
        let editor = Editor(document: ProjectDocument(project: Self.project(isDrawn: isDrawn)))
        Self.editors.append(editor)
        editor.mode = .pixel
        editor.pixels.tool = .glow
        return editor
    }

    /// A bright pixel of a flame in some picture.
    private static func flame(_ project: Project, picture: Int = 0) -> PixelPoint {
        let sheet = project.sheets[0], area = sheet.moving[0].area(of: picture), image = sheet.composite
        let points = (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { PixelPoint(x: $0, y: y) } }
        return points.max { image[$0.x, $0.y].lab.x * Float(image[$0.x, $0.y].a) < image[$1.x, $1.y].lab.x * Float(image[$1.x, $1.y].a) }!
    }

    /// How many pixels of each picture shine. None of them may be empty.
    private func light(_ project: Project) -> [Int] {
        let sheet = project.sheets[0], image = sheet.composite
        return sheet.moving[0].areas.map { area in
            (area.y..<area.maxY).reduce(0) { sum, y in
                sum + (area.x..<area.maxX).count { x in
                    guard sheet.glow(at: PixelPoint(x: x, y: y)) > 0 else { return false }
                    #expect(image[x, y].a > 0)
                    return true
                }
            }
        }
    }

    private func tap(_ editor: Editor, _ point: PixelPoint) {
        editor.inOneStep {
            editor.pixels.begin(at: point, isTap: true)
            editor.pixels.end()
        }
    }

    // MARK: The tool

    @Test(arguments: [false, true]) func oneTapLightsEveryPicture(isDrawn: Bool) {
        let editor = editor(isDrawn: isDrawn)
        tap(editor, Self.flame(editor.project))
        #expect(light(editor.project).allSatisfy { $0 > 5 })
        // The motion stays what it was, because nobody has drawn a picture.
        #expect((editor.project.sheets[0].moving[0].motion == nil) == isDrawn)
        editor.inOneStep {
            editor.pixels.beginDimming()
            editor.pixels.dim(to: 0.4)
            editor.pixels.endDimming()
        }
        #expect(Set(editor.project.sheets[0].glow!.image.pixels.map(\.a)) == [0, 102])
        tap(editor, Self.flame(editor.project))
        #expect(editor.project.sheets[0].glow == nil)
        editor.undo()
        #expect(light(editor.project).allSatisfy { $0 > 5 })
    }

    /// The same with one of the other pictures in focus, which is what somebody does who comes from the strip.
    @Test(arguments: [false, true]) func aTapInTheStripLightsEveryPicture(isDrawn: Bool) throws {
        let editor = editor(isDrawn: isDrawn), pixels = editor.pixels!, sheet = editor.project.sheets[0]
        pixels.focus(on: sheet.tile(at: Self.fire.corner))
        pixels.show(picture: 3)
        #expect(pixels.focusedPicture?.frame == 3)
        tap(editor, Self.flame(editor.project, picture: 3))
        #expect(light(editor.project).allSatisfy { $0 > 5 })
        // The small pictures show what shines, like the sheet above them.
        let lit = editor.project.sheets[0], point = Self.flame(editor.project, picture: 3), area = lit.moving[0].area(of: 3)
        let small = lit.picture(of: area, isNight: true), other = sheet.picture(of: area, isNight: true), color = lit.composite[point.x, point.y]
        #expect(small[point.x - area.x, point.y - area.y] == color && other[point.x - area.x, point.y - area.y].r < color.r / 2)
        #expect(lit.picture(of: area, isNight: false).pixels == lit.composite.cropped(to: area).pixels)
        tap(editor, point)
        #expect(editor.project.sheets[0].glow == nil)
    }

    /// Sparks have the colors of the flame that they come from, and light up with it.
    @Test(arguments: [false, true]) func sparksBelongToTheirFire(isDrawn: Bool) throws {
        let editor = editor(isDrawn: isDrawn), image = editor.project.sheets[0].composite, area = Self.fire
        // The lowest row of the fire has its darkest color, which is what sparks are made of.
        let row = area.maxY - 1, start = try #require((area.x..<area.maxX).first { image[$0, row].a > 0 }), color = image[start, row]
        tap(editor, PixelPoint(x: start, y: row))
        let sheet = editor.project.sheets[0], alike = (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { PixelPoint(x: $0, y: y) } }.filter { image[$0.x, $0.y] == color }
        #expect(alike.count > 10 && alike.allSatisfy { sheet.glow(at: $0) > 0 })
        tap(editor, alike[0])
        #expect(editor.project.sheets[0].glow == nil)
    }

    /// Wherever somebody taps, on the tile or on any of its pictures, the same things light up and go out.
    @Test(arguments: [false, true]) func everyPictureIsAsGoodAsTheOthers(isDrawn: Bool) throws {
        let editor = editor(isDrawn: isDrawn), pixels = editor.pixels!, sheet = editor.project.sheets[0]
        tap(editor, Self.flame(editor.project))
        let lit = try #require(editor.project.sheets[0].glow?.image)
        for (frame, area) in sheet.moving[0].areas.enumerated() {
            let shining = (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { PixelPoint(x: $0, y: y) } }.filter { lit[$0.x, $0.y].a > 0 }
            pixels.focus(on: sheet.tile(at: area.corner))
            for point in [shining.first, shining.last, shining[shining.count / 2]].compactMap({ $0 }) {
                tap(editor, point)
                #expect(editor.project.sheets[0].glow == nil, "picture \(frame) at \(point.x), \(point.y)")
                editor.undo()
                #expect(editor.project.sheets[0].glow?.image.pixels == lit.pixels)
            }
        }
    }

    /// What shows while the finger is still down is what stays.
    @Test(arguments: [false, true]) func theLightShowsAtOnce(isDrawn: Bool) {
        let editor = editor(isDrawn: isDrawn), pixels = editor.pixels!, sheet = editor.project.sheets[0]
        pixels.focus(on: sheet.tile(at: sheet.moving[0].frames[2]))
        editor.inOneStep {
            pixels.begin(at: Self.flame(editor.project, picture: 2), isTap: true)
            let shown = pixels.shownSheet?.glow?.image.pixels
            pixels.end()
            #expect(shown != nil && editor.project.sheets[0].glow?.image.pixels == shown)
        }
        #expect((editor.project.sheets[0].moving[0].motion == nil) == isDrawn)
    }

    /// With a selection, light stays inside of it.
    @Test func aSelectionKeepsItsPicture() throws {
        let editor = editor(isDrawn: true), pixels = editor.pixels!, sheet = editor.project.sheets[0], point = Self.flame(editor.project, picture: 2)
        pixels.focus(on: sheet.tile(at: sheet.moving[0].frames[2]))
        pixels.selection = PixelMask(PixelRect(x: point.x, y: point.y, width: 1, height: 1))
        tap(editor, point)
        #expect(light(editor.project) == sheet.moving[0].frames.indices.map { $0 == 2 ? 1 : 0 })
    }

    /// Light does the same as colors: a stroke on the model reaches all pictures that somebody drew, but only where they have pixels.
    @Test func aStrokeOnTheModelReachesEveryPicture() throws {
        var project = Self.project(isDrawn: true)
        let face = try #require(project.layers[0].mesh.faces.firstIndex { $0.pixelArea == Self.fire }), point = Self.flame(project)
        project.sheets[0].updateGlow { _ in }
        let sheet = project.sheets[0], glow = try #require(sheet.glow)
        var stroke = SurfaceStroke(project, ink: Ink(effect: .set(.glow(200))), pixelLayers: [sheet.id: glow.id])
        stroke.paint(FacePixels(faces: [FaceID(layer: project.layers[0].id, face: face)], points: [FaceID(layer: project.layers[0].id, face: face): [point]]))
        var result = stroke.project.sheets[0]
        #expect(result.moving[0].ways.allSatisfy { result.glow(at: point.moved(by: $0)) == 200 } && result.glow(at: point) == 200)
        #expect(result.composite.pixels == sheet.composite.pixels)
        result.dropLostGlow()
        for way in result.moving[0].ways { #expect((result.glow(at: point.moved(by: way)) > 0) == (result.composite[point.x + way.x, point.y + way.y].a > 0)) }
    }

    /// Taps on the bright part of the fire on the model.
    private func tapFire(_ editor: Editor) throws {
        let size = CGSize(width: 1000, height: 800)
        editor.pixels.paintsOnModel = true
        editor.pixels.tool = .glow
        // Looks right at the fire, which is made of two pictures that cross.
        editor.camera = OrbitCamera(target: SIMD3(2.5, 0.5, 1.5), yaw: .pi / 4, pitch: 0.05, distance: 3)
        let point = Self.flame(editor.project), way = SIMD2(Float(point.x - Self.fire.x) + 0.5, Float(point.y - Self.fire.y) + 0.5) / 16
        let mesh = editor.project.layers[0].mesh
        let place = try #require(mesh.faces.indices.first { mesh.faces[$0].pixelArea == Self.fire && abs(dot(mesh.normal(of: $0), editor.camera.back)) > 0.9 }.map { index in
            let corners = mesh.positions(of: index)
            return corners[0] + (corners[1] - corners[0]) * way.x + (corners[3] - corners[0]) * (1 - way.y)
        })
        editor.inOneStep { editor.pixels.tap(CanvasTouch(location: editor.camera.project(place, in: size)!, size: size, camera: editor.camera)) }
    }

    @Test(arguments: [false, true]) func aTapOnTheModelLightsEveryPicture(isDrawn: Bool) throws {
        let editor = editor(isDrawn: isDrawn)
        try tapFire(editor)
        #expect(light(editor.project).allSatisfy { $0 > 5 })
    }

    /// A tile of its own brings pictures of its own, and all of them shine the way they did before. The others are dark again.
    @Test(arguments: [false, true], [false, true]) func aTileOfItsOwnShinesInEveryPicture(isDrawn: Bool, isFull: Bool) throws {
        let editor = editor(isDrawn: isDrawn), pixels = editor.pixels!
        if isFull {
            // Without a free place, the sheet has to grow for the copy.
            editor.change { project in
                let sheet = project.sheets[0]
                for y in 0..<sheet.rows { for x in 0..<sheet.columns where sheet.isEmpty(in: sheet.area(ofTile: PixelPoint(x: x, y: y))) {
                    project.sheets[0].layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: .white), x: x * 16, y: y * 16)
                } }
            }
        }
        func pictures(_ sheet: Sheet, _ tile: MovingTile) -> [[[RGBA]]] {
            tile.areas.map { area in [sheet.composite, sheet.glow!.image].map { $0.cropped(to: area).pixels } }
        }
        let height = editor.project.sheets[0].height
        try tapFire(editor)
        let shared = editor.project.sheets[0]
        #expect(pixels.offer != nil)
        editor.inOneStep { pixels.acceptOffer() }
        var sheet = editor.project.sheets[0]
        #expect(sheet.moving.count == 2 && (sheet.moving[1].area.y >= height) == isFull)
        #expect(pictures(sheet, sheet.moving[1]) == pictures(shared, shared.moving[0]))
        #expect(sheet.moving[0].areas.allSatisfy { sheet.glow!.image.cropped(to: $0).pixels.allSatisfy { $0.a == 0 } })
        #expect(sheet.moving.allSatisfy { ($0.motion == nil) == isDrawn })
        // The same for somebody who always paints on tiles of their own.
        editor.undo()
        editor.undo()
        #expect(editor.project.sheets[0].glow == nil)
        pixels.makesUnique = true
        try tapFire(editor)
        sheet = editor.project.sheets[0]
        #expect(sheet.moving.count == 2 && pictures(sheet, sheet.moving[1]) == pictures(shared, shared.moving[0]))
    }

    // MARK: What people see

    private static func lit(isDrawn: Bool = false) -> Project {
        let editor = Editor(document: ProjectDocument(project: project(isDrawn: isDrawn)))
        editor.mode = .pixel
        editor.pixels.tool = .glow
        editor.inOneStep {
            editor.pixels.begin(at: flame(editor.project), isTap: true)
            editor.pixels.end()
        }
        return editor.project
    }

    private func frame(_ project: Project) -> SceneFrame {
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(2.5, 0.5, 1.5), yaw: 0.4, pitch: 0.2, distance: 4))
        frame.night = 1
        return frame
    }

    /// Every picture shines at night, the halo goes along with it, and nothing of the last one stays behind.
    @Test func theFireFlickersAtNight() throws {
        var bright = frame(Self.lit()), dark = frame(Self.project())
        let sheet = bright.project.sheets[0].id, renderer = try #require(Renderer.pictures)
        func picture(_ frame: inout SceneFrame, _ index: Int) throws -> PixelImage {
            frame.pictures[sheet] = [index]
            return try #require(renderer.picture(of: frame, width: 240, height: 240))
        }
        var seen: Set<[RGBA]> = []
        for index in 0..<bright.project.sheets[0].moving[0].frames.count {
            let shining = try picture(&bright, index), plain = try picture(&dark, index)
            func flames(_ image: PixelImage) -> Int { image.pixels.count { $0.r > 200 && $0.g > 120 && $0.a > 0 } }
            #expect(flames(shining) > flames(plain) + 60, "picture \(index)")
            seen.insert(shining.pixels)
        }
        #expect(seen.count == bright.project.sheets[0].moving[0].frames.count)
        let third = try picture(&bright, 3)
        _ = try picture(&bright, 0)
        #expect(try picture(&bright, 3).pixels == third.pixels)
        // The light on the ground is the same for all of them, so that the whole room does not flicker.
        let ground = try [0, 3].map { try picture(&bright, $0)[20, 225] }
        #expect(ground[0] == ground[1] && ground[0].a > 0)
    }

    /// A fire whose first picture is dark, and that only lights up later.
    @Test func laterPicturesShineToo() throws {
        var project = Self.lit(isDrawn: true)
        let tile = project.sheets[0].moving[0]
        project.sheets[0].updateGlow { $0.clear(tile.area) }
        let light = try #require(SheetLight(project.sheets[0])), face = try #require(project.layers[0].mesh.faces.first { $0.pixelArea == Self.fire })
        #expect(light.isClose(to: face) && light.part(Self.fire) != nil)
        #expect(MeshLamps(project.layers[0].mesh, lights: [project.sheets[0].id: light]).lamps.count == 1)
    }

    // MARK: Files

    @Test func bothPicturesOfAMaterialMoveTogether() throws {
        let data = try GLBExporter.data(for: Self.lit(), name: "Fire", options: ExportOptions())
        let length = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 12, as: UInt32.self)) }
        let file = try #require(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any])
        #expect(file["extensionsUsed"] as? [String] == ["KHR_materials_emissive_strength", "KHR_texture_transform", "KHR_animation_pointer"])
        // Only the fire shines, so the meadow has no light of its own.
        let materials = try #require(file["materials"] as? [[String: Any]]), shining = materials.indices.filter { materials[$0]["emissiveTexture"] != nil }
        #expect(materials.count == 2 && shining.count == 1)
        let light = try #require(materials[shining[0]]["emissiveTexture"] as? [String: Any])
        #expect(((light["extensions"] as? [String: Any])?["KHR_texture_transform"] as? [String: Any])?["offset"] as? [Double] == [0, 0])
        let animation = try #require((file["animations"] as? [[String: Any]])?.first), channels = try #require(animation["channels"] as? [[String: Any]])
        let pointers = channels.compactMap { ((($0["target"] as? [String: Any])?["extensions"] as? [String: Any])?["KHR_animation_pointer"] as? [String: Any])?["pointer"] as? String }
        #expect(pointers == ["pbrMetallicRoughness/baseColorTexture", "emissiveTexture"].map { "/materials/\(shining[0])/\($0)/extensions/KHR_texture_transform/offset" })
        #expect(Set(channels.compactMap { $0["sampler"] as? Int }) == [0])
        // A file without animations shows the first picture, with its light.
        var options = ExportOptions()
        options.includesAnimations = false
        let still = try GLBExporter.data(for: Self.lit(), name: "Fire", options: options), text = String(decoding: still, as: UTF8.self)
        #expect(text.contains("emissiveTexture") && !text.contains("KHR_texture_transform"))
    }

    /// Reading the file again brings back the light. The first picture stays, because no other app could tell how it moved.
    @Test func lightComesBackFromAFile() async throws {
        let original = Self.lit(), data = try GLBExporter.data(for: original, name: "Fire", options: ExportOptions())
        let project = try await Importing.read(data, "Fire.glb"), sheet = project.sheets[0], light = try #require(sheet.glow).image, image = sheet.composite
        #expect(project.objects.allSatisfy { $0.clips.isEmpty })
        var shining = 0
        for face in project.objects.flatMap(\.layers).flatMap(\.mesh.faces) {
            let area = face.pixelArea
            for y in area.y..<area.maxY { for x in area.x..<area.maxX where light[x, y].a > 0 {
                #expect(light[x, y].a > 200 && image[x, y].r > 180)
                shining += 1
            } }
        }
        #expect(shining > 20)
    }

    /// Whatever shines in its own color has exactly that color again, whether it is bright or dark, and shines as much as before.
    @Test func colorsThatShineStayTheSame() async throws {
        var project = Look.cube()
        let colors = [RGBA(r: 247, g: 195, b: 76, a: 255), RGBA(r: 90, g: 40, b: 20, a: 255), RGBA(r: 20, g: 200, b: 230, a: 255), RGBA(r: 200, g: 200, b: 200, a: 255)]
        let strengths: [UInt8] = [255, 180, 60, 0], area = project.layers[0].mesh.faces[0].pixelArea, id = project.layers[0].mesh.faces[0].sheet
        let index = try #require(project.sheets.firstIndex { $0.id == id })
        for x in 0..<area.width { for y in 0..<area.height { project.sheets[index].layers[0].image[area.x + x, area.y + y] = colors[x % 4] } }
        for x in 0..<area.width where strengths[x % 4] > 0 {
            project.sheets[index].setGlow(strengths[x % 4], of: PixelMask(PixelRect(x: area.x + x, y: area.y, width: 1, height: area.height)))
        }
        for isClean in [true, false] {
            let data = try GLBExporter.data(for: project, name: "Colors", options: ExportOptions(hasCleanEdges: isClean))
            let read = try await Importing.read(data, "Colors.glb"), sheet = try #require(read.sheets.first { $0.glow != nil }), light = try #require(sheet.glow).image, image = sheet.composite
            var found: [RGBA: Set<UInt8>] = [:]
            for pixel in image.pixels.indices where colors.contains(image.pixels[pixel]) { found[image.pixels[pixel], default: []].insert(light.pixels[pixel].a) }
            for (color, strength) in zip(colors, strengths) {
                let read = try #require(found[color], "\(color) is gone")
                #expect(read.allSatisfy { abs(Int($0) - Int(strength)) < 5 }, "\(color): \(read)")
            }
        }
    }

    @Test func theFireBurnsInAGIFAtNight() async throws {
        let editor = Editor(document: ProjectDocument(project: Self.lit())), export = editor.export!
        editor.mode = .export
        editor.camera = OrbitCamera(target: SIMD3(2.5, 0.5, 1.5), yaw: 0.4, pitch: 0.2, distance: 4)
        export.render = RenderSettings()
        (export.render.videoFormat, export.render.gifSide, export.render.isNight) = (.gif, 240, true)
        export.kind = .video
        export.place(CGRect(x: 40, y: 90, width: 560, height: 560), in: CGSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(450))
        let count = export.plan.count
        export.start(named: "Fire")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(export.editor.problem == nil)
        let file = try #require(export.sharedFile).url, source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == count)
        let pictures = try (0..<count).map { PixelImage(try #require(CGImageSourceCreateImageAtIndex(source, $0, nil))) }
        #expect(Set(pictures.map(\.pixels)).count == editor.project.sheets[0].moving[0].frames.count)
        // Bright flames in every picture, in a dark night.
        for picture in pictures { #expect(picture.pixels.count { $0.r > 200 && $0.g > 120 } > 40 && picture[4, 4].r < 60) }
    }
}
