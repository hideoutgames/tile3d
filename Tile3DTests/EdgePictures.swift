import Foundation
import simd
import Testing
@testable import Tile3D

/// What clean edges look like, on the canvas and in an engine. With `TEST_RUNNER_PICTURES` set to a folder, all pictures end up there.
@MainActor
struct EdgePictures {
    /// How many pixels of two pictures are not exactly the same, and how many of them somebody could see.
    private func difference(_ one: PixelImage, _ two: PixelImage) -> (any: Int, visible: Int) {
        zip(one.pixels, two.pixels).reduce(into: (0, 0)) { result, pair in
            let (a, b) = pair, most = max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)))
            if most > 0 { result.0 += 1 }
            if most > 8 { result.1 += 1 }
        }
    }

    /// Nobody can tell on the canvas whether a model comes from a file with clean edges. Where no tile lies on another one and nothing shines,
    /// not a single pixel is different. Tiles that stand out by a fiftieth of a pixel change a few edges and shadows, and light also depends
    /// a little on tiles of the sheet that nothing shows, which are not in the file.
    @Test(arguments: [EdgeSample.cottage, .tower, .room, .hero, .pond, .litPond, .blocks, .turned]) func importedModelsLookTheSameUpClose(sample: EdgeSample) async throws {
        let project = sample.project
        let new = try await Importing.read(EdgeSample.file(project), "Test.glb"), old = try await Importing.read(EdgeSample.file(project, isClean: false), "Test.glb")
        var camera = Look.camera(old, closer: 2.5), visible = 0
        for step in 0..<4 {
            (camera.yaw, camera.pitch) = (Float(step) * 1.4 + 0.3, 0.2 + Float(step) * 0.2)
            let pictures = try [new, old].map { try #require(Renderer.pictures?.picture(of: Look.frame($0.merged(), camera), width: 480, height: 480, background: RGBA(r: 222, g: 224, b: 230, a: 255))) }
            let found = difference(pictures[0], pictures[1])
            visible += found.visible
            if [.pond, .blocks, .turned].contains(sample) { #expect(found.any == 0) }
            for (name, picture) in zip(["new", "old"], pictures) { try Look.save(picture, "close-\(sample.rawValue)-\(step)-\(name)") }
            try Look.save(PixelImage(width: 480, height: 480, pixels: zip(pictures[0].pixels, pictures[1].pixels).map { $0 == $1 ? RGBA(r: $0.r / 4 + 170, g: $0.g / 4 + 170, b: $0.b / 4 + 170, a: 255) : RGBA(r: 220, g: 0, b: 40, a: 255) }), "close-\(sample.rawValue)-\(step)-difference")
            report("\(sample.rawValue) from side \(step): \(found.any) of \(480 * 480) pixels are not exactly the same, \(found.visible) visibly")
        }
        #expect(visible <= 480 * 480 * 4 / 200, "\(visible) pixels")
    }

    private func report(_ text: String) { if Look.folder != nil { print("EDGES | \(text)") } }

    /// How far a picture is off from another one, on average.
    private func noise(_ image: PixelImage, _ ideal: PixelImage) -> Double {
        let sum = zip(image.pixels, ideal.pixels).reduce(0) { $0 + abs(Int($1.0.r) - Int($1.1.r)) + abs(Int($1.0.g) - Int($1.1.g)) + abs(Int($1.0.b) - Int($1.1.b)) }
        return Double(sum) / Double(image.pixels.count * 3)
    }

    private func shrunk(_ image: PixelImage, by side: Int) -> PixelImage {
        let width = image.width / side, height = image.height / side
        return PixelImage(width: width, height: height, pixels: (0..<width * height).map { place in
            var sum = SIMD3<Int>.zero
            for y in 0..<side { for x in 0..<side { let color = image.pixels[(place / width * side + y) * image.width + place % width * side + x]; sum &+= SIMD3(Int(color.r), Int(color.g), Int(color.b)) } }
            return RGBA(r: UInt8(sum.x / (side * side)), g: UInt8(sum.y / (side * side)), b: UInt8(sum.z / (side * side)), a: 255)
        })
    }

    private func enlarged(_ image: PixelImage, by side: Int) -> PixelImage {
        PixelImage(width: image.width * side, height: image.height * side, pixels: (0..<image.width * image.height * side * side).map { image.pixels[$0 / (image.width * side) / side * image.width + $0 % (image.width * side) / side] })
    }

    /// From far away, a model in an engine is closer to how it really looks than without clean edges.
    @Test(arguments: [EdgeSample.cottage, .tower, .island, .room, .hero, .blocks]) func modelsLookCleanerFromFarAway(sample: EdgeSample) throws {
        let project = sample.project, models = try [false, true].map { isClean in try EdgeSample.model(project, isClean: isClean) { $0.isDoubleSided = true } }
        let side = 240, smooth = EngineFilter(isSmooth: true, hasCopies: true), bounds = try #require(project.sceneBounds)
        var sums = [0.0, 0.0]
        for (index, closer) in [Float(1), 0.5, 0.25].enumerated() {
            var camera = OrbitCamera(yaw: 0.6, pitch: 0.4)
            camera.frame(bounds, space: 1)
            camera.distance /= closer
            // Up close, sharp pixels have no neighbors that they could be mixed with, so this is how it should look.
            let ideal = shrunk(models[1].draw(camera, width: side * 4, height: side * 4, filter: EngineFilter(isSmooth: false, hasCopies: false)), by: 4)
            let pictures = models.map { $0.draw(camera, width: side, height: side, filter: smooth).picture }, noises = pictures.map { noise($0, ideal) }
            sums = [sums[0] + noises[0], sums[1] + noises[1]]
            for (name, picture) in zip(["before", "after"], pictures) {
                // The middle, where the model is, large enough to see single pixels.
                let part = Int(Float(side) * closer / 2) * 2
                try Look.save(enlarged(picture.cropped(to: PixelRect(x: (side - part) / 2, y: (side - part) / 2, width: part, height: part)), by: 4 << index), "far-\(sample.rawValue)-\(index)-\(name)")
            }
            report("\(sample.rawValue) at \(closer): \(noises.map { String(format: "%.2f", $0) }) away from the ideal picture")
        }
        // All of the stones have the same dark outline, so there was less to be seen of their neighbors.
        #expect(sums[1] < sums[0] * (sample == .blocks ? 1 : 0.8))
    }

    private func shrunk(_ image: EngineImage, by side: Int) -> PixelImage { shrunk(image.picture, by: side) }

    /// The texture of every sample the way it is in a file, for whoever wants to look at them.
    @Test(.enabled(if: Look.folder != nil), arguments: EdgeSample.allCases) func drawTextures(sample: EdgeSample) throws {
        let model = try EdgeSample.model(sample.project), old = try EdgeSample.model(sample.project, isClean: false)
        for (index, picture) in model.pictures.enumerated() {
            try Look.save(picture.image, "texture-\(sample.rawValue)-\(index)")
            report("\(sample.rawValue) \(index): \(old.pictures[index].image.width)x\(old.pictures[index].image.height) -> \(picture.image.width)x\(picture.image.height), \(old.pictures[index].image.pngData.count) -> \(picture.image.pngData.count) bytes")
        }
    }

    /// How long files take with and without clean edges. Half of all runs are faster than this.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil)) func measureExports() throws {
        for (name, project) in [("cottage", StarterScene.cottage.open()!), ("20000 tiles", Look.hills(tiles: 20_000))] {
            for isFBX in [false, true] {
                let times = try [false, true].map { isClean in
                    var options = ExportOptions(), runs: [Double] = []
                    options.hasCleanEdges = isClean
                    for _ in 0..<15 {
                        let start = ContinuousClock.now
                        _ = isFBX ? try FBXExporter.data(for: project, name: "Test", options: options) : try GLBExporter.data(for: project, name: "Test", options: options)
                        runs.append((ContinuousClock.now - start) / .milliseconds(1))
                    }
                    return runs.sorted()[7]
                }
                print("SPEED | \(name), \(isFBX ? "FBX" : "GLB"): \(times.map { String(format: "%.1f", $0) }) ms without and with clean edges")
            }
        }
    }
}
