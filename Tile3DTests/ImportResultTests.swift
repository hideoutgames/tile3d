import Foundation
import simd
import Testing
@testable import Tile3D

/// What becomes of a model from another app.
struct ImportResultTests {
    // MARK: Kits

    /// More than a hundred small boxes, colored by a picture of 1024 pixels with a color per square.
    @Test func kitsBecomeFewLayersAndATidySheet() async throws {
        let project = try await Importing.read(KitSample.hut().glb, "Hut.glb")
        try Importing.expectUsable(project)
        // "Brick_12" and "Brick_13" belong together. Nodes without a name do as well.
        #expect(Set(project.layers.map(\.name)) == ["Floor", "Brick", "Layer", "Door"])
        #expect(project.layers.allSatisfy { $0.mesh.faces.allSatisfy { $0.count == 4 } } && project.layers.first { $0.name == "Door" }?.mesh.faces.count == 6)
        let sheet = project.sheets[0]
        #expect(project.sheets.count == 1 && sheet.name == "colormap" && sheet.width == 256 && sheet.height == 256 && sheet.tileSize == 16)
        // Every square is a tile now, and every tile of the model shows the color that it had.
        #expect(sheet.composite[9 * 16 + 5, 12 * 16 + 5] == ImportSample.squareColor(9, 12, 16, 16))
        let door = try #require(project.layers.first { $0.name == "Door" }).mesh
        #expect(door.faces.allSatisfy { sheet.tile(at: PixelPoint(x: $0.pixelArea.x, y: $0.pixelArea.y)) == PixelPoint(x: 9, y: 12) })
        #expect(project.palette.contains(ImportSample.squareColor(9, 12, 16, 16)) && project.palette.count == 9)
        // Mirrored parts show their outside as well.
        let bricks = try #require(project.layers.first { $0.name == "Brick" }).mesh
        #expect(bricks.faces.indices.reduce(Float.zero) { $0 + dot(bricks.normal(of: $1), bricks.center(of: $1)) * bricks.area(of: $1) } > 0)
        for piece in bricks.pieces.prefix(100) {
            let middle = piece.reduce(.zero) { $0 + bricks.center(of: $1) } / Float(piece.count)
            #expect(piece.allSatisfy { dot(bricks.normal(of: $0), bricks.center(of: $0) - middle) > 0 })
        }
        // The next model of the kit brings the same sheet, so both share it in a scene.
        var scene = Project.starter()
        _ = scene.adopt(project.sheets)
        #expect(scene.sheet(like: try await Importing.read(KitSample.hut().glb, "Other.glb").sheets[0]) != nil)
    }

    @Test func partsThatHangFromAGroupStayTogether() async throws {
        var file = GLTFSample()
        let material = file.material("Paint", color: [0.2, 0.4, 0.1, 1]), mesh = file.mesh("", [file.primitive(ImportSample.box(.zero, .one), material: material)])
        func group(_ name: String, _ count: Int, _ place: Int) -> Int {
            let parts = (0..<count).map { file.node(["name": "\(["Plank", "Nail", "Beam"][$0 % 3]) \($0)", "mesh": mesh, "translation": [$0 * 2, place * 3, 0]]) }
            return file.node(["name": name, "children": parts])
        }
        let root = file.node(["name": "Scene", "children": [group("House", 40, 0), group("Fence", 30, 1), group("Tree", 1, 2)]])
        file.json["scenes"] = [["nodes": [root]]]
        let project = try await Importing.read(file.glb, "Village.glb")
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["House", "Fence", "Plank 0"] && project.layers.map(\.mesh.faces.count) == [240, 180, 6])
    }

    /// Games switch to simpler versions far away, and bump into simple boxes.
    @Test func onlyTheFinestVersionCounts() async throws {
        var file = GLTFSample()
        let mesh = file.mesh("", [file.primitive(ImportSample.box(.zero, .one))])
        let nodes = ["Tree_LOD0", "Tree_LOD1", "Tree_LOD2", "UCX_Tree"].map { file.node(["name": $0, "mesh": mesh]) }
        file.json["scenes"] = [["nodes": nodes]]
        let project = try await Importing.read(file.glb, "Tree.glb")
        #expect(project.layers.map(\.name) == ["Collision", "Tree"] && project.layers.map(\.isCollision) == [true, false])
    }

    /// A figure without bones, whose boxes hang from each other.
    @Test func partsThatMoveBecomeLayersThatMove() async throws {
        let project = try await Importing.read(KitSample.figure().text, "Figure.gltf"), clip = try #require(project.clips.first)
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["leg-left", "leg-right", "torso", "arm-left", "arm-right", "head"] && !project.hasRig)
        let torso = try #require(project.layers.first { $0.name == "torso" }), arm = try #require(project.layers.first { $0.name == "arm-left" })
        #expect(arm.parent == torso.id && simd_distance(arm.pivotPoint, SIMD3(0.25, 1.2, 0)) < 1e-5 && project.layers[0].parent == nil)
        #expect(clip.name == "walk" && clip.frameCount == 12 && clip.framesPerSecond == 12 && clip.loops)
        // Four keys were set by hand, and the last one is the first one again.
        #expect(clip.track(.layer(arm.id))?.keys.map(\.frame) == [0, 3, 9] && clip.track(.layer(arm.id))?.keys.allSatisfy { $0.easing == .linear } == true)
        let quarter = project.layerMatrices { clip.pose(of: .layer($0), at: 3) }, hand = SIMD3<Float>(0.35, 0.65, 0)
        let expected = SIMD3<Float>(0.35, 1.25, 0) + simd_quatf(angle: -40 * .pi / 180, axis: .right).act(SIMD3(0, -0.55, 0)) - SIMD3(0, 0, 0) - SIMD3(0, 0, 0)
        #expect(simd_distance(try #require(quarter[arm.id]).transform(point: hand), expected + SIMD3(0, 0, 0)) < 0.06)
    }

    // MARK: Bones

    @Test(arguments: [false, true]) func peopleFromAnywhereCanBePosed(isPosed: Bool) async throws {
        let project = try await Importing.read(KitSample.person(isPosed: isPosed).glb, "Person.glb"), clip = try #require(project.clips.first), skeleton = project.skeleton
        try Importing.expectUsable(project)
        let bounds = project.objects[0].bounds!
        // Upright, as large as in the file, and with arms stretched out even when the file begins in another pose.
        #expect(simd_distance(bounds.min, SIMD3(-0.8, 0, -0.13)) < 1e-3 && simd_distance(bounds.max, SIMD3(0.8, 1.8, 0.18)) < 1e-3)
        #expect(skeleton.bones.count == 13 && skeleton.weightStyle == .rigid && skeleton.bones[0].name == "Hips")
        let head = try #require(skeleton.bones.first { $0.name == "Head" }), arm = try #require(skeleton.bones.first { $0.name == "LeftForeArm" })
        #expect(simd_distance(head.head, SIMD3(0, 1.5, 0)) < 1e-3 && simd_distance(head.tail, SIMD3(0, 1.8, 0)) < 1e-3)
        #expect(simd_distance(arm.head, SIMD3(0.45, 1.43, 0)) < 1e-3 && simd_distance(arm.tail, SIMD3(0.8, 1.43, 0)) < 1e-3)

        #expect(clip.name == "Walking" && clip.framesPerSecond == 30 && clip.frameCount == 30 && clip.loops)
        #expect(clip.tracks.count == 6 && clip.tracks.allSatisfy { $0.keys.count < 10 })
        let leg = try #require(skeleton.bones.first { $0.name == "LeftUpLeg" }), other = try #require(skeleton.bones.first { $0.name == "LeftArm" })
        for frame in 0...30 {
            let swing = sin(Float(frame) / 30 * 2 * .pi), pose = clip.pose(of: .bone(leg.id), at: Double(frame)), raised = clip.pose(of: .bone(other.id), at: Double(frame))
            #expect((pose.rotation.inverse * simd_quatf(angle: -swing * 0.6, axis: .right)).turnVector.length < 0.05, "\(frame)")
            let wanted = simd_quatf(angle: -1.3, axis: .forward) * simd_quatf(angle: swing * 0.5, axis: .up)
            #expect((raised.rotation.inverse * wanted).turnVector.length < 0.05 && simd_length(raised.translation) < 0.02, "\(frame)")
        }
        // Ready made motion finds its way around, and so does posing both sides at once.
        #expect(skeleton.withRoles.kind == .person && skeleton.withRoles.bones.first { $0.name == "LeftLeg" }?.role == .shin)
        #expect(Motion.walk.clip(named: "Walk", skeleton: skeleton, meshes: project.layers.map(\.mesh))?.tracks.count ?? 0 > 8)
        #expect(skeleton.counterpart(of: leg.id) == skeleton.bones.first { $0.name == "RightUpLeg" }?.id)
    }

    /// Services for animations call all of them the same, and only the file has a name that tells something.
    @Test func motionsHaveNamesThatTellSomething() async throws {
        func name(_ name: String, _ file: String) async throws -> String? {
            var person = KitSample.person()
            var motions = person.json["animations"] as! [GLTFSample.JSON]
            motions[0]["name"] = name
            person.json["animations"] = motions
            return try await Importing.read(person.glb, file).clips.first?.name
        }
        for (own, file, expected) in [("mixamo.com", "Slow Dance.glb", "Slow Dance"), ("Take 001", "Dance.glb", "Dance"), ("Rig|Sit", "Dance.glb", "Sit")] {
            #expect(try await name(own, file) == expected)
        }
    }

    @Test func softBodiesBendSoftly() async throws {
        let project = try await Importing.read(KitSample.arm().glb, "Arm.glb"), clip = try #require(project.clips.first)
        try Importing.expectUsable(project)
        // The root moves nothing, and neither does the helper of the elbow.
        #expect(project.skeleton.bones.map(\.name) == ["upperarm", "lowerarm", "hand"] && project.skeleton.weightStyle == .smooth)
        #expect(project.layers[0].mesh.faces.allSatisfy { $0.bone < 0 && $0.count == 4 } && project.layers[0].mesh.vertices.contains { $0.weights.x < 0.9 })
        #expect(project.keepsWeights && !project.isMissingWeights)
        for frame in stride(from: 0, through: 30, by: 3) {
            let time = Float(frame) / 30, pose = clip.pose(of: .bone(project.skeleton.bones[1].id), at: Double(frame))
            // Its own x axis is the negative z axis of the scene.
            #expect((pose.rotation.inverse * simd_quatf(angle: -0.9 + 0.9 * cos(time * 2 * .pi), axis: .forward)).turnVector.length < 0.05, "\(frame)")
        }
    }

    @Test func sidesAreFoundInManyNames() {
        let pairs = ["Arm.L": "Arm.R", "hand_l": "hand_r", "mixamorig:LeftArm": "mixamorig:RightArm", "arm-left": "arm-right", "J_Bip_L_Foot": "J_Bip_R_Foot", "Bip001 L Thigh": "Bip001 R Thigh"]
        for (left, right) in pairs { #expect(BoneSide.swapped(left) == right && BoneSide.swapped(right) == left, "\(left)") }
        #expect(BoneSide.swapped("Spine") == nil && BoneSide.swapped("Collar") == nil)
    }

    // MARK: Pictures

    /// Sheets never repeat, so tiles are cut where the picture ends. The surface still shows the same everywhere.
    @Test func repeatingPicturesAreCutIntoTiles() async throws {
        let project = try await Importing.read(KitSample.wall().glb, "Wall.glb"), mesh = project.layers[0].mesh, picture = ImportSample.crate()
        try Importing.expectUsable(project)
        #expect(project.sheets[0].tileSize == 16 && project.pixelsPerUnit == 16)
        let low = mesh.bounds!.min
        var wall = 0
        for index in mesh.faces.indices {
            for share in [SIMD2<Float>(0.13, 0.17), SIMD2(0.41, 0.32), SIMD2(0.77, 0.08)] {
                let (place, color) = Importing.color(project, mesh, index, share), p = place - low, normal = mesh.normal(of: index)
                // Where that place is on the picture, by the numbers in the file.
                let uv = normal.z > 0.9 ? SIMD2(p.x, 3 - p.y) : normal.y > 0.9 ? SIMD2(p.x - 1.5, p.z) : nil
                guard let uv else { continue }
                wall += 1
                #expect(color == picture.pixel(at: uv), "\(p)")
            }
        }
        #expect(wall > 60 && mesh.faces.filter { $0.uvBounds.max.x - $0.uvBounds.min.x > 15.9 && $0.uvBounds.max.y - $0.uvBounds.min.y > 15.9 }.count >= 21)
    }

    @Test func picturesCanBeMirroredOrStayAtTheirEdge() async throws {
        for (wrap, across) in [(33648, [0, 1, 0]), (33071, [0, 2, 2])] {
            var file = GLTFSample()
            let left = RGBA(r: 200, g: 0, b: 0, a: 255), right = RGBA(r: 0, g: 0, b: 200, a: 255), texture = file.picture(ImportSample.picture(16, 16) { x, _ in x < 8 ? left : right }, isSharp: true)
            file.json["samplers"] = [["magFilter": 9728, "wrapS": wrap, "wrapT": wrap]]
            let material = file.material("Stripe", texture: texture)
            let quad: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 1, 0), SIMD3(0, 1, 0)], uv: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(3, 1), SIMD2(3, 0), SIMD2(0, 0)]
            file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [file.primitive([quad], uv: [uv], material: material)])])]]]
            let project = try await Importing.read(file.glb, "Stripe.glb"), mesh = project.layers[0].mesh, low = mesh.bounds!.min.x
            #expect(!mesh.faces.isEmpty)
            for index in mesh.faces.indices {
                for share in [Float(0.05), 0.95] {
                    let (place, color) = Importing.color(project, mesh, index, SIMD2(share, 0.03)), x = place.x - low, part = x - x.rounded(.down)
                    let expected = [part < 0.5 ? left : right, part < 0.5 ? right : left, right][across[Int(x)]]
                    #expect(color == expected, "\(wrap) at \(x)")
                }
            }
        }
    }

    /// The same picture ten thousand times would be ten thousand tiles, and a million times would be too many.
    @Test func endlessRepeatsHaveALimit() async throws {
        var file = GLTFSample()
        let material = file.material("Grass", texture: file.picture(ImportSample.crate(), isSharp: true)), size: Float = 90
        let quad: [SIMD3<Float>] = [SIMD3(0, 0, size), SIMD3(size, 0, size), SIMD3(size, 0, 0), .zero]
        file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [file.primitive([quad], uv: [ImportSample.square.map { $0 * 4000 }], material: material)])])]]]
        let project = try await Importing.read(file.glb, "Field.glb")
        try Importing.expectUsable(project)
        #expect((1000...20_000).contains(project.layers[0].mesh.faces.count))
    }

    @Test func tintsAndTransparencySurvive() async throws {
        let holes = ImportSample.picture(16, 16) { x, y in RGBA(r: 100, g: 200, b: 100, a: x < 8 ? 255 : y < 8 ? 100 : 0) }
        // Most engines work with light, where half as much is not half as bright.
        func project(_ more: GLTFSample.JSON) async throws -> Project { try await Importing.read(ImportSample.glbCrate(picture: holes, more).glb, "Crate.glb") }
        let solid = try await project([:]).sheets[0].composite, cut = try await project(["alphaMode": "MASK"]).sheets[0].composite, clear = try await project(["alphaMode": "BLEND"]).sheets[0].composite
        #expect(Set(solid.pixels.map(\.a)) == [255] && Set(cut.pixels.map(\.a)) == [0, 255] && cut[12, 3].a == 0 && clear.pixels == holes.pixels)
        let tinted = try await project(["pbrMetallicRoughness": ["baseColorFactor": [0.2140411, 1, 1, 0.5], "baseColorTexture": ["index": 0]], "alphaMode": "BLEND"])
        #expect(tinted.layers[0].mesh.faces.allSatisfy { abs(Int($0.tint(at: 2).r) - 127) < 2 && $0.tint(at: 2).g == 255 } && (127...128).contains(tinted.sheets[0].composite[2, 2].a))
    }

    @Test func cornerColorsBecomeTilesOrTints() async throws {
        var file = GLTFSample()
        let quads: [[SIMD3<Float>]] = (0..<3).map { x in [SIMD3(Float(x), 0, 0), SIMD3(Float(x) + 1, 0, 0), SIMD3(Float(x) + 1, 1, 0), SIMD3(Float(x), 1, 0)] }
        let red = SIMD4<Float>(1, 0, 0, 1), blue = SIMD4<Float>(0, 0, 1, 1), colors = Array(repeating: red, count: 4) + Array(repeating: blue, count: 4) + [red, blue, blue, red]
        file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [file.primitive(quads, ["COLOR_0": file.wide(colors)])])])]]]
        let project = try await Importing.read(file.glb, "Flag.glb"), mesh = project.layers[0].mesh
        try Importing.expectUsable(project)
        let shown = mesh.faces.indices.map { Importing.color(project, mesh, $0, SIMD2(0.3, 0.3)).color }
        #expect(shown.contains(RGBA(r: 255, g: 0, b: 0, a: 255)) && shown.contains(RGBA(r: 0, g: 0, b: 255, a: 255)))
        // Only the tile with two colors needs tints.
        #expect(mesh.faces.count { $0.isTinted } == 1)
    }

    @Test func whatShinesGoesOnShining() async throws {
        // A lamp of one color next to something that does not shine
        var file = GLTFSample()
        let lamp = file.material("Lamp", color: [0, 0, 0, 1], ["emissiveFactor": [1, 0.5, 0]]), post = file.material("Post", color: [0.1, 0.1, 0.1, 1])
        file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [
            file.primitive(ImportSample.box(.zero, .one), material: post), file.primitive(ImportSample.box(SIMD3(0, 1, 0), SIMD3(1, 2, 1)), material: lamp)
        ])])]]]
        let project = try await Importing.read(file.glb, "Lamp.glb"), sheet = project.sheets[0], glow = try #require(sheet.glow).image, mesh = project.layers[0].mesh
        for (index, face) in mesh.faces.enumerated() {
            let isLamp = mesh.center(of: index).y > 1, pixel = PixelPoint(x: face.pixelArea.x + 1, y: face.pixelArea.y + 1)
            #expect((glow[pixel.x, pixel.y].a > 200) == isLamp)
            if isLamp { #expect(sheet.composite[pixel.x, pixel.y] == RGBA(r: 255, g: 188, b: 0, a: 255)) }
        }
        // Windows in a picture, with a second picture for their light
        let light = ImportSample.picture(16, 16) { x, y in x > 11 && y > 11 ? RGBA(r: 255, g: 220, b: 100, a: 255) : .black }
        var house = ImportSample.glbCrate()
        let second = house.picture(light)
        var materials = house.json["materials"] as! [GLTFSample.JSON]
        materials[0]["emissiveTexture"] = ["index": second]
        materials[0]["emissiveFactor"] = [1, 1, 1]
        house.json["materials"] = materials
        let windows = try await Importing.read(house.glb, "House.glb").sheets[0]
        #expect(windows.glow?.image[14, 14].a == 255 && windows.glow?.image[3, 3].a == 0 && windows.composite[14, 14] == RGBA(r: 255, g: 220, b: 100, a: 255) && windows.composite[3, 3].r == 240)
        // The same picture for both only wants to be seen without shading.
        materials[0]["emissiveTexture"] = ["index": 0]
        house.json["materials"] = materials
        #expect(try await Importing.read(house.glb, "House.glb").sheets[0].glow == nil)
        #expect(try await Importing.read(ImportSample.glbCrate().glb, "Crate.glb").sheets[0].glow == nil)
    }

    // MARK: Size

    @Test func pixelArtKeepsTheSizeOfItsPixels() async throws {
        func crate(_ size: Float, _ picture: PixelImage, isSharp: Bool = true) async throws -> (length: Float, pixels: Int, sheet: Sheet) {
            let project = try await Importing.read(ImportSample.glbCrate(size: size, picture: picture, isSharp: isSharp).glb, "Crate.glb"), bounds = project.objects[0].bounds!
            try Importing.expectUsable(project)
            return (bounds.max.y - bounds.min.y, project.pixelsPerUnit, project.sheets[0])
        }
        #expect(try await crate(1, ImportSample.crate(32)).pixels == 32)
        #expect(try await crate(2, ImportSample.crate(32)).pixels == 16)
        // One unit for every pixel is how some tools count, and centimeters are another way.
        #expect(try await crate(16, ImportSample.crate(16)).length == 1)
        #expect(abs(try await crate(0.01, ImportSample.crate(16)).length - 1) < 1e-4)
        // The same picture, enlarged for the web
        let large = ImportSample.picture(128, 128) { x, y in ImportSample.crate()[x / 8, y / 8] }, shrunk = try await crate(1, large, isSharp: false)
        #expect(shrunk.sheet.width == 16 && shrunk.pixels == 16 && shrunk.sheet.composite.pixels == ImportSample.crate().pixels)
        // A photo has hundreds of pixels per unit, which says nothing about the size of the model.
        let photo = try await crate(1, ImportSample.photo(512), isSharp: false)
        #expect(photo.length == 1 && photo.pixels == 16 && photo.sheet.width == 512 && photo.sheet.tileSize == 16)
        #expect(try await crate(1, ImportSample.photo(2500), isSharp: false).sheet.width == 2048)
    }

    @Test func modelsStandInTheMiddleInASensibleSize() async throws {
        func bounds(_ low: SIMD3<Float>, _ high: SIMD3<Float>) async throws -> (min: SIMD3<Float>, max: SIMD3<Float>) {
            var file = GLTFSample()
            file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [file.primitive(ImportSample.box(low, high))])])]]]
            let project = try await Importing.read(file.glb, "Box.glb")
            try Importing.expectUsable(project)
            return project.objects[0].bounds!
        }
        func isClose(_ a: (min: SIMD3<Float>, max: SIMD3<Float>), _ low: SIMD3<Float>, _ high: SIMD3<Float>) -> Bool { simd_distance(a.min, low) < 1e-3 && simd_distance(a.max, high) < 1e-3 }
        // Far away from the middle, below the floor
        #expect(isClose(try await bounds(SIMD3(20, -5, 7), SIMD3(20.7, -3, 7.5)), SIMD3(-0.35, 0, -0.25), SIMD3(0.35, 2, 0.25)))
        // What reaches out to one side on purpose stays the way it is.
        #expect(isClose(try await bounds(SIMD3(-0.3, 0, -0.2), SIMD3(0.5, 2, 0.2)), SIMD3(-0.3, 0, -0.2), SIMD3(0.5, 2, 0.2)))
        // Whole tiles fit into the grid.
        #expect(isClose(try await bounds(SIMD3(-1.5, 0, -0.5), SIMD3(1.5, 1, 0.5)), SIMD3(-1, 0, 0), SIMD3(2, 1, 1)))
        // Centimeters, millimeters, and somebody who counts in kilometers
        #expect(isClose(try await bounds(SIMD3(-40, 0, -30), SIMD3(40, 180, 30)), SIMD3(-0.4, 0, -0.3), SIMD3(0.4, 1.8, 0.3)))
        #expect(isClose(try await bounds(SIMD3(-400, 0, -300), SIMD3(400, 1800, 300)), SIMD3(-0.4, 0, -0.3), SIMD3(0.4, 1.8, 0.3)))
        #expect(isClose(try await bounds(SIMD3(-0.0004, 0, -0.0003), SIMD3(0.0004, 0.0018, 0.0003)), SIMD3(-0.4, 0, -0.3), SIMD3(0.4, 1.8, 0.3)))
    }

    // MARK: Speed

    /// A landscape with 20,000 triangles
    @Test func largeModelsOpenQuickly() async throws {
        var file = GLTFSample(), points: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], order: [Int] = []
        for row in 0...100 {
            for column in 0...100 {
                let x = Float(column) / 5 - 10, z = Float(row) / 5 - 10
                points.append(SIMD3(x, sin(x) * cos(z), z))
                uvs.append(SIMD2(Float(column), Float(row)) / 100)
                guard row < 100, column < 100 else { continue }
                let first = row * 101 + column
                order += [first, first + 101, first + 102, first, first + 102, first + 1]
            }
        }
        let index = file.indices(order), material = file.material("Grass", texture: file.picture(ImportSample.photo(1024)))
        file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("", [["attributes": ["POSITION": file.points(points), "TEXCOORD_0": file.uvs(uvs)], "indices": index, "material": material]])])]]]
        let data = file.glb, start = ContinuousClock.now, project = try await Importing.read(data, "Land.glb"), time = ContinuousClock.now - start
        #expect(project.layers[0].mesh.triangleCount == 20_000)
        #expect(time < .seconds(1), "\(time)")
    }
}

private extension SIMD3 where Scalar == Float {
    var length: Float { simd_length(self) }
}

private extension Mesh {
    func area(of face: Int) -> Float {
        let points = positions(of: face)
        return simd_length(points.count == 4 ? cross(points[2] - points[0], points[3] - points[1]) : cross(points[1] - points[0], points[2] - points[0])) / 2
    }
}
