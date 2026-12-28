import Foundation
import ImageIO
import simd
import Testing
@testable import Tile3D

// MARK: Shared checks

/// What both readers below can tell about a file.
private protocol ReadableModel {
    /// Clip names in file order.
    var clips: [String] { get }
    /// File units per metre.
    var unitsPerMetre: Float { get }
    /// The name of the layer that each layer hangs from.
    var parents: [String: String] { get }
    /// Every mesh by name, with one entry for each corner of each polygon.
    func corners(clip: String?, seconds: Double) throws -> [String: [Corner]]
}

private struct Corner {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    /// With the origin at the top left, from 0 to 1.
    var uv: SIMD2<Float>
}

/// The two formats that a project can be written in.
private enum Format: CaseIterable {
    case glb, fbx

    func read(_ project: Project, options: ExportOptions = ExportOptions()) throws -> any ReadableModel {
        switch self {
        case .glb: try GLBReader(GLBExporter.data(for: project, name: "Test", options: options))
        case .fbx: try FBXReader(FBXExporter.data(for: project, name: "Test", options: options))
        }
    }
}

/// Where the app shows every face corner of a layer.
private func shownPositions(of layer: ModelLayer, in project: Project, clip: Clip?, frame: Double) -> [SIMD3<Float>] {
    let skin = project.skeleton.skinMatrices { clip?.pose(of: .bone($0), at: frame) ?? .rest }
    let place = project.layerMatrices { clip?.pose(of: .layer($0), at: frame) ?? .rest }[layer.id] ?? .identity
    let mesh = project.hasRig ? layer.mesh.takenApart() : layer.mesh
    return mesh.faces.flatMap(\.indices).map { index in
        let vertex = mesh.vertices[index]
        var position = vertex.position
        if vertex.isWeighted {
            position = (0..<4).filter { vertex.weights[$0] > 0 }.reduce(.zero) { sum, slot in
                let bone = project.skeleton.index(of: Int(vertex.bones[slot]))!
                return sum + skin[bone].transform(point: vertex.position) * vertex.weights[slot]
            }
        }
        return place.transform(point: position)
    }
}

/// Compares a file with the app at one moment. Corners are paired up by their place at rest. Where parts touch, several
/// corners share a place, and one of them has to match.
private func expectSameShape(_ file: any ReadableModel, as project: Project, clip: Clip?, named name: String? = nil, frame: Double, scale: Float = 1,
                             tolerance: Float = 1e-3, sourceLocation: SourceLocation = #_sourceLocation) throws {
    let rest = try file.corners(clip: nil, seconds: 0)
    let posed = try file.corners(clip: name ?? clip?.name, seconds: frame / (clip?.rate ?? 1))
    let factor = file.unitsPerMetre * scale
    for layer in project.layers where layer.isVisible && !layer.mesh.isEmpty {
        let restCorners = try #require(rest[layer.name], sourceLocation: sourceLocation)
        let posedCorners = try #require(posed[layer.name], sourceLocation: sourceLocation)
        let restShown = shownPositions(of: layer, in: project, clip: nil, frame: 0)
        let shown = shownPositions(of: layer, in: project, clip: clip, frame: frame)
        var worst: Float = 0
        for (index, corner) in restCorners.enumerated() {
            let gaps = restShown.map { distance($0, corner.position / factor) }, least = gaps.min()!
            let matches = gaps.indices.filter { gaps[$0] < least + 1e-4 }
            worst = max(worst, least, matches.map { distance(shown[$0], posedCorners[index].position / factor) }.min()!)
        }
        #expect(worst < tolerance, "\(layer.name) at frame \(frame)", sourceLocation: sourceLocation)
    }
}

// MARK: Projects to export

private enum Sample {
    /// Opaque tiles, one with holes, one that is translucent.
    static func sheet() -> Sheet {
        var image = PixelImage(width: 64, height: 32)
        image.edit { pixels in
            for y in 0..<32 {
                for x in 0..<64 {
                    let light = (x / 4 + y / 4) % 2 == 0
                    var color = RGBA(r: UInt8(60 + x * 3), g: UInt8(90 + y * 4), b: light ? 200 : 120, a: 255)
                    if x >= 32, x < 48, y < 16, light { color = .clear }
                    if x >= 48, y < 16 { color.a = 128 }
                    pixels[y * 64 + x] = color
                }
            }
        }
        return Sheet(name: "Blocks", image: image, tileSize: 16)
    }

    static func tile(_ x: Float, _ y: Float) -> [SIMD2<Float>] {
        [SIMD2(x, y + 1), SIMD2(x + 1, y + 1), SIMD2(x + 1, y), SIMD2(x, y)].map { $0 * 16 }
    }

    /// A tower of blocks with a sloped quad, a triangle and a second sheet.
    static func still() -> Project {
        var project = Project(layers: [], sheets: [sheet(), .starter(palette: Palette.standard)], palette: [])
        var body = ModelLayer(name: "Tower")
        body.mesh.addBlock(at: .zero, size: 1, uv: { _ in tile(0, 0) }, sheet: project.sheets[0].id)
        body.mesh.addBlock(at: SIMD3(0, 1, 0), size: 1, uv: { _ in tile(3, 2) }, sheet: project.sheets[1].id)
        body.mesh.setFace(
            [SIMD3(1, 0, 1), SIMD3(2, 0, 1), SIMD3(1.5, 1, 0.5), SIMD3(1, 1, 0)], uv: tile(1, 1), sheet: project.sheets[0].id)
        body.mesh.setFace([SIMD3(1, 1, 1), SIMD3(2, 1, 1), SIMD3(1, 2, 1)], uv: Array(tile(1, 0).prefix(3)), sheet: project.sheets[0].id)
        var hidden = ModelLayer(name: "Hidden")
        hidden.isVisible = false
        hidden.mesh.addBlock(at: .zero, size: 3, uv: { _ in tile(0, 0) }, sheet: project.sheets[0].id)
        project.layers = [body, hidden, ModelLayer(name: "Empty")]
        return project
    }

    /// The same tower, with a few pixels of its first sheet that shine at half their strength.
    static func shining() -> Project {
        var project = still()
        project.sheets[0].setGlow(128, of: PixelMask(PixelRect(x: 4, y: 4, width: 8, height: 8)))
        return project
    }

    /// Its indices take up six bytes, so the binary data of the file needs padding.
    static func triangle() -> Project {
        var project = Project(layers: [ModelLayer(name: "Triangle")], sheets: [sheet()], palette: [])
        project.layers[0].mesh.setFace([.zero, .right, .up], uv: Array(tile(0, 0).prefix(3)), sheet: project.sheets[0].id)
        return project
    }

    /// A bending arm on three bones, a hat without weights, a wheel that turns on its own and a cape that does both.
    static func rigged() -> Project {
        var project = Project(layers: [], sheets: [sheet()], palette: [])
        let sheet = project.sheets[0].id
        let lower = project.skeleton.add(name: "Lower", parent: nil, head: SIMD3(0.5, 0.25, 0.5), tail: SIMD3(0.5, 1.5, 0.5))
        let upper = project.skeleton.add(name: "Upper", parent: lower, head: SIMD3(0.5, 1.5, 0.5), tail: SIMD3(0.5, 3, 0.25))
        let hand = project.skeleton.add(name: "Hand", parent: upper, head: SIMD3(0.5, 3, 0.25), tail: SIMD3(1.5, 3.5, 0))
        let other = project.skeleton.add(name: "Other", parent: nil, head: SIMD3(-1, 0, 0), tail: SIMD3(-1, 1, 0))

        var arm = ModelLayer(name: "Arm")
        for y in 0..<4 { arm.mesh.addBlock(at: SIMD3(0, Float(y), 0), size: 1, uv: { _ in tile(Float(y % 2), 1) }, sheet: sheet) }
        arm.mesh.updateVertices(arm.mesh.vertices.indices) { _, vertex in
            switch vertex.position.y {
            case 0: break
            case 1: vertex.setWeight(1, of: lower)
            case 2:
                vertex.setWeight(1, of: lower)
                vertex.setWeight(0.4, of: upper)
            case 3:
                vertex.bones = SIMD4(Int32(lower), Int32(upper), Int32(hand), Int32(other))
                vertex.weights = SIMD4(0.1, 0.3, 0.45, 0.15)
            default: vertex.setWeight(1, of: hand)
            }
        }
        var hat = ModelLayer(name: "Hat")
        hat.mesh.addBlock(at: SIMD3(3, 0, 0), size: 1, uv: { _ in tile(0, 0) }, sheet: sheet)
        var wheel = ModelLayer(name: "Wheel")
        wheel.mesh.addBlock(at: SIMD3(-3, 1, 2), size: 1, uv: { _ in tile(1, 0) }, sheet: sheet)
        var cape = ModelLayer(name: "Cape")
        cape.pivot = SIMD3(0.25, 2, -1)
        cape.mesh.setFace([SIMD3(0, 0, -1), SIMD3(0, 2, -1), SIMD3(1, 2, -1), SIMD3(1, 0, -1)], uv: tile(2, 0), sheet: sheet)
        cape.mesh.updateVertices([1, 2]) { $1.setWeight(1, of: upper) }
        project.layers = [arm, hat, wheel, cape]

        func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis)) }
        var walk = Clip(name: "Walk", frameCount: 24, framesPerSecond: 12)
        walk.updateTrack(.bone(lower)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest))
            $0.setKey(Keyframe(frame: 8, pose: Pose(translation: SIMD3(0.5, 0.25, 0), rotation: turn(70, SIMD3(1, 2, 0.5))), easing: .linear))
            $0.setKey(Keyframe(frame: 20, pose: Pose(rotation: turn(-80, .forward)), easing: .hold))
            $0.setKey(Keyframe(frame: 24, pose: .rest))
        }
        walk.updateTrack(.bone(upper)) {
            $0.setKey(Keyframe(frame: 3, pose: Pose(rotation: turn(-100, .right), scale: SIMD3(1, 1.5, 0.75)), easing: .linear))
            $0.setKey(Keyframe(frame: 15, pose: Pose(rotation: turn(75, .right)), easing: .smooth))
            $0.setKey(Keyframe(frame: 19, pose: Pose(rotation: turn(90, .up)), easing: .smooth))
        }
        walk.updateTrack(.bone(hand)) {
            $0.setKey(Keyframe(frame: 0, pose: Pose(rotation: turn(170, .up)), easing: .linear))
            $0.setKey(Keyframe(frame: 24, pose: Pose(rotation: turn(-170, SIMD3(0.1, 1, 0)))))
        }
        walk.updateTrack(.layer(wheel.id)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest, easing: .linear))
            $0.setKey(Keyframe(frame: 6, pose: Pose(rotation: turn(90, .right)), easing: .linear))
            $0.setKey(Keyframe(frame: 12, pose: Pose(rotation: turn(180, .right)), easing: .linear))
            $0.setKey(Keyframe(frame: 18, pose: Pose(translation: SIMD3(0, 2, 0), rotation: turn(270, .right), scale: SIMD3(2, 1, 1))))
        }
        walk.updateTrack(.layer(cape.id)) {
            $0.setKey(Keyframe(frame: 2, pose: .rest))
            $0.setKey(Keyframe(frame: 14, pose: Pose(translation: SIMD3(0, 0, -0.5), rotation: turn(40, SIMD3(0, 1, 1)))))
        }

        var blink = Clip(name: "Blink", frameCount: 10, framesPerSecond: 24, loops: false)
        blink.updateTrack(.bone(upper)) {
            $0.setKey(Keyframe(frame: 2, pose: Pose(rotation: turn(30, .forward)), easing: .hold))
            $0.setKey(Keyframe(frame: 5, pose: Pose(translation: .up, rotation: turn(-30, .forward)), easing: .hold))
            $0.setKey(Keyframe(frame: 7, pose: Pose(translation: .up)))
        }
        var still = Clip(name: "Still")
        still.updateTrack(.bone(upper)) { $0.setKey(Keyframe(frame: 3, pose: .rest)) }
        project.clips = [walk, blink, Clip(name: "Nothing"), still]
        return project
    }
}

// MARK: Both formats

struct ExportTests {
    /// Clean edges give the texture another layout, see `EdgeTests`. Without them, files are exactly what the project says.
    @Test(arguments: Format.allCases)
    fileprivate func stillModelKeepsShapeNormalsAndTexture(format: Format) throws {
        let project = Sample.still()
        let file = try format.read(project, options: ExportOptions(hasCleanEdges: false))
        let meshes = try file.corners(clip: nil, seconds: 0)
        #expect(Array(meshes.keys) == ["Tower"])
        #expect(file.clips.isEmpty)

        let layer = project.layers[0], corners = try #require(meshes["Tower"])
        for (index, face) in layer.mesh.faces.enumerated() {
            let sheet = project.sheet(face.sheet)!
            for corner in 0..<face.count {
                let position = layer.mesh.position(face[corner]), normal = layer.mesh.normal(of: index)
                let uv = face.uv(at: corner) / SIMD2(Float(sheet.width), Float(sheet.height))
                #expect(corners.contains {
                    distance($0.position / file.unitsPerMetre, position) < 1e-5 && distance($0.normal, normal) < 1e-5 && distance($0.uv, uv) < 1e-5
                })
            }
        }
    }

    @Test func bothFormatsHaveTheSameTexture() throws {
        for project in [Sample.still(), Sample.rigged(), Self.scene()] {
            let glb = try Format.glb.read(project).corners(clip: nil, seconds: 0), fbx = try Format.fbx.read(project).corners(clip: nil, seconds: 0)
            #expect(Set(glb.keys) == Set(fbx.keys))
            for (name, corners) in glb {
                let others = try #require(fbx[name])
                #expect(corners.allSatisfy { corner in others.contains { distance($0.position / 100, corner.position) < 1e-4 && distance($0.normal, corner.normal) < 1e-4 && distance($0.uv, corner.uv) < 1e-5 } }, "\(name)")
            }
        }
    }

    /// Smooth tiles look another way at each corner, and all others stay as flat as they were.
    @Test(arguments: Format.allCases)
    private func smoothTilesHaveADirectionForEveryCorner(_ format: Format) throws {
        for project in [Sample.still(), Sample.rigged()] {
            var project = project
            project.layers[0].mesh.updateFaces { $1.isSmooth = $0 % 5 > 0 }
            // Neither apart at its bones nor moved a little.
            let file = try format.read(project, options: ExportOptions(hasCleanEdges: false)), layer = project.layers[0], mesh = project.hasRig ? layer.mesh.takenApart() : layer.mesh, smooth = mesh.smoothNormals
            let corners = try #require(file.corners(clip: nil, seconds: 0)[layer.name])
            let wanted = mesh.faces.indices.flatMap { index in mesh.faces[index].indices.map { (place: mesh.position($0), normal: mesh.faces[index].isSmooth && smooth[$0] != .zero ? smooth[$0] : mesh.normal(of: index)) } }
            #expect(corners.allSatisfy { corner in wanted.contains { simd_distance($0.place, corner.position / file.unitsPerMetre) < 0.02 && simd_distance($0.normal, corner.normal) < 1e-3 } })
            #expect(corners.contains { abs($0.normal).max() < 0.95 })
        }
    }

    @Test(arguments: Format.allCases)
    fileprivate func posesMatchTheAppAtEveryFrame(format: Format) throws {
        let project = Sample.rigged()
        let file = try format.read(project)
        for clip in project.clips where file.clips.contains(clip.name) {
            for frame in 0...clip.frameCount { try expectSameShape(file, as: project, clip: clip, frame: Double(frame)) }
        }
    }

    @Test(arguments: Format.allCases)
    fileprivate func scaleAppliesToRestAndMotion(format: Format) throws {
        let project = Sample.rigged()
        var options = ExportOptions()
        options.scale = 0.25
        let file = try format.read(project, options: options)
        for frame in [0.0, 5, 13, 19] { try expectSameShape(file, as: project, clip: project.clips[0], frame: frame, scale: 0.25) }
    }

    @Test(arguments: Format.allCases)
    fileprivate func clipsWithoutMotionAreLeftOut(format: Format) throws {
        #expect(try format.read(Sample.rigged()).clips == ["Walk", "Blink"])
        var project = Sample.rigged()
        project.clips.removeFirst(2)
        #expect(try format.read(project).clips.isEmpty)
        var options = ExportOptions()
        options.includesAnimations = false
        #expect(try format.read(Sample.rigged(), options: options).clips.isEmpty)
    }

    @Test(arguments: Format.allCases)
    fileprivate func heldPosesDoNotDrift(format: Format) throws {
        let project = Sample.rigged(), file = try format.read(project)
        let clip = project.clips[1]
        // Between keys, just before the jump and right after it.
        for frame in [2.0, 3.5, 4.98, 5, 6.98, 7, 9.5] { try expectSameShape(file, as: project, clip: clip, frame: frame) }
    }

    @Test(arguments: Format.allCases)
    fileprivate func layersMoveWithoutARig(format: Format) throws {
        var project = Sample.rigged()
        project.skeleton = Skeleton()
        for layer in project.layers.indices {
            project.layers[layer].mesh.updateVertices(project.layers[layer].mesh.vertices.indices) { $1.weights = .zero }
        }
        let file = try format.read(project)
        for frame in 0...24 { try expectSameShape(file, as: project, clip: project.clips[0], frame: Double(frame)) }
    }

    @Test(arguments: Format.allCases, [0.25, 1.37, 4])
    fileprivate func speedChangesTheTimesInTheFile(format: Format, speed: Double) throws {
        var project = Sample.rigged()
        for clip in project.clips.indices { project.clips[clip].speed = speed }
        let file = try format.read(project)
        for frame in stride(from: 0, through: 24, by: 2) { try expectSameShape(file, as: project, clip: project.clips[0], frame: Double(frame)) }
        // The end of the file is the end of the clip.
        let last = try file.corners(clip: "Blink", seconds: project.clips[1].duration), later = try file.corners(clip: "Blink", seconds: 99)
        #expect(last["Arm"]?.map(\.position) == later["Arm"]?.map(\.position))
    }

    /// A body with an arm that carries a hand, a hidden shoulder in between and a hat that stays where it is.
    private static func family() -> Project {
        var project = Sample.rigged()
        project.skeleton = Skeleton()
        let sheet = project.sheets[0].id
        func layer(_ name: String, _ corner: SIMD3<Float>, pivot: SIMD3<Float>? = nil, parent: UUID? = nil) -> ModelLayer {
            var layer = ModelLayer(name: name)
            layer.mesh.addBlock(at: corner, size: 1, uv: { _ in Sample.tile(0, 0) }, sheet: sheet)
            (layer.pivot, layer.parent) = (pivot, parent)
            return layer
        }
        let body = layer("Body", .zero)
        var shoulder = layer("Shoulder", SIMD3(1, 1, 0), pivot: SIMD3(1, 1, 0.5), parent: body.id)
        shoulder.isVisible = false
        let arm = layer("Arm", SIMD3(1, 0, 0), pivot: SIMD3(1, 1, 0.5), parent: shoulder.id)
        let hand = layer("Hand", SIMD3(2, 0, 0), parent: arm.id)
        // The hand comes first in the list, but it still has to follow the arm.
        project.layers = [hand, arm, shoulder, body, layer("Hat", SIMD3(0, 3, 0))]
        var wave = Clip(name: "Wave", frameCount: 20, framesPerSecond: 10)
        func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis)) }
        wave.setPose(Pose(translation: SIMD3(0, 0.5, 0), rotation: turn(20, .up)), of: .layer(body.id), at: 4)
        wave.setPose(Pose(rotation: turn(40, SIMD3(0, 1, 1)), scale: SIMD3(1.2, 1, 1)), of: .layer(shoulder.id), at: 9)
        wave.setPose(Pose(rotation: turn(-70, .forward)), of: .layer(arm.id), at: 6)
        wave.setPose(Pose(translation: SIMD3(0.2, 0, 0), rotation: turn(50, .right)), of: .layer(hand.id), at: 12)
        project.clips = [wave]
        return project
    }

    @Test(arguments: Format.allCases)
    fileprivate func layersFollowTheirParents(format: Format) throws {
        let project = Self.family(), file = try format.read(project)
        for frame in 0...20 { try expectSameShape(file, as: project, clip: project.clips[0], frame: Double(frame)) }
        var options = ExportOptions()
        options.includesAnimations = false
        #expect(try format.read(project, options: options).parents == ["Arm": "Body", "Hand": "Arm"])
        // The hidden layer only takes part because it moves the others.
        #expect(file.parents == ["Shoulder": "Body", "Arm": "Shoulder", "Hand": "Arm"])
    }

    @Test(arguments: Format.allCases)
    fileprivate func layersThatMoveOnTopOfTheirBonesFollowParentsToo(format: Format) throws {
        var project = Sample.rigged()
        let cape = project.layers.firstIndex { $0.name == "Cape" }!, wheel = project.layers.firstIndex { $0.name == "Wheel" }!
        project.setParent(ofLayer: project.layers[cape].id, to: project.layers[wheel].id)
        project.setParent(ofLayer: project.layers[0].id, to: project.layers[cape].id)
        project.setParent(ofLayer: project.layers[1].id, to: project.layers[cape].id)
        let file = try format.read(project)
        for frame in 0...24 { try expectSameShape(file, as: project, clip: project.clips[0], frame: Double(frame)) }
    }

    @Test(arguments: Format.allCases)
    fileprivate func loopsAndCurvesMatchBetweenFrames(format: Format) throws {
        var project = Self.family()
        for (index, easing) in Easing.allCases.enumerated() {
            let target = TrackTarget.layer(project.layers[index % 4].id)
            for frame in project.clips[0].track(target)?.keys.map(\.frame) ?? [] { project.clips[0].setEasing(easing, of: [KeyID(target: target, frame: frame)]) }
        }
        let file = try format.read(project)
        for step in 0...160 where step % 8 != 7 {
            try expectSameShape(file, as: project, clip: project.clips[0], frame: Double(step) / 8, tolerance: 0.03)
        }
    }

    @Test(arguments: Format.allCases)
    fileprivate func readyMadeMotionKeepsBlocksWhole(format: Format) throws {
        var project = Body.grown
        project.skeleton = Body.fitted(.person, project)
        let meshes = project.layers.map(\.mesh)
        project.clips = [Motion.walk, .jump].compactMap { $0.clip(named: $0.rawValue, skeleton: project.skeleton, meshes: meshes) }
        // Nobody has opened Rig since, so the exporter has to attach the model.
        let file = try format.read(project)
        #expect(file.clips == ["walk", "jump"])
        project.addMissingWeights()
        #expect(project.layers[0].mesh.takenApart().faces.count > project.layers[0].mesh.faces.count)
        for clip in project.clips {
            for frame in stride(from: 0, through: clip.frameCount, by: 3) { try expectSameShape(file, as: project, clip: clip, frame: Double(frame), tolerance: 2e-3) }
        }
    }

    /// A crane with bones, the same crane turned and somewhere else, a group of layers without bones, and something hidden.
    fileprivate static func scene() -> Project {
        var project = Sample.rigged()
        (project.objects[0].name, project.objects[0].origin) = ("Crane", SIMD3(0.5, 0, 0.5))
        var twin = project.objects[0].copied(named: "Twin")
        for layer in twin.layers.indices { twin.layers[layer].name += " 2" }
        twin.transform(by: simd_float4x4(translation: SIMD3(6, 1, -2), rotation: simd_quatf(angle: .pi / 2, axis: .up)))
        let family = Self.family()
        var group = family.activeObject.copied(named: "Family")
        for layer in group.layers.indices { group.layers[layer].name += " 3" }
        group.transform(by: simd_float4x4(translation: SIMD3(-8, 0, 0)))
        var hidden = twin.copied(named: "Hidden")
        hidden.isVisible = false
        project.objects += [twin, group, hidden]
        project.sheets += family.sheets
        return project
    }

    @Test(arguments: Format.allCases)
    fileprivate func everyObjectOfASceneMovesOnItsOwn(format: Format) throws {
        let project = Self.scene(), file = try format.read(project), rest = try file.corners(clip: nil, seconds: 0)
        #expect(file.clips == ["Crane Walk", "Crane Blink", "Twin Walk", "Twin Blink", "Family Wave"])
        for object in project.objects where object.isVisible {
            let clip = object.clips[0], name = "\(object.name) \(clip.name)"
            for frame in stride(from: 0, through: clip.frameCount, by: 4) {
                try expectSameShape(file, as: project.focusing(on: object.id), clip: clip, named: name, frame: Double(frame))
            }
            // Everything else stands still meanwhile.
            let posed = try file.corners(clip: name, seconds: 0.7), others = project.objects.filter { $0.isVisible && $0.id != object.id }
            for layer in others.flatMap(\.layers) { #expect(rest[layer.name]?.map(\.position) == posed[layer.name]?.map(\.position)) }
        }
        #expect(rest.count == 4 + 4 + 4)
        // Animations keep their names when nobody else has any.
        var quiet = project
        for object in [1, 2] { quiet.objects[object].clips = [] }
        #expect(try format.read(quiet).clips == ["Walk", "Blink"])
    }

    @Test(arguments: Format.allCases)
    fileprivate func anObjectOnItsOwnStandsInTheMiddle(format: Format) throws {
        var project = Self.scene()
        for index in [0, 2] { project.objects[index].isVisible = false }
        let twin = project.objects[1], alone = project.isolating(twin.id), file = try format.read(project)
        #expect(file.clips == ["Walk", "Blink"])
        for frame in stride(from: 0, through: 24, by: 6) { try expectSameShape(file, as: alone, clip: alone.clips[0], frame: Double(frame)) }
        #expect(simd_distance(alone.bounds!.min + twin.origin, project.objects[1].bounds!.min) < 1e-4)
    }

    @Test(arguments: Format.allCases)
    fileprivate func nothingVisibleIsAnError(format: Format) {
        #expect(throws: ExportError.self) { try format.read(.starter()) }
    }

    /// Writes files that can be opened in other apps, to the folder in TILE3D_SAMPLES.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SAMPLES"] != nil)) func writeSampleFiles() throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["TILE3D_SAMPLES"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var person = RigidPartTests.rigged(Body.grown, .person), dog = RigidPartTests.rigged(Body.dog(), .animal)
        person.clips = Motion.all(for: .person).compactMap { $0.clip(named: $0.rawValue.capitalized, skeleton: person.skeleton, meshes: person.layers.map(\.mesh)) }
        dog.clips = Motion.all(for: .animal).compactMap { $0.clip(named: $0.rawValue.capitalized, skeleton: dog.skeleton, meshes: dog.layers.map(\.mesh)) }
        var scene = person
        scene.objects[0].name = "Person"
        var other = dog.activeObject.copied(named: "Dog")
        other.transform(by: simd_float4x4(translation: SIMD3(3, 0, 0), rotation: simd_quatf(angle: 0.6, axis: .up)))
        scene.objects.append(other)
        scene.sheets += dog.sheets
        let samples = [("Tower", Sample.still()), ("Arm", Sample.rigged()), ("Family", Self.family()), ("Person", person), ("Dog", dog), ("Scene", scene)]
        for (name, project) in samples {
            try GLBExporter.data(for: project, name: name, options: ExportOptions()).write(to: folder.appending(path: "\(name).glb"))
            try FBXExporter.data(for: project, name: name, options: ExportOptions()).write(to: folder.appending(path: "\(name).fbx"))
        }
    }
}

// MARK: glTF

struct GLBTests {
    @Test func structureFollowsTheSpecification() throws {
        var options = ExportOptions()
        for project in [Sample.still(), Sample.rigged(), Sample.triangle(), ExportTests.scene()] {
            for isUnlit in [false, true] {
                options.isUnlit = isUnlit
                let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: options))
                try file.validate()
                #expect((file.json["extensionsUsed"] as? [String]) == (isUnlit ? ["KHR_materials_unlit"] : nil))
            }
        }
    }

    /// Games look for objects and bones by name, so both cranes have the same bones, each below its own object.
    @Test func objectsKeepTheirSkeletonsApart() throws {
        let project = ExportTests.scene(), file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions()))
        let nodes = file.list("nodes"), roots = file.list("scenes")[0]["nodes"] as! [Int], places = file.nodeMatrices(clip: nil, seconds: 0)
        #expect(roots.map { nodes[$0]["name"] as! String } == ["Crane", "Twin", "Family"])
        for (root, object) in zip(roots, project.objects) { #expect(distance(places[root].translation, object.origin) < 1e-6) }
        func below(_ index: Int) -> [Int] { [index] + (nodes[index]["children"] as? [Int] ?? []).flatMap(below) }
        let skins = file.list("skins")
        #expect(skins.map { $0["name"] as! String } == ["Crane", "Twin"])
        let bones = skins.map { ($0["joints"] as! [Int]).map { nodes[$0]["name"] as! String } }
        #expect(bones[0].prefix(5) == ["Root", "Lower", "Upper", "Hand", "Other"] && bones[1].prefix(5) == bones[0].prefix(5))
        for (root, skin) in zip(roots, skins) { #expect(Set(below(root)).isSuperset(of: skin["joints"] as! [Int])) }
        #expect(file.list("images").count == 2)
    }

    @Test func modelsWithoutBonesHaveNoSkin() throws {
        let file = try GLBReader(GLBExporter.data(for: Sample.still(), name: "Test", options: ExportOptions()))
        #expect(file.json["skins"] == nil && file.json["animations"] == nil)
        #expect(file.list("nodes").count == 1)
        #expect(file.list("materials").count == 2)
        #expect(file.list("meshes")[0].list("primitives").count == 2)
        // 11 quads and one triangle, with corners of their own.
        let primitives = file.list("meshes")[0].list("primitives")
        let vertices = primitives.map { file.list("accessors")[$0.object("attributes").int("POSITION")!].int("count")! }
        let indices = primitives.map { file.list("accessors")[$0.int("indices")!].int("count")! }
        #expect(vertices.reduce(0, +) == Sample.still().layers[0].mesh.faces.reduce(0) { $0 + $1.count })
        #expect(indices.reduce(0, +) == Sample.still().layers[0].mesh.triangleCount * 3)

        var options = ExportOptions()
        options.includesRig = false
        let bare = try GLBReader(GLBExporter.data(for: Sample.rigged(), name: "Test", options: options))
        #expect(bare.json["skins"] == nil)
        #expect(bare.list("nodes").count == 4)
    }

    @Test func cornerColorsAreLinearAndOnlyThereWhenUsed() throws {
        var project = Sample.triangle()
        func colors() throws -> [[Float]]? {
            let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions()))
            try file.validate()
            return file.list("meshes")[0].list("primitives")[0].object("attributes").int("COLOR_0").map(file.floats)
        }
        #expect(try colors() == nil)
        project.layers[0].mesh.update(face: 0) { $0.setTint(RGBA(r: 188, g: 255, b: 0, a: 255), at: 1) }
        let written = try #require(try colors())
        #expect(written[0] == [1, 1, 1, 1])
        #expect(abs(written[1][0] - 0.503) < 0.002 && written[1][1] == 1 && written[1][2] == 0)
    }

    @Test func alphaFollowsThePixelsInUse() throws {
        func mode(tile: [SIMD2<Float>]) throws -> String? {
            var project = Sample.still()
            project.layers = [ModelLayer(name: "Tile")]
            project.layers[0].mesh.setFace([.zero, .right, .right + .up, .up], uv: tile, sheet: project.sheets[0].id)
            let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions()))
            return file.list("materials")[0]["alphaMode"] as? String
        }
        #expect(try mode(tile: Sample.tile(0, 0)) == "OPAQUE")
        #expect(try mode(tile: Sample.tile(1, 0)) == "OPAQUE")
        #expect(try mode(tile: Sample.tile(2, 0)) == "MASK")
        #expect(try mode(tile: Sample.tile(3, 0)) == "BLEND")
        // The box around this slanted tile reaches into the holes next to it, but the tile itself does not.
        #expect(try mode(tile: [SIMD2(16, 0), SIMD2(16, 32), SIMD2(48, 32), SIMD2(28, 15)]) == "OPAQUE")
        #expect(try mode(tile: Sample.tile(1.5, 0)) == "MASK")
    }

    @Test func onlyTilesThatShineThroughAreBlended() throws {
        var project = Sample.still()
        project.layers = [ModelLayer(name: "Window")]
        let sheet = project.sheets[0].id
        for (index, tile) in [Sample.tile(0, 0), Sample.tile(2, 0), Sample.tile(3, 0), Sample.tile(0, 1)].enumerated() {
            let x = Float(index)
            project.layers[0].mesh.setFace([SIMD3(x, 0, 0), SIMD3(x + 1, 0, 0), SIMD3(x + 1, 1, 0), SIMD3(x, 1, 0)], uv: tile, sheet: sheet)
        }
        let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions()))
        try file.validate()
        #expect(file.list("materials").map { $0["alphaMode"] as? String } == ["MASK", "BLEND"])
        #expect(file.list("materials").map { $0["name"] as? String } == ["Blocks", "Blocks Clear"])
        // Both show the same picture, which is only in the file once.
        #expect(file.list("images").count == 1 && file.list("textures").count == 1)
        let counts = file.list("meshes")[0].list("primitives").map { file.list("accessors")[$0.int("indices")!].int("count")! }
        #expect(counts == [18, 6])
        let binary = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions()))
        #expect(binary.objects.filter { $0.name == "Video" }.count == 1 && binary.objects.filter { $0.name == "Material" }.count == 2)
    }

    @Test func clipsSayWhetherTheyLoop() throws {
        let file = try GLBReader(GLBExporter.data(for: Sample.rigged(), name: "Test", options: ExportOptions()))
        #expect(file.list("animations").map { $0.object("extras")["loop"] as? Bool } == [true, false])
    }

    @Test func texturesAreUnchangedAndSharp() throws {
        let project = Sample.still()
        let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions(hasCleanEdges: false)))
        for (image, sheet) in zip(file.list("images"), project.sheets) {
            #expect(image["name"] as? String == sheet.name)
            let data = file.view(image.int("bufferView")!)
            #expect(PixelImage(data: data)?.pixels == sheet.composite.pixels)
            #expect(CGImageSourceCreateWithData(data as CFData, nil).map(CGImageSourceGetType) == "public.png" as CFString)
        }
        let sampler = file.list("samplers")[0]
        #expect(["magFilter", "minFilter", "wrapS", "wrapT"].map { sampler.int($0) } == [9728, 9728, 33071, 33071])
    }

    /// Engines multiply this picture with 1 and add it to everything else.
    @Test func whatShinesIsEmissive() throws {
        let project = Sample.shining(), sheet = project.sheets[0]
        let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions(hasCleanEdges: false)))
        try file.validate()
        let materials = file.list("materials"), shining = try #require(materials.first { $0["name"] as? String == "Blocks" })
        #expect(shining.numbers("emissiveFactor") == [1, 1, 1])
        #expect(shining.object("extensions").object("KHR_materials_emissive_strength")["emissiveStrength"] as? Double == 2)
        #expect(file.json["extensionsUsed"] as? [String] == ["KHR_materials_emissive_strength"])
        let texture = file.list("textures")[try #require(shining.object("emissiveTexture").int("index"))]
        let picture = try #require(PixelImage(data: file.view(file.list("images")[texture.int("source")!].int("bufferView")!)))
        #expect(picture.width == sheet.width && picture.height == sheet.height)
        let color = sheet.composite[5, 6]
        #expect(abs(Int(picture[5, 6].r) - Int(color.r) / 2) < 2 && abs(Int(picture[5, 6].b) - Int(color.b) / 2) < 2)
        #expect(picture[3, 4] == .black && picture[12, 12] == .black && picture.pixels.allSatisfy { $0.a == 255 })
        // The other sheet has no light, and neither do both have a second picture of their colors.
        #expect(materials.count { $0["emissiveTexture"] != nil } == 1 && file.list("images").count == 3)
    }

    /// Collisions have a material without a picture, and light belongs to the model alone.
    @Test func collisionsAreNotEmissive() throws {
        var project = Sample.shining(), options = ExportOptions()
        for naming in [CollisionNaming.godot, .plain] {
            options.collisions = naming
            #expect(project.hasCollisions || project.addCollision(.exact, to: project.activeObjectID) != nil)
            let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: options)), materials = file.list("materials")
            try file.validate()
            #expect(materials.count { $0["emissiveTexture"] != nil } == 1 && materials.first { $0["emissiveTexture"] != nil }?["name"] as? String == "Blocks")
            #expect(materials.filter { ($0["name"] as? String)?.hasPrefix("Collision") == true }.allSatisfy { $0["emissiveFactor"] == nil && $0["extensions"] == nil })
        }
        options.collisions = .unreal
        let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: options))
        #expect(file.connections.count { $0.property == "EmissiveColor" } == 1)
    }

    @Test func nothingElseChangesInFilesWithoutLight() throws {
        func data(_ project: Project, isUnlit: Bool = false) throws -> Data {
            var options = ExportOptions()
            options.isUnlit = isUnlit
            return try GLBExporter.data(for: project, name: "Test", options: options)
        }
        let plain = Sample.still()
        var shining = plain
        // Light on a tile that nobody sees on this model.
        shining.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 2, y: 20, width: 4, height: 4)))
        #expect(try data(shining) == data(plain))
        // Without light from outside, everything shows its full color. The specification wants no other light then.
        let unlit = try GLBReader(data({ var project = plain; project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4))); return project }(), isUnlit: true))
        #expect(unlit.list("materials").allSatisfy { $0["emissiveTexture"] == nil } && unlit.json["extensionsUsed"] as? [String] == ["KHR_materials_unlit"])
    }

    @Test func heldClipsUseStepsAndKeysAreSparse() throws {
        let file = try GLBReader(GLBExporter.data(for: Sample.rigged(), name: "Test", options: ExportOptions()))
        let animations = file.list("animations")
        #expect(animations[1].list("samplers").allSatisfy { $0["interpolation"] as? String == "STEP" })
        #expect(animations[0].list("samplers").allSatisfy { $0["interpolation"] as? String == "LINEAR" })
        for (animation, duration) in zip(animations, [2.0, 10.0 / 24]) {
            for sampler in animation.list("samplers") {
                let times = file.floats(sampler.int("input")!)
                #expect(times.first == [0] && abs(Double(times.last![0]) - duration) < 1e-6)
            }
        }
        // Four linear quarter turns do not need a key in between.
        let wheel = file.list("nodes").firstIndex { $0["name"] as? String == "Wheel" }!
        let channel = animations[0].list("channels").first {
            $0.object("target").int("node") == wheel && $0.object("target")["path"] as? String == "rotation"
        }!
        // After that the wheel turns back to where the loop begins, which is a curve.
        #expect(file.floats(animations[0].list("samplers")[channel.int("sampler")!].int("input")!).filter { $0[0] <= 1.5 }.count <= 4)
    }

    @Test func jointsSitAtTheirBones() throws {
        let project = Sample.rigged()
        let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: ExportOptions()))
        let nodes = file.list("nodes"), places = file.nodeMatrices(clip: nil, seconds: 0)
        for bone in project.skeleton.bones {
            let index = try #require(nodes.firstIndex { $0["name"] as? String == bone.name })
            #expect(distance(places[index].translation, bone.head) < 1e-6)
        }
        let names = nodes.compactMap { $0["name"] as? String }
        #expect(Set(names).count == names.count)
    }
}

private typealias JSON = [String: Any]

private extension JSON {
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func object(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
    func list(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func numbers(_ key: String) -> [Double]? { (self[key] as? [NSNumber])?.map(\.doubleValue) }
}

/// Reads a GLB file with nothing but the specification in mind.
private struct GLBReader: ReadableModel {
    struct Problem: Error { var text: String }

    let json: JSON
    let binary: Data
    let unitsPerMetre: Float = 1

    init(_ data: Data) throws {
        func number(_ at: Int) -> Int { Int(data.loadUnaligned(at, as: UInt32.self)) }
        guard data.prefix(4) == Data("glTF".utf8), number(4) == 2, number(8) == data.count, data.count % 4 == 0 else { throw Problem(text: "Header") }
        var chunks: [(type: Int, content: Data)] = []
        var position = 12
        while position < data.count {
            let length = number(position)
            guard length % 4 == 0, position + 8 + length <= data.count else { throw Problem(text: "Chunk") }
            chunks.append((number(position + 4), Data(data[position + 8..<position + 8 + length])))
            position += 8 + length
        }
        guard chunks.map(\.type) == [0x4E4F_534A, 0x004E_4942] else { throw Problem(text: "Chunk types") }
        json = try JSONSerialization.jsonObject(with: chunks[0].content) as? JSON ?? [:]
        binary = chunks[1].content
    }

    func list(_ key: String) -> [JSON] { json.list(key) }

    var parents: [String: String] {
        let nodes = list("nodes"), joints = Set(list("skins").flatMap { $0["joints"] as? [Int] ?? [] })
        return Dictionary(uniqueKeysWithValues: nodes.indices.filter { !joints.contains($0) }.flatMap { index in
            (nodes[index]["children"] as? [Int] ?? []).map { (nodes[$0]["name"] as! String, nodes[index]["name"] as! String) }
        })
    }

    // MARK: Data

    func view(_ index: Int) -> Data {
        let view = list("bufferViews")[index], start = view.int("byteOffset") ?? 0
        return Data(binary[start..<start + view.int("byteLength")!])
    }

    private static let widths = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16]
    private static let sizes = [5121: 1, 5123: 2, 5125: 4, 5126: 4]

    private func elements<T>(_ index: Int, as type: T.Type) -> [[T]] {
        let accessor = list("accessors")[index], data = view(accessor.int("bufferView")!)
        let width = Self.widths[accessor["type"] as! String]!, stride = MemoryLayout<T>.size
        return (0..<accessor.int("count")!).map { item in
            (0..<width).map { data.loadUnaligned((item * width + $0) * stride, as: T.self) }
        }
    }

    func floats(_ index: Int) -> [[Float]] { elements(index, as: Float.self) }

    func integers(_ index: Int) -> [[Int]] {
        switch list("accessors")[index].int("componentType") {
        case 5121: elements(index, as: UInt8.self).map { $0.map(Int.init) }
        case 5123: elements(index, as: UInt16.self).map { $0.map(Int.init) }
        default: elements(index, as: UInt32.self).map { $0.map(Int.init) }
        }
    }

    // MARK: Scene

    var clips: [String] { list("animations").map { $0["name"] as! String } }

    func nodeMatrices(clip: String?, seconds: Double) -> [simd_float4x4] {
        let nodes = list("nodes")
        var translations = nodes.map { vector($0.numbers("translation") ?? [0, 0, 0]) }
        var rotations = nodes.map { simd_quatf(vector: SIMD4<Float>(($0.numbers("rotation") ?? [0, 0, 0, 1]).map(Float.init))) }
        var scales = nodes.map { vector($0.numbers("scale") ?? [1, 1, 1]) }
        if let animation = list("animations").first(where: { $0["name"] as? String == clip }) {
            for channel in animation.list("channels") {
                let sampler = animation.list("samplers")[channel.int("sampler")!]
                let target = channel.object("target"), node = target.int("node")!
                let isRotation = target["path"] as? String == "rotation"
                let value = sample(sampler, at: Float(seconds), isRotation: isRotation)
                switch target["path"] as? String {
                case "translation": translations[node] = value.xyz
                case "rotation": rotations[node] = simd_quatf(vector: value)
                default: scales[node] = value.xyz
                }
            }
        }
        let parents = Dictionary(nodes.enumerated().flatMap { index, node in
            (node["children"] as? [Int] ?? []).map { ($0, index) }
        }, uniquingKeysWith: { first, _ in first })
        func place(_ index: Int) -> simd_float4x4 {
            let own = simd_float4x4(translation: translations[index], rotation: rotations[index], scale: scales[index])
            return parents[index].map { place($0) * own } ?? own
        }
        return nodes.indices.map(place)
    }

    private func vector(_ numbers: [Double]) -> SIMD3<Float> { SIMD3(Float(numbers[0]), Float(numbers[1]), Float(numbers[2])) }

    private func sample(_ sampler: JSON, at time: Float, isRotation: Bool) -> SIMD4<Float> {
        let times = floats(sampler.int("input")!).map { $0[0] }
        let values = floats(sampler.int("output")!).map { SIMD4($0 + Array(repeating: 0, count: 4 - $0.count)) }
        guard let next = times.firstIndex(where: { $0 > time }) else { return values.last! }
        guard next > 0 else { return values[0] }
        if sampler["interpolation"] as? String == "STEP" { return values[next - 1] }
        let a = values[next - 1], t = (time - times[next - 1]) / (times[next] - times[next - 1])
        var b = values[next]
        guard isRotation else { return a + (b - a) * t }
        // The slerp from appendix C of the specification.
        var cosine = dot(a, b)
        if cosine < 0 { (b, cosine) = (-b, -cosine) }
        guard cosine < 0.99999 else { return simd_normalize(a + (b - a) * t) }
        let angle = acos(cosine)
        return a * (sin(angle * (1 - t)) / sin(angle)) + b * (sin(angle * t) / sin(angle))
    }

    func corners(clip: String?, seconds: Double) throws -> [String: [Corner]] {
        let places = nodeMatrices(clip: clip, seconds: seconds)
        var result: [String: [Corner]] = [:]
        for (index, node) in list("nodes").enumerated() {
            guard let mesh = node.int("mesh") else { continue }
            var corners: [Corner] = []
            for primitive in list("meshes")[mesh].list("primitives") {
                let attributes = primitive.object("attributes")
                let positions = floats(attributes.int("POSITION")!).map { SIMD3($0) }
                let normals = floats(attributes.int("NORMAL")!).map { SIMD3($0) }
                // Collisions have no picture.
                let uvs = attributes.int("TEXCOORD_0").map(floats)?.map { SIMD2($0) } ?? Array(repeating: .zero, count: positions.count)
                var matrices = Array(repeating: places[index], count: positions.count)
                if let skin = node.int("skin").map({ list("skins")[$0] }) {
                    let joints = skin["joints"] as! [Int]
                    let inverse = floats(skin.int("inverseBindMatrices")!).map { m in
                        simd_float4x4(SIMD4(m[0...3]), SIMD4(m[4...7]), SIMD4(m[8...11]), SIMD4(m[12...15]))
                    }
                    let palette = joints.indices.map { places[joints[$0]] * inverse[$0] }
                    matrices = zip(integers(attributes.int("JOINTS_0")!), floats(attributes.int("WEIGHTS_0")!)).map { joints, weights in
                        (0..<4).reduce(simd_float4x4()) { $0 + palette[joints[$1]] * weights[$1] }
                    }
                }
                corners += positions.indices.map {
                    Corner(position: matrices[$0].transform(point: positions[$0]), normal: normals[$0], uv: uvs[$0])
                }
            }
            result[node["name"] as! String] = corners
        }
        return result
    }

    // MARK: Validation

    /// Looks for the mistakes that the official validator reports as errors or warnings.
    func validate() throws {
        #expect(json.object("asset")["version"] as? String == "2.0")
        expectNoEmptyLists(json, path: "")

        let buffers = list("buffers"), views = list("bufferViews"), accessors = list("accessors")
        #expect(buffers.count == 1 && buffers[0]["uri"] == nil)
        let length = buffers[0].int("byteLength")!
        #expect(length <= binary.count && binary.count - length < 4)
        for view in views {
            #expect(view.int("byteOffset")! % 4 == 0 && view.int("byteLength")! > 0)
            #expect(view.int("byteOffset")! + view.int("byteLength")! <= length)
        }
        for (index, accessor) in accessors.enumerated() {
            let size = Self.sizes[accessor.int("componentType")!]! * Self.widths[accessor["type"] as! String]!
            #expect(accessor.int("count")! * size <= views[accessor.int("bufferView")!].int("byteLength")!)
            guard let low = accessor.numbers("min"), let high = accessor.numbers("max") else { continue }
            let values = floats(index)
            for column in low.indices {
                #expect(low[column] == Double(values.map { $0[column] }.min()!) && high[column] == Double(values.map { $0[column] }.max()!))
            }
        }

        let nodes = list("nodes")
        let children = nodes.flatMap { $0["children"] as? [Int] ?? [] }
        #expect(Set(children).count == children.count)
        let roots = list("scenes")[0]["nodes"] as! [Int]
        #expect(Set(roots) == Set(nodes.indices).subtracting(children))

        for node in nodes {
            #expect((node["skin"] == nil) || (node["mesh"] != nil && node["translation"] == nil))
        }
        for skin in list("skins") {
            let joints = skin["joints"] as! [Int]
            #expect(Set(joints).count == joints.count)
            #expect(accessors[skin.int("inverseBindMatrices")!].int("count") == joints.count)
            var below = [skin.int("skeleton")!], position = 0
            while position < below.count {
                below += nodes[below[position]]["children"] as? [Int] ?? []
                position += 1
            }
            #expect(Set(joints).isSubset(of: below))
        }

        for mesh in list("meshes") {
            for primitive in mesh.list("primitives") { validate(primitive, jointCount: list("skins").compactMap { ($0["joints"] as? [Int])?.count }.min() ?? 0) }
        }
        for animation in list("animations") {
            let targets = animation.list("channels").map { "\($0.object("target").int("node")!) \($0.object("target")["path"]!)" }
            #expect(Set(targets).count == targets.count)
            for channel in animation.list("channels") {
                let sampler = animation.list("samplers")[channel.int("sampler")!]
                #expect(nodes[channel.object("target").int("node")!]["skin"] == nil)
                let input = accessors[sampler.int("input")!], times = floats(sampler.int("input")!).map { $0[0] }
                #expect(input["min"] != nil && input["max"] != nil && times[0] >= 0)
                #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
                let values = floats(sampler.int("output")!)
                #expect(values.count == times.count)
                if channel.object("target")["path"] as? String == "rotation" {
                    #expect(values.allSatisfy { abs(simd_length(SIMD4($0)) - 1) < 1e-5 })
                }
            }
        }
    }

    private func validate(_ primitive: JSON, jointCount: Int) {
        let attributes = primitive.object("attributes"), accessors = list("accessors"), views = list("bufferViews")
        let count = accessors[attributes.int("POSITION")!].int("count")!
        #expect(accessors[attributes.int("POSITION")!]["min"] != nil)
        for accessor in attributes.values.compactMap({ $0 as? Int }) {
            #expect(accessors[accessor].int("count") == count)
            #expect(views[accessors[accessor].int("bufferView")!].int("target") == 34962)
        }
        let indices = integers(primitive.int("indices")!).map { $0[0] }
        #expect(indices.count % 3 == 0 && indices.allSatisfy { $0 < count && $0 != 65535 })
        #expect(views[accessors[primitive.int("indices")!].int("bufferView")!].int("target") == 34963)
        let positions = floats(attributes.int("POSITION")!).map { SIMD3($0) }
        let normals = floats(attributes.int("NORMAL")!).map { SIMD3($0) }
        #expect(normals.allSatisfy { abs(simd_length($0) - 1) < 1e-5 })
        for start in stride(from: 0, to: indices.count, by: 3) {
            let (a, b, c) = (indices[start], indices[start + 1], indices[start + 2])
            // Counterclockwise triangles face the way their normal points.
            #expect(dot(cross(positions[b] - positions[a], positions[c] - positions[a]), normals[a]) > 0)
        }
        guard let joints = attributes.int("JOINTS_0").map(integers) else { return }
        for (joints, weights) in zip(joints, floats(attributes.int("WEIGHTS_0")!)) {
            let used = (0..<4).filter { weights[$0] > 0 }
            #expect(joints.allSatisfy { $0 < jointCount } && weights.allSatisfy { $0 >= 0 })
            #expect(Set(used.map { joints[$0] }).count == used.count)
            #expect((0..<4).allSatisfy { weights[$0] > 0 || joints[$0] == 0 })
            #expect(abs(weights.reduce(0) { $0 + Double($1) } - 1) <= 2e-7 * Double(used.count))
        }
    }

    private func expectNoEmptyLists(_ value: Any, path: String) {
        if let object = value as? JSON {
            for (key, value) in object { expectNoEmptyLists(value, path: "\(path)/\(key)") }
        } else if let list = value as? [Any] {
            #expect(!list.isEmpty, "\(path)")
            for value in list { expectNoEmptyLists(value, path: path) }
        }
    }
}

// MARK: FBX

struct FBXTests {
    @Test func objectsAreCompleteAndConnected() throws {
        for project in [Sample.still(), Sample.rigged(), ExportTests.scene()] {
            let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions()))
            let objects = file.objects, ids = objects.map { $0.values[0].integer }
            #expect(Set(ids).count == ids.count && !ids.contains(0))
            for connection in file.connections {
                #expect(ids.contains(connection.child) && (connection.parent == 0 || ids.contains(connection.parent)))
            }
            for record in file.root["Definitions"]!.children where record.name == "ObjectType" && record.values[0].text != "GlobalSettings" {
                #expect(record["Count"]!.values[0].integer == Int64(objects.filter { $0.name == record.values[0].text }.count))
            }
            #expect(file.root["Definitions"]!["Count"]!.values[0].integer == Int64(objects.count + 1))
            for object in objects where object.name != "AnimationCurve" && object.name != "AnimationLayer" && object.name != "Pose" && object.name != "Deformer" {
                #expect(object["Properties70"] != nil, "\(object.name)")
            }
            #expect(file.property("UnitScaleFactor", of: file.root["GlobalSettings"]!)?[0] == 1)
            #expect(file.property("UpAxis", of: file.root["GlobalSettings"]!)?[0] == 1)
        }
    }

    @Test func geometryListsFit() throws {
        let project = Sample.still()
        let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions()))
        let geometry = try #require(file.objects.first { $0.name == "Geometry" })
        let polygons = geometry["PolygonVertexIndex"]!.values[0].numbers.map(Int.init)
        let count = polygons.filter { $0 < 0 }.count
        // The slanted quad is not a parallelogram, so it becomes two triangles.
        #expect(count == project.layers[0].mesh.faces.count + 1)
        #expect(polygons.last! < 0)
        #expect(geometry["Vertices"]!.values[0].numbers.count == project.layers[0].mesh.vertices.count * 3)
        #expect(geometry["LayerElementNormal"]!["Normals"]!.values[0].numbers.count == polygons.count * 3)
        #expect(geometry["LayerElementUV"]!["UVIndex"]!.values[0].numbers.count == polygons.count)
        #expect(geometry["LayerElementSmoothing"]!["Smoothing"]!.values[0].numbers.count == count)
        let slots = geometry["LayerElementMaterial"]!["Materials"]!.values[0].numbers
        #expect(slots.count == count && Set(slots) == [0, 1])
        #expect(file.objects.filter { $0.name == "Material" }.count == 2)
        #expect(!file.objects.contains { $0.name == "Deformer" || $0.name == "NodeAttribute" || $0.name == "Pose" })
    }

    @Test func texturesAreEmbedded() throws {
        let project = Sample.still()
        let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions(hasCleanEdges: false)))
        let videos = file.objects.filter { $0.name == "Video" }, textures = file.objects.filter { $0.name == "Texture" }
        #expect(videos.count == 2 && textures.count == 2)
        for (index, sheet) in project.sheets.enumerated() {
            #expect(PixelImage(data: videos[index]["Content"]!.values[0].data)?.pixels == sheet.composite.pixels)
            // Readers look up the embedded picture by this name.
            #expect(videos[index]["RelativeFilename"]!.values[0].text == textures[index]["RelativeFilename"]!.values[0].text)
            #expect(file.property("WrapModeU", of: textures[index])?[0] == 1)
        }
    }

    /// Unity and Unreal Engine look for a texture that is connected to this property. Unity also wants a factor above zero.
    @Test func lightIsATextureOfItsOwn() throws {
        let project = Sample.shining()
        let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions(hasCleanEdges: false)))
        let connection = try #require(file.connections.first { $0.property == "EmissiveColor" })
        #expect(file.connections.count { $0.property == "EmissiveColor" } == 1)
        let material = try #require(file.objects.first { $0.values[0].integer == connection.parent }), texture = try #require(file.objects.first { $0.values[0].integer == connection.child })
        #expect(material.name == "Material" && file.name(of: material) == "Blocks" && texture.name == "Texture")
        #expect(file.property("EmissiveColor", of: material) == [1, 1, 1] && file.property("EmissiveFactor", of: material) == [1])
        let video = try #require(file.objects.first { object in object.name == "Video" && file.connections.contains { $0.child == object.values[0].integer && $0.parent == connection.child } })
        #expect(PixelImage(data: video["Content"]!.values[0].data)?.pixels == project.sheets[0].emission?.pixels)
        #expect(video["RelativeFilename"]!.values[0].text == texture["RelativeFilename"]!.values[0].text)
        #expect(Set(file.objects.filter { $0.name == "Video" }.map { $0["RelativeFilename"]!.values[0].text }).count == 3)
        // Sheets without light stay the way they were.
        let plain = try FBXReader(FBXExporter.data(for: Sample.still(), name: "Test", options: ExportOptions()))
        for material in plain.objects.filter({ $0.name == "Material" }) {
            #expect(plain.property("EmissiveColor", of: material) == [0, 0, 0] && plain.property("EmissiveFactor", of: material) == nil)
        }
    }

    @Test func bindPosesAgreeWithTheRigs() throws {
        let project = ExportTests.scene()
        let file = try FBXReader(FBXExporter.data(for: project, name: "Test", options: ExportOptions()))
        let places = file.modelMatrices(clip: nil, seconds: 0), poses = file.objects.filter { $0.name == "Pose" }
        #expect(poses.count == 2)
        for pose in poses {
            let entries = pose.children.filter { $0.name == "PoseNode" }
            #expect(pose["NbPoseNodes"]!.values[0].integer == Int64(entries.count))
            for entry in entries {
                let matrix = FBXReader.matrix(entry["Matrix"]!.values[0].numbers)
                #expect(distance(matrix.translation, places[entry["Node"]!.values[0].integer]!.translation) < 1e-3)
            }
        }
        let limbs = file.objects.filter { $0.name == "Model" && $0.values[2].text == "LimbNode" }
        for bone in project.skeleton.bones {
            let limb = try #require(limbs.first { file.name(of: $0) == bone.name })
            #expect(distance(places[limb.values[0].integer]!.translation / 100, bone.head) < 1e-5)
        }
        for cluster in file.objects where cluster.name == "Deformer" && cluster.values[2].text == "Cluster" {
            let link = FBXReader.matrix(cluster["TransformLink"]!.values[0].numbers)
            let mesh = FBXReader.matrix(cluster["Transform"]!.values[0].numbers)
            // Both cranes hold on to their tiles from where they stand.
            #expect([project.objects[0].origin, project.objects[1].origin].contains { distance((link * mesh).translation, $0 * 100) < 1e-3 })
        }
    }

    @Test func curvesNeverJumpBetweenFrames() throws {
        let file = try FBXReader(FBXExporter.data(for: Sample.rigged(), name: "Test", options: ExportOptions()))
        for curve in file.objects where curve.name == "AnimationCurve" {
            let times = curve["KeyTime"]!.values[0].numbers, values = curve["KeyValueFloat"]!.values[0].numbers
            #expect(times.count == values.count && zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
            #expect(curve["KeyAttrRefCount"]!.values[0].numbers.reduce(0, +) == Double(times.count))
        }
        // The wheel turns by 15 degrees in every frame and passes the point where two axes line up in the hand.
        for target in ["Wheel", "Hand"] {
            let model = try #require(file.objects.first { $0.name == "Model" && file.name(of: $0) == target })
            for frame in 1...24 {
                func angles(_ frame: Int) -> SIMD3<Float> {
                    file.animated("Lcl Rotation", of: model.values[0].integer, clip: "Walk", seconds: Double(frame) / 12)!
                }
                #expect(simd_reduce_max(abs(angles(frame) - angles(frame - 1))) < 45, "\(target) at frame \(frame)")
            }
        }
    }

    @Test func anglesFollowEveryRotation() {
        // Tumbles through all three axes, including the places where two of them line up.
        let tumble = (0...720).map { step in
            simd_quatf(angle: Float(step) * .pi / 180, axis: .up) * simd_quatf(angle: Float(step % 90) * .pi / 90, axis: .right)
        }
        let locked = (0...360).map { step in
            simd_quatf(angle: .pi / 2, axis: .up) * simd_quatf(angle: Float(step) * .pi / 180, axis: .right)
        }
        for rotations in [tumble, locked] {
            for (rotation, degrees) in zip(rotations, ExportCurve.eulerDegrees(rotations)) {
                let same = FBXReader.rotation(degrees: degrees.xyz)
                #expect(abs(abs(simd_dot(rotation, same)) - 1) < 1e-5)
            }
        }
        let angles = ExportCurve.eulerDegrees(locked)
        #expect(zip(angles, angles.dropFirst()).allSatisfy { simd_reduce_max(abs($0 - $1)) < 1.1 })
    }
}

/// Reads binary FBX 7.4 with strict checks of its layout.
private struct FBXReader: ReadableModel {
    struct Problem: Error { var text: String }

    enum Value {
        case number(Double), integer(Int64), text(String), data(Data), numbers([Double])

        var integer: Int64 { if case .integer(let value) = self { value } else { -1 } }
        var text: String { if case .text(let value) = self { value } else { "" } }
        var data: Data { if case .data(let value) = self { value } else { Data() } }
        var numbers: [Double] { if case .numbers(let value) = self { value } else { [] } }
        var number: Double? {
            switch self {
            case .number(let value): value
            case .integer(let value): Double(value)
            default: nil
            }
        }
    }

    struct Record {
        var name: String
        var values: [Value]
        var children: [Record] = []
        subscript(name: String) -> Record? { children.first { $0.name == name } }
    }

    struct Connection { var child: Int64, parent: Int64, property: String? }

    let root: Record
    let connections: [Connection]
    var objects: [Record] { root["Objects"]!.children }
    /// The file says how many centimetres one of its units has.
    var unitsPerMetre: Float { Float(100 / property("UnitScaleFactor", of: root["GlobalSettings"]!)![0]) }

    init(_ data: Data) throws {
        guard data.prefix(23) == Data("Kaydara FBX Binary  \0\u{1A}\0".utf8), data.loadUnaligned(23, as: UInt32.self) == 7400 else {
            throw Problem(text: "Header")
        }
        var position = 27
        var records: [Record] = []
        while let record = try Self.record(in: data, at: &position) { records.append(record) }
        root = Record(name: "", values: [], children: records)
        connections = root["Connections"]!.children.map {
            Connection(child: $0.values[1].integer, parent: $0.values[2].integer, property: $0.values.count > 3 ? $0.values[3].text : nil)
        }

        let footer = data[position...]
        let start: [UInt8] = [0xFA, 0xBC, 0xAB, 0x09, 0xD0, 0xC8, 0xD4, 0x66, 0xB1, 0x76, 0xFB, 0x83, 0x1C, 0xF7, 0x26, 0x7E]
        let end: [UInt8] = [0xF8, 0x5A, 0x8C, 0x6A, 0xDE, 0xF5, 0xD9, 0x7E, 0xEC, 0xE9, 0x0C, 0xE3, 0x75, 0x8F, 0x29, 0x0B]
        let version = data.count - 140
        guard Array(footer.prefix(16)) == start, Array(footer.suffix(16)) == end,
              version % 16 == 0, data.loadUnaligned(version, as: UInt32.self) == 7400,
              (1...16).contains(version - position - 20), data[position + 16..<version].allSatisfy({ $0 == 0 }),
              data[version + 4..<data.count - 16].allSatisfy({ $0 == 0 }) else { throw Problem(text: "Footer") }
    }

    /// Returns nil at the empty record that ends a list.
    private static func record(in data: Data, at position: inout Int) throws -> Record? {
        let start = position
        func header(_ index: Int) -> Int { Int(data.loadUnaligned(start + index * 4, as: UInt32.self)) }
        let end = header(0), count = header(1), length = header(2), nameLength = Int(data[start + 12])
        position += 13
        if end == 0 {
            guard count == 0, length == 0, nameLength == 0 else { throw Problem(text: "End of list") }
            return nil
        }
        var record = Record(name: String(decoding: data[position..<position + nameLength], as: UTF8.self), values: [])
        position += nameLength
        let valuesEnd = position + length
        for _ in 0..<count { record.values.append(try value(in: data, at: &position)) }
        guard position == valuesEnd, end <= data.count else { throw Problem(text: "Values of \(record.name)") }
        if position < end {
            while let child = try self.record(in: data, at: &position) { record.children.append(child) }
        }
        guard position == end else { throw Problem(text: "End of \(record.name)") }
        return record
    }

    private static func value(in data: Data, at position: inout Int) throws -> Value {
        func next<T>(_ type: T.Type) -> T {
            defer { position += MemoryLayout<T>.size }
            return data.loadUnaligned(position, as: type)
        }
        func block() -> Data {
            let length = Int(next(UInt32.self))
            defer { position += length }
            return Data(data[position..<position + length])
        }
        func list<T>(_ type: T.Type, _ convert: (T) -> Double) throws -> Value {
            let count = Int(next(UInt32.self)), encoding = next(UInt32.self), bytes = block()
            guard encoding == 0, bytes.count == count * MemoryLayout<T>.size else { throw Problem(text: "List") }
            return .numbers((0..<count).map { convert(bytes.loadUnaligned($0 * MemoryLayout<T>.size, as: type)) })
        }
        switch Character(Unicode.Scalar(next(UInt8.self))) {
        case "C": return .integer(Int64(next(UInt8.self)))
        case "I": return .integer(Int64(next(Int32.self)))
        case "L": return .integer(next(Int64.self))
        case "D": return .number(next(Double.self))
        case "S": return .text(String(decoding: block(), as: UTF8.self))
        case "R": return .data(block())
        case "i": return try list(Int32.self, Double.init)
        case "l": return try list(Int64.self, Double.init)
        case "f": return try list(Float.self, Double.init)
        case "d": return try list(Double.self) { $0 }
        case let type: throw Problem(text: "Type \(type)")
        }
    }

    // MARK: Scene

    func property(_ name: String, of record: Record) -> [Double]? {
        record["Properties70"]?.children.first { $0.values[0].text == name }?.values.dropFirst(4).compactMap(\.number)
    }

    func name(of object: Record) -> String { object.values[1].text.components(separatedBy: "\0\u{1}")[0] }

    static func matrix(_ m: [Double]) -> simd_float4x4 {
        let m = m.map(Float.init)
        return simd_float4x4(SIMD4(m[0...3]), SIMD4(m[4...7]), SIMD4(m[8...11]), SIMD4(m[12...15]))
    }

    /// X turns first, then Y, then Z.
    static func rotation(degrees: SIMD3<Float>) -> simd_quatf {
        let radians = degrees * .pi / 180
        return simd_quatf(angle: radians.z, axis: .forward) * simd_quatf(angle: radians.y, axis: .up) * simd_quatf(angle: radians.x, axis: .right)
    }

    var clips: [String] { objects.filter { $0.name == "AnimationStack" }.map(name) }

    var parents: [String: String] {
        let models = objects.filter { $0.name == "Model" && $0.values[2].text != "LimbNode" }
        let names = Dictionary(uniqueKeysWithValues: models.map { ($0.values[0].integer, name(of: $0)) })
        return Dictionary(uniqueKeysWithValues: connections.compactMap { link in names[link.child].flatMap { child in names[link.parent].map { (child, $0) } } })
    }

    private func children(of id: Int64, _ record: String) -> [Record] {
        let ids = Set(connections.filter { $0.parent == id }.map(\.child))
        return objects.filter { $0.name == record && ids.contains($0.values[0].integer) }
    }

    func animated(_ property: String, of model: Int64, clip: String?, seconds: Double) -> SIMD3<Float>? {
        guard let stack = objects.first(where: { $0.name == "AnimationStack" && name(of: $0) == clip }),
              let layer = children(of: stack.values[0].integer, "AnimationLayer").first else { return nil }
        let onModel = Set(connections.filter { $0.parent == model && $0.property == property }.map(\.child))
        guard let node = children(of: layer.values[0].integer, "AnimationCurveNode").first(where: { onModel.contains($0.values[0].integer) }) else { return nil }
        let time = seconds * 46_186_158_000
        let values = ["d|X", "d|Y", "d|Z"].map { axis -> Float in
            let id = connections.first { $0.parent == node.values[0].integer && $0.property == axis }!.child
            let curve = objects.first { $0.values[0].integer == id }!
            let times = curve["KeyTime"]!.values[0].numbers, values = curve["KeyValueFloat"]!.values[0].numbers
            guard let next = times.firstIndex(where: { $0 > time }) else { return Float(values.last!) }
            guard next > 0 else { return Float(values[0]) }
            let t = (time - times[next - 1]) / (times[next] - times[next - 1])
            return Float(values[next - 1] + (values[next] - values[next - 1]) * t)
        }
        return SIMD3(values)
    }

    func modelMatrices(clip: String?, seconds: Double) -> [Int64: simd_float4x4] {
        let models = objects.filter { $0.name == "Model" }, ids = Set(models.map { $0.values[0].integer })
        var own: [Int64: simd_float4x4] = [:], parents: [Int64: Int64] = [:]
        for model in models {
            let id = model.values[0].integer
            func value(_ name: String) -> SIMD3<Float> {
                animated(name, of: id, clip: clip, seconds: seconds) ?? SIMD3(property(name, of: model)!.map(Float.init))
            }
            own[id] = simd_float4x4(
                translation: value("Lcl Translation"), rotation: Self.rotation(degrees: value("Lcl Rotation")), scale: value("Lcl Scaling"))
            parents[id] = connections.first { $0.child == id && ids.contains($0.parent) && $0.property == nil }?.parent
        }
        func place(_ id: Int64) -> simd_float4x4 { parents[id].map { place($0) * own[id]! } ?? own[id]! }
        return Dictionary(uniqueKeysWithValues: ids.map { ($0, place($0)) })
    }

    func corners(clip: String?, seconds: Double) throws -> [String: [Corner]] {
        let places = modelMatrices(clip: clip, seconds: seconds)
        var result: [String: [Corner]] = [:]
        for model in objects where model.name == "Model" && model.values[2].text == "Mesh" {
            let id = model.values[0].integer
            guard let geometry = children(of: id, "Geometry").first else { throw Problem(text: "Geometry") }
            let points = geometry["Vertices"]!.values[0].numbers.map(Float.init)
            var positions = stride(from: 0, to: points.count, by: 3).map { SIMD3(points[$0], points[$0 + 1], points[$0 + 2]) }
            if let skin = children(of: geometry.values[0].integer, "Deformer").first {
                var sums = Array(repeating: SIMD3<Float>.zero, count: positions.count), totals = Array(repeating: 0.0, count: positions.count)
                for cluster in children(of: skin.values[0].integer, "Deformer") {
                    let bone = children(of: cluster.values[0].integer, "Model")[0].values[0].integer
                    let matrix = places[bone]! * Self.matrix(cluster["Transform"]!.values[0].numbers)
                    for (vertex, weight) in zip(cluster["Indexes"]!.values[0].numbers, cluster["Weights"]!.values[0].numbers) {
                        sums[Int(vertex)] += matrix.transform(point: positions[Int(vertex)]) * Float(weight)
                        totals[Int(vertex)] += weight
                    }
                }
                guard totals.allSatisfy({ abs($0 - 1) < 1e-5 }) else { throw Problem(text: "Weights") }
                positions = sums
            } else {
                positions = positions.map { places[id]!.transform(point: $0) }
            }
            let normals = geometry["LayerElementNormal"]!["Normals"]!.values[0].numbers.map(Float.init)
            let uvs = geometry["LayerElementUV"].map { $0["UV"]!.values[0].numbers.map(Float.init) } ?? [0, 0]
            let uvIndices = geometry["LayerElementUV"].map { $0["UVIndex"]!.values[0].numbers.map(Int.init) } ?? Array(repeating: 0, count: normals.count / 3)
            result[name(of: model)] = geometry["PolygonVertexIndex"]!.values[0].numbers.enumerated().map { corner, index in
                let vertex = index < 0 ? ~Int(index) : Int(index), uv = uvIndices[corner] * 2
                return Corner(
                    position: positions[vertex], normal: SIMD3(normals[corner * 3], normals[corner * 3 + 1], normals[corner * 3 + 2]),
                    uv: SIMD2(uvs[uv], 1 - uvs[uv + 1]))
            }
        }
        return result
    }
}

private extension Data {
    /// Reads a little endian value from any offset, counted from the first byte.
    func loadUnaligned<T>(_ offset: Int, as type: T.Type) -> T { withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) } }
}

// MARK: Collisions

struct ColliderTests {
    private func bounds(_ corners: [Corner]?) -> [Float] {
        guard let points = corners?.map(\.position), let first = points.first else { return [] }
        let low = points.reduce(first, simd_min), high = points.reduce(first, simd_max)
        return [low.x, low.y, low.z, high.x, high.y, high.z].map { ($0 * 100).rounded() / 100 }
    }

    private func bounds(_ mesh: Mesh, times scale: Float = 1, plus offset: SIMD3<Float> = .zero) -> [Float] {
        let low = mesh.bounds!.min * scale + offset, high = mesh.bounds!.max * scale + offset
        return [low.x, low.y, low.z, high.x, high.y, high.z].map { ($0 * 100).rounded() / 100 }
    }

    private func collision(of object: SceneObject) -> Mesh { object.layers.first(where: \.isCollision)!.mesh }

    /// Every engine goes by its own names, and people do not have to know any of them.
    @Test(arguments: Format.allCases) fileprivate func namesTellEnginesWhatToDo(format: Format) throws {
        var project = Sample.still(), options = ExportOptions()
        #expect(project.addCollision(.box, to: project.activeObjectID) != nil)
        options.scale = 2
        #expect(try Set(format.read(project, options: options).corners(clip: nil, seconds: 0).keys) == ["Tower"])
        for (naming, name) in [(CollisionNaming.godot, "Collision-convcolonly"), (.unreal, "UCX_Tower_01"), (.plain, "Collision")] {
            options.collisions = naming
            let file = try format.read(project, options: options), corners = try file.corners(clip: nil, seconds: 0)
            #expect(Set(corners.keys) == ["Tower", name])
            #expect(bounds(corners[name]) == bounds(collision(of: project.objects[0]), times: 2 * file.unitsPerMetre))
        }
        // Hidden ones stay at home.
        project.layers[0].isVisible = false
        #expect(try Set(format.read(project, options: options).corners(clip: nil, seconds: 0).keys) == ["Tower"])
    }

    /// Every floor, wall and ramp of a level arrives as a shape that all engines can work with.
    @MainActor @Test(arguments: Format.allCases) fileprivate func levelsBringTheirShapes(format: Format) throws {
        let project = LevelPictures.village(), shapes = collision(of: project.objects[0]).pieces.count
        var options = ExportOptions()
        options.collisions = .godot
        let names = try format.read(project, options: options).corners(clip: nil, seconds: 0).keys
        #expect(names.count { $0.hasSuffix("-convcolonly") } == shapes && !names.contains { $0.hasSuffix("-colonly") })
        #expect(shapes < 30)
    }

    @Test(arguments: Format.allCases) fileprivate func shapesBecomeConvexOnes(format: Format) throws {
        var project = Sample.still(), options = ExportOptions(), mesh = Mesh()
        // Two boxes that touch, one tile, and a corner with a dent.
        func box(_ corner: SIMD3<Float>, _ count: SIMD3<Int>) -> Mesh {
            var mesh = Mesh()
            mesh.addBlocks(at: corner, count: count, size: 1, uv: { _, _ in Sample.tile(0, 0) }, sheet: project.sheets[0].id)
            return mesh
        }
        mesh.append(box(.zero, .one).withoutSeams())
        mesh.append(box(.right, SIMD3(3, 1, 1)).withoutSeams())
        var angle = box(SIMD3(0, 5, 0), SIMD3(4, 1, 4))
        angle.addBlocks(at: SIMD3(0, 6, 0), count: SIMD3(1, 4, 4), size: 1, uv: { _, _ in Sample.tile(0, 0) }, sheet: project.sheets[0].id)
        mesh.append(angle.withoutSeams())
        let id = project.addCollision(nil, to: project.activeObjectID)!
        project.layers[project.layerIndex(id)!].name = "Walls"
        project.layers[project.layerIndex(id)!].mesh = mesh

        func names(_ naming: CollisionNaming) throws -> [String] {
            options.collisions = naming
            return try format.read(project, options: options).corners(clip: nil, seconds: 0).keys.filter { $0 != "Tower" }.sorted()
        }
        #expect(try names(.godot) == ["Walls 2-convcolonly", "Walls 3-colonly", "Walls-convcolonly"])
        #expect(try names(.plain) == ["Walls Collision"])
        // Nothing with a dent is allowed there, so the corner is two shapes.
        #expect(try names(.unreal) == ["UCX_Tower_01", "UCX_Tower_02", "UCX_Tower_03", "UCX_Tower_04"])
        let corners = try format.read(project, options: options).corners(clip: nil, seconds: 0)
        #expect(!corners.filter { $0.key.hasPrefix("UCX") }.values.contains { bounds($0) == bounds(angle, times: format == .fbx ? 100 : 1) })
    }

    @Test(arguments: Format.allCases) fileprivate func everyObjectOfASceneHasItsOwn(format: Format) throws {
        var project = Sample.still(), options = ExportOptions()
        let first = project.activeObjectID
        var wall = SceneObject.empty(named: "Wall")
        wall.origin = SIMD3(6, 0, 2)
        wall.layers[0].mesh.addBlock(at: SIMD3(6, 0, 2), size: 2, uv: { _ in Sample.tile(0, 0) }, sheet: project.sheets[0].id)
        project.add(wall)
        #expect(project.addCollision(.box, to: first) != nil && project.addCollision(.box, to: wall.id) != nil)
        // Something that nobody sees, but everybody bumps into.
        var border = SceneObject.empty(named: "Border")
        border.layers[0].mesh.addBlock(at: SIMD3(-9, 0, -9), size: 4, uv: { _ in Sample.tile(0, 0) }, sheet: project.sheets[0].id)
        border.layers[0].collision = Collision(hue: .pink)
        border.layers[0].name = "Edge"
        project.add(border)

        options.collisions = .godot
        let file = try format.read(project, options: options), corners = try file.corners(clip: nil, seconds: 0), unit = file.unitsPerMetre
        #expect(Set(corners.keys).count == 5)
        #expect(bounds(corners["Collision-convcolonly"]) == bounds(collision(of: project.objects.first { $0.id == first }!), times: unit))
        #expect(bounds(corners["Collision 2-convcolonly"]) == bounds(collision(of: project.objects.first { $0.id == wall.id }!), times: unit))
        #expect(bounds(corners["Edge-convcolonly"]) == bounds(border.layers[0].mesh, times: unit))
        #expect(file.parents["Collision 2-convcolonly"] == "Wall" && file.parents["Edge-convcolonly"] == "Border")
        // On its own it is worth a file as well, but only with collisions.
        let alone = project.isolating(border.id)
        #expect(try Set(format.read(alone, options: options).corners(clip: nil, seconds: 0).keys) == ["Edge-convcolonly"])
        #expect(throws: ExportError.self) { try format.read(alone) }
    }

    @Test(arguments: Format.allCases) fileprivate func hitBoxesMoveWithTheirBones(format: Format) throws {
        var project = Sample.rigged(), options = ExportOptions()
        let bones = project.skeleton.bones, sheet = project.sheets[0].id
        let id = project.addCollision(nil, to: project.activeObjectID)!, index = project.layerIndex(id)!
        project.layers[index].ignoresBones = nil
        for (bone, height) in [(bones[0], Float(0.5)), (bones[1], 2)] {
            var mesh = Mesh()
            mesh.addBlock(at: SIMD3(0, height, 0), size: 1, uv: { _ in Sample.tile(0, 0) }, sheet: sheet)
            mesh.updateFaces { $1.bone = Int32(bone.id) }
            project.layers[index].mesh.append(mesh)
        }
        options.collisions = .godot
        let file = try format.read(project, options: options), corners = try file.corners(clip: nil, seconds: 0), unit = file.unitsPerMetre
        let boxes = ["Collision-convcolonly", "Collision 2-convcolonly"]
        #expect(boxes.map { bounds(corners[$0]) }.sorted { $0[1] < $1[1] } == [Float(0.5), 2].map { [0, $0 * unit, 0, unit, ($0 + 1) * unit, unit] })
        // In motion they are somewhere else.
        let clip = try #require(file.clips.first), moved = try file.corners(clip: clip, seconds: 0.4)
        #expect(boxes.contains { bounds(moved[$0]) != bounds(corners[$0]) })
        // Characters get their bodies inside of that engine.
        options.collisions = .unreal
        #expect(try !format.read(project, options: options).corners(clip: nil, seconds: 0).keys.contains { $0.hasPrefix("UCX") })
    }

    @Test func enginesWithoutARuleSeeThroughThem() throws {
        var project = Sample.still(), options = ExportOptions()
        #expect(project.addCollision(.simple, to: project.activeObjectID) != nil)
        options.collisions = .plain
        let file = try GLBReader(GLBExporter.data(for: project, name: "Test", options: options))
        try file.validate()
        let node = try #require(file.list("nodes").first { $0["name"] as? String == "Collision" })
        #expect(node.object("extras")["collision"] as? String == "convex")
        let material = file.list("materials")[file.list("meshes")[node.int("mesh")!].list("primitives")[0].int("material")!]
        #expect(material["alphaMode"] as? String == "BLEND" && material.object("pbrMetallicRoughness").numbers("baseColorFactor")?[3] == 0.25)
        let model = try FBXReader(FBXExporter.data(for: project, name: "Test", options: options))
        #expect(model.objects.contains { $0.name == "Material" && $0.values[1].text.hasPrefix("Collision Green") })
        // Others take the mesh away, so it needs no look.
        options.collisions = .godot
        #expect(try GLBReader(GLBExporter.data(for: project, name: "Test", options: options)).list("materials").count == file.list("materials").count - 1)
    }

    @Test func anyScaleCanBeTyped() {
        #expect(["2", "0.01", "0,5", " 1.25 ", "100000", "0.00000001"].map(ExportScale.read) == [2, 0.01, 0.5, 1.25, 10_000, 0.0001])
        #expect(["", "0", "-1", "a", "1..2", "nan", "inf"].allSatisfy { ExportScale.read($0) == nil })
        // The buttons go from quarter to quarter, wherever they start.
        #expect([1, 0.25, 0.1, 1.3, 0.01].map(ExportScale.larger) == [1.25, 0.5, 0.25, 1.5, 0.25])
        #expect([1, 0.5, 0.25, 0.1, 1.3].map(ExportScale.smaller) == [0.75, 0.25, 0.125, 0.05, 1.25])
    }

    @MainActor @Test func everyAppGetsThemUnlessSomebodySaysOtherwise() throws {
        let export = Editor(document: ProjectDocument(project: Look.cube())).export!, before = export.destination
        defer { export.destination = before }
        for destination in ModelDestination.allCases {
            export.destination = destination
            let kept = export.model
            defer { export.model = kept }
            export.model = destination.settings
            #expect(export.includesCollisions, "\(destination)")
            export.includesCollisions = false
            #expect(!export.includesCollisions && export.model.includesCollisions == false)
            export.includesCollisions = true
            #expect(export.includesCollisions && export.model == destination.settings)
        }
        // Settings from before there were collisions still open.
        let old = Data(#"{"format":"glb","includesRig":true,"includesAnimations":false,"isDoubleSided":true,"isUnlit":false,"scale":2}"#.utf8)
        let settings = try JSONDecoder().decode(ModelSettings.self, from: old)
        #expect(settings.includesCollisions == nil && settings.scale == 2 && !settings.includesAnimations)
        // They are from before there were clean edges as well, which are on unless somebody turns them off.
        #expect(settings.options.hasCleanEdges)
        var whole = settings
        whole.hasCleanEdges = false
        #expect(!whole.options.hasCleanEdges)
    }
}
