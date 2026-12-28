import Foundation
import simd
import SwiftUI
import Testing
@testable import Tile3D

/// Pictures of what comes out of single sprites. They end up in the folder that TILE3D_PICTURES names.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct StudioPictures {
    static let background = RGBA(r: 226, g: 229, b: 236, a: 255)

    static func picture(_ project: Project, yaw: Float, pitch: Float = 0.22, side: Int = 420, space: Float = 1.02, edges: Float = 0) -> PixelImage {
        var camera = OrbitCamera(yaw: yaw, pitch: pitch)
        if let bounds = project.sceneBounds { camera.frame(bounds, space: space, closest: 0.2) }
        var frame = Look.frame(project, camera)
        frame.edgeOpacity = edges
        return Renderer.pictures?.picture(of: frame, width: side, height: side, background: background) ?? PixelImage(width: side, height: side)
    }

    /// A sprite as large as a picture of its body.
    static func flat(_ image: PixelImage, side: Int = 420) -> PixelImage {
        var result = PixelImage(width: side, height: side, fill: background)
        let scale = max(side * 8 / 10 / max(image.width, image.height), 1), large = image.scaled(width: image.width * scale, height: image.height * scale)
        result.stamp(large, x: (side - large.width) / 2, y: (side - large.height) / 2)
        return result
    }

    static func save(_ rows: [[PixelImage]], _ name: String) throws {
        let side = rows[0][0].width
        var all = PixelImage(width: side * (rows.map(\.count).max() ?? 1), height: side * rows.count, fill: background)
        for (y, row) in rows.enumerated() { for (x, image) in row.enumerated() { all.stamp(image, x: x * side, y: y * side) } }
        let folder = URL(filePath: ViewPicture.folder!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try all.pngData.write(to: folder.appending(path: "\(name).png"))
    }

    static func studio(_ sample: StudioSample) throws -> (sprite: StudioSprite, recipe: StudioRecipe, project: Project) {
        let sprite = try #require(StudioSprite(sample.image)), recipe = PartFinder.recipe(for: sprite).recipe
        return (sprite, recipe, try #require(StudioModel(sprite, recipe, name: "\(sample)", pixelsPerUnit: 16).project))
    }

    static let hues: [RGBA] = [0xE5484D, 0x3E8BFF, 0x30A46C, 0xF5A524, 0x8E4EC6, 0x12A5A5, 0xD6409F, 0x8D8D86].map { RGBA(r: UInt8($0 >> 16), g: UInt8($0 >> 8 & 255), b: UInt8($0 & 255), a: 255) }

    /// Which part every pixel belongs to.
    static func divided(_ sprite: StudioSprite, _ recipe: StudioRecipe) -> PixelImage {
        PixelImage(width: sprite.width, height: sprite.height, pixels: recipe.owners.indices.map { index in
            let owner = recipe.owners[index]
            return owner < 0 ? .clear : sprite.isRim[index] ? hues[owner % 8].mixed(with: .black, 0.6) : hues[owner % 8]
        })
    }

    @Test func studio() throws {
        let all = try StudioSample.allCases.map(Self.studio)
        try Self.save([StudioSample.allCases.map { Self.flat($0.image) }, all.map { Self.flat(Self.divided($0.sprite, $0.recipe)) }]
            + [0.6, .pi / 2 - 0.25, .pi - 0.6].map { yaw in all.map { Self.picture($0.project, yaw: yaw, edges: 0.12) } } + [all.map { Self.flat($0.project.sheets[0].composite) }], "studio")
        for (sample, one) in zip(StudioSample.allCases, all) {
            print("PROBE \(sample): \(one.recipe.parts.map { "\($0.name) \($0.shape) \($0.depth)" }.joined(separator: ", ")); \(one.project.layers.reduce(0) { $0 + $1.mesh.faces.count }) tiles, sheet \(one.project.sheets[0].width)x\(one.project.sheets[0].height), closed \(one.project.layers.allSatisfy(\.mesh.isClosed)), layers \(one.project.layers.map(\.name))")
        }
    }

    /// Every shape on its own, for things that are a single part.
    @Test func shapes() throws {
        try Self.save(PartShape.allCases.map { shape in
            try [StudioSample.slime, .potion, .chest, .hero, .fox].flatMap { sample -> [PixelImage] in
                let sprite = try #require(StudioSprite(sample.image)), owners = sprite.isSolid.map { $0 ? 0 : -1 }
                let recipe = StudioRecipe(parts: [StudioPart(name: "Body", shape: shape, depth: shape == .flat ? 4 : sample == .fox ? 6 : 10, isLying: sample == .fox)], owners: owners)
                let project = try #require(StudioModel(sprite, recipe, name: "", pixelsPerUnit: 16).project)
                return [0.6, .pi / 2 - 0.35].map { Self.picture(project, yaw: $0, edges: 0.2) }
            }
        }, "shapes")
    }

    /// Everything in Soft, from the front and from the side.
    @Test func soft() throws {
        let images = StudioSample.allCases.map(\.image) + [SpriteTile.mushroom, .fish, .sunflower, .fire].map(\.image)
        let all = try images.map { image -> (image: PixelImage, project: Project) in
            let sprite = try #require(StudioSprite(image))
            var recipe = PartFinder.recipe(for: sprite).recipe
            for index in recipe.parts.indices { recipe.parts[index].shape = .soft }
            return (image, try #require(StudioModel(sprite, recipe, name: "", pixelsPerUnit: 16).project))
        }
        try Self.save([all.map { Self.flat($0.image) }] + [0.6, .pi / 2 - 0.35].map { yaw in all.map { Self.picture($0.project, yaw: yaw) } }, "soft")
    }

    /// Walks with the skeleton that a tap in Rig mode gives.
    @Test func walking() throws {
        try Self.save([(StudioSample.hero, SkeletonKind.person), (.knight, .person), (.wizard, .person), (.fox, .animal)].map { sample, kind in
            let rigged = RigidPartTests.rigged(try Self.studio(sample).project, kind), bounds = try #require(rigged.bounds)
            let clip = try #require(Motion.walk.clip(named: "", skeleton: rigged.skeleton, meshes: rigged.layers.map(\.mesh)))
            var camera = OrbitCamera(yaw: kind == .animal ? 0.35 : 0.75, pitch: 0.2)
            camera.frame(bounds, space: 1.15, closest: 0.2)
            return (0..<6).map { step in
                var frame = Look.frame(rigged, camera)
                frame.apply { clip.pose(of: $0, at: Double(clip.frameCount) * Double(step) / 6) }
                return Renderer.pictures?.picture(of: frame, width: 420, height: 420, background: Self.background) ?? PixelImage(width: 420, height: 420)
            }
        }, "walking")
    }

    /// The whole screen in windows of several sizes.
    @Test func screens() async throws {
        let style = UIUserInterfaceStyle.self
        for (name, size, look, sample, part) in [
            ("start", CGSize(width: 1194, height: 834), style.light, nil as StudioSample?, nil as Int?), ("wide", CGSize(width: 1194, height: 834), .light, .hero, nil),
            ("part", CGSize(width: 1194, height: 834), .light, .hero, 0), ("dark", CGSize(width: 1194, height: 834), .dark, .knight, 4), ("tall", CGSize(width: 834, height: 1194), .light, .wizard, 1)
        ] {
            let draft = StudioDraft()
            if let sample {
                draft.open(sample.image, name: sample.description.capitalized)
                _ = await draft.finished()
                if let part { draft.selection = draft.recipe.parts[part].id }
            }
            try await ViewPicture.save("screen-\(name)", size: size, style: look, wait: .seconds(2.2), ImportStudioView(sheets: [.tileSet], draft: draft) { _, _ in })
        }
    }

    /// Rows of pictures with words beside them, and lines above some of the rows.
    private static func table(_ rows: [(String, String, [PixelImage])], side: Int, lines: [Int], _ name: String) throws {
        let left: CGFloat = 250, top: CGFloat = 40, size = CGSize(width: left + CGFloat(side * (rows.first?.2.count ?? 0)) + 30, height: top * 2 + CGFloat(side * rows.count)), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(cgColor: background.cgColor).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (y, row) in rows.enumerated() {
                let place = top + CGFloat(y * side)
                for (x, picture) in row.2.enumerated() { UIImage(cgImage: picture.cgImage).draw(in: CGRect(x: left + CGFloat(x * side), y: place, width: CGFloat(side), height: CGFloat(side))) }
                (row.0 as NSString).draw(at: CGPoint(x: 34, y: place + CGFloat(side) / 2 - 34), withAttributes: [.font: UIFont.systemFont(ofSize: 32, weight: .bold), .foregroundColor: UIColor.black])
                (row.1 as NSString).draw(at: CGPoint(x: 34, y: place + CGFloat(side) / 2 + 8), withAttributes: [.font: UIFont.systemFont(ofSize: 25), .foregroundColor: UIColor.darkGray])
            }
            UIColor.black.withAlphaComponent(0.12).setFill()
            for line in lines { context.fill(CGRect(x: 30, y: top + CGFloat(line * side), width: size.width - 60, height: 2), blendMode: .normal) }
        }
        try image.pngData()?.write(to: URL(filePath: ViewPicture.folder!).appending(path: "\(name).png"))
    }

    /// Sprites that make it hard: by other people, without a line around them, or much larger.
    @Test func hard() throws {
        // The same hero after somebody has taken his outline away.
        func bare(_ sample: StudioSample) throws -> PixelImage {
            let sprite = try #require(StudioSprite(sample.image)), paint = StudioPaint(sprite, PartFinder.recipe(for: sprite).recipe)
            return PixelImage(width: sprite.width, height: sprite.height, pixels: paint.front)
        }
        /// A drawing of a model, as large as it is asked for.
        func drawn(_ project: Project, _ width: Int, _ height: Int) throws -> PixelImage {
            var camera = OrbitCamera(yaw: 0, pitch: 0)
            camera.isOrthographic = true
            if let bounds = project.sceneBounds { camera.frame(bounds, space: 0.72, closest: 0.2) }
            var frame = Look.frame(project, camera)
            frame.isLit = false
            frame.light.castsShadows = false
            return try #require(Renderer.pictures?.picture(of: frame, width: width, height: height))
        }
        let adventurer = try drawn(try #require(StarterScene.hero.open()), 72, 72)
        let images = [try bare(.hero), try bare(.knight), adventurer] + [SpriteTile.mushroom, .fish, .sign, .sunflower, .door, .banner].map(\.image) + [SpriteSample.dagger.image, ViewSample.robot.images[.front]!, ViewSample.car.images[.side]!]
        let all = try images.map { image -> (sprite: StudioSprite, recipe: StudioRecipe, project: Project) in
            let sprite = try #require(StudioSprite(image)), found = PartFinder.recipe(for: sprite)
            print("PROBE \(sprite.width)x\(sprite.height) outline \(sprite.hasOutline) \(found.kind): \(found.recipe.parts.map { "\($0.name) \($0.shape) \($0.depth)" }.joined(separator: ", "))")
            return (sprite, found.recipe, try #require(StudioModel(sprite, found.recipe, name: "", pixelsPerUnit: 16).project))
        }
        let side = 300
        try Self.table([
            ("Sprite", "", all.map { Self.flat($0.sprite.image, side: side) }), ("Parts", "found by the app", all.map { Self.flat(Self.divided($0.sprite, $0.recipe), side: side) }),
            ("Model", "nothing changed", all.map { Self.picture($0.project, yaw: 0.6, side: side * 2) }), ("", "from behind", all.map { Self.picture($0.project, yaw: .pi - 0.6, side: side * 2) })
        ], side: side, lines: [1, 2], "hard")
    }

    /// With the dark line that a sprite has, and without it.
    @Test func outlines() throws {
        let samples = [StudioSample.hero, .knight, .fox, .chest, .slime]
        try Self.save([(false, Float(0.6)), (false, .pi - 0.6), (true, 0.6), (true, .pi - 0.6)].map { keeps, yaw in
            try samples.map { sample in
                let sprite = try #require(StudioSprite(sample.image))
                var recipe = PartFinder.recipe(for: sprite).recipe
                recipe.keepsOutline = keeps
                return Self.picture(try #require(StudioModel(sprite, recipe, name: "", pixelsPerUnit: 16).project), yaw: yaw, side: 480)
            }
        }, "outlines")
    }

    /// How long a change takes, for the sprites and for something as large as it gets.
    @Test func speed() throws {
        var disc = PixelImage(width: 128, height: 128), dice = Dice(7)
        for y in 0..<128 { for x in 0..<128 where hypot(Float(x) - 63.5, Float(y) - 63.5) < 64 { disc[x, y] = RGBA(r: UInt8(100 + dice.roll(8) * 12), g: 120, b: UInt8(90 + dice.roll(4) * 20), a: 255) } }
        // Somebody as large as it gets, with a line around him that is as thin as in any other sprite.
        let hero = try #require(StudioSprite(StudioSample.hero.image)), paint = StudioPaint(hero, PartFinder.recipe(for: hero).recipe), scale = 126 / hero.height
        var large = PixelImage(width: hero.width * scale + 2, height: hero.height * scale + 2)
        large.stamp(PixelImage(width: hero.width, height: hero.height, pixels: paint.front).scaled(width: hero.width * scale, height: hero.height * scale), x: 1, y: 1)
        let bare = large
        for index in bare.pixels.indices where bare.pixels[index].a == 0 && StudioSprite.neighbors(index, width: bare.width, count: bare.pixels.count).contains(where: { bare.pixels[$0].a > 0 }) {
            large[index % bare.width, index / bare.width] = RGBA(r: 0x23, g: 0x1B, b: 0x38, a: 255)
        }
        for (name, image) in StudioSample.allCases.map({ ($0.description, $0.image) }) + [("large hero", large), ("noise 128x128", disc)] {
            let clock = ContinuousClock(), sprite = try #require(StudioSprite(image))
            var recipe = StudioRecipe(parts: [], owners: [])
            let divide = clock.measure { recipe = PartFinder.recipe(for: sprite).recipe }, build = clock.measure { _ = StudioModel(sprite, recipe, name: "", pixelsPerUnit: 16) }
            print("PROBE \(name) \(image.width)x\(image.height): divided in \(divide), built in \(build)")
        }
    }
}
