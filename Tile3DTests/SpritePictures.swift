import SwiftUI
import Testing
import simd
@testable import Tile3D

/// Everything about sprites that has to be looked at. The pictures end up in the folder that TILE3D_PICTURES names.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct SpritePictures {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    static func editor(_ project: Project) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        editors.append(editor)
        return editor
    }

    /// One model from several sides.
    static func views(_ project: Project, side: Int = 260, edges: Float = 0, turns: [(yaw: Float, pitch: Float)] = [(0, 0), (0.6, 0.35), (-0.9, 0.2), (.pi - 0.5, 0.25), (1.35, 0.1), (0.4, -0.7)]) -> [PixelImage?] {
        let bounds = project.sceneBounds ?? (.zero, .one)
        return turns.map { yaw, pitch in
            var camera = OrbitCamera(yaw: yaw, pitch: pitch)
            camera.frame(bounds, space: 1.1, closest: 0.5)
            var frame = Look.frame(project, camera)
            frame.edgeOpacity = edges
            return Renderer.pictures?.picture(of: frame, width: side, height: side, background: RGBA(r: 226, g: 229, b: 236, a: 255))
        }
    }

    private func project(_ sheet: Sheet, _ mesh: Mesh) -> Project {
        var project = Project(layers: [ModelLayer(name: "Sprite", mesh: mesh)], sheets: [sheet], palette: [])
        project.pixelsPerUnit = sheet.tileSize
        return project
    }

    @Test func bodies() throws {
        try Body.save("sprites-samples", SpriteSample.allCases.filter { $0 != .empty }.flatMap { sample in
            let sheet = sample.sheet
            return Self.views(project(sheet, sheet.body(of: TileBrush(), depth: sample.rows.count < 8 ? 0.25 : 0.125)))
        }, columns: 6)
        for (name, sheet, area) in [("sword", SpriteSample.sword.sheet, PixelRect(x: 0, y: 0, width: 1, height: 1)), ("sign", .tileSet, SpriteTile.sign.area)] {
            try Body.save("sprites-close-\(name)", Self.views(project(sheet, sheet.body(of: TileBrush(area: area), depth: 0.125)), side: 640, turns: [(0.6, 0.35), (.pi + 0.5, 0.3)]), columns: 2)
        }
        try Body.save("sprites-tiles", SpriteTile.allCases.flatMap { tile in Self.views(project(.tileSet, Sheet.tileSet.body(of: TileBrush(area: tile.area), depth: 0.125))) }, columns: 6)
        try Body.save("sprites-edges", [SpriteTile.fence, .sign, .mushroom, .fern].flatMap { tile in
            Self.views(project(.tileSet, Sheet.tileSet.body(of: TileBrush(area: tile.area), depth: 0.125)), edges: 0.3)
        }, columns: 6)
        // Stones of another size, and a tile without any clear pixel.
        let stone = try #require(BuiltInSheet.stone.open())
        try Body.save("sprites-stones", (0..<4).flatMap { index in Self.views(project(stone, stone.body(of: TileBrush(area: PixelRect(x: index * 2, y: index, width: 1, height: 1)), depth: 2 / 18))) }, columns: 6)
    }

    /// Things that were only drawn from two or three sides.
    @Test func carved() throws {
        for sample in ViewSample.allCases {
            for isSmooth in [false, true] {
                let model = CarvedModel(sample.sources, turned: [:], depth: BodyDepth(isSmooth: isSmooth), pixelsPerUnit: 16)
                try Body.save("views-\(sample)\(isSmooth ? "-smooth" : "")", Self.views(Project(sprite: model.mesh, on: model.sheets, pixelsPerUnit: 16), side: 360, edges: 0.25), columns: 3)
            }
        }
    }

    /// Things that were only drawn from one side, in every shape with steps and with slopes.
    @Test func inDepth() throws {
        let looks = BodyDepth.Kind.allCases.flatMap { kind in [false, true].map { BodyDepth(kind: kind, isSmooth: $0) } }
            + [BodyDepth(kind: .extrude, depth: 6, bevel: 2, isSmooth: false), BodyDepth(kind: .extrude, depth: 6, bevel: 2, isSmooth: true), BodyDepth(roundness: 50, isSmooth: false), BodyDepth(roundness: 50, isSmooth: true)]
            + [BodyDepth(relief: 3, isSmooth: false), BodyDepth(relief: 3, isSmooth: true), BodyDepth(isFlatBehind: true, isSmooth: false), BodyDepth(isFlatBehind: true, isSmooth: true)]
        for tile in [SpriteTile.mushroom, .fish, .sign, .sunflower, .door] {
            try Body.save("views-depth-\(tile)", looks.map { look in
                let model = CarvedModel([.front: .picture(tile.image)], turned: [:], depth: look, pixelsPerUnit: 16)
                return Self.views(Project(sprite: model.mesh, on: model.sheets, pixelsPerUnit: 16), side: 330, edges: 0.2, turns: [(0.7, 0.3)])[0]
            }, columns: 6)
        }
    }

    /// Things on white paper, as pixels and as photos of them.
    @Test func onPaper() throws {
        let looks = [BodyDepth(isSmooth: false), BodyDepth(), BodyDepth(kind: .extrude)]
        for tile in [SpriteTile.mushroom, .sunflower, .roundBush, .sign] {
            let pictures = [tile.image.on(.white, margin: 3), try tile.image.photo(size: 64, quality: 0.8), try tile.image.photo(size: 200, quality: 0.6)].map { LoosePicture($0).image }
            try Body.save("views-paper-\(tile)", pictures.flatMap { picture in
                looks.map { look in
                    let model = CarvedModel([.front: .picture(picture)], turned: [:], cutOut: [.front: true], depth: look, pixelsPerUnit: 16)
                    return Self.views(Project(sprite: model.mesh, on: model.sheets, pixelsPerUnit: 16), side: 400, edges: picture.width > 64 ? 0 : 0.2, turns: [(0.7, 0.3)])[0]
                }
            }, columns: 3)
        }
    }

    @Test func fromViews() async throws {
        let editor = Self.editor(.tileSet())
        for (name, size, style) in [
            ("wide", CGSize(width: 1000, height: 760), UIUserInterfaceStyle.light), ("tall", CGSize(width: 834, height: 1140), .dark), ("half", CGSize(width: 600, height: 900), .light),
            ("low", CGSize(width: 760, height: 480), .dark), ("narrow", CGSize(width: 375, height: 640), .light)
        ] {
            try await ViewPicture.save("views-sheet-\(name)", size: size, style: style, FromViewsView(editor: editor))
            let draft = ViewsDraft(pixelsPerUnit: 16)
            draft.choose(SpriteTile.mushroom.image)
            try await ViewPicture.save("views-sheet-\(name)-one", size: size, style: style, FromViewsView(editor: editor, draft: draft))
            // On paper, which somebody wants to keep in one of the pictures.
            let paper = ViewsDraft(pixelsPerUnit: 16)
            for (side, tile) in zip(ViewSide.allCases, [SpriteTile.mushroom, .bush, .roundBush]) { paper.choose(tile.image.on(.white, margin: 2), for: side) }
            while paper.model.backgrounds.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
            paper.switchBackground(.side)
            try await ViewPicture.save("views-sheet-\(name)-paper", size: size, style: style, FromViewsView(editor: editor, draft: paper))
            // A photo of a sprite, which could have more pixels.
            let photo = ViewsDraft(pixelsPerUnit: 16)
            photo.choose(try SpriteTile.sunflower.image.photo(size: 600, quality: 0.8))
            while photo.single == nil { try await Task.sleep(for: .milliseconds(10)) }
            try await ViewPicture.save("views-sheet-\(name)-photo", size: size, style: style, FromViewsView(editor: editor, draft: photo))
        }
        for sample in ViewSample.allCases {
            for (name, size) in [("wide", CGSize(width: 596, height: 248)), ("narrow", CGSize(width: 343, height: 150))] {
                try await ViewPicture.save("views-room-\(sample)-\(name)", size: size, CarvingRoom(model: sample.model, side: .top, pixelsPerUnit: 16))
            }
        }
    }

    /// Everything twice: with its clear pixels, and without them.
    @Test func trimmed() throws {
        for sample in LeafySample.allCases {
            let turns: [(yaw: Float, pitch: Float)] = [(0.6, 0.35), (-0.9, 0.2), (.pi - 0.5, 0.25)]
            try Body.save("sprites-trimmed-\(sample)", Self.views(sample.project, side: 420, edges: 0.4, turns: turns) + Self.views(sample.trimmed, side: 420, edges: 0.4, turns: turns), columns: 3)
        }
    }

    @Test func gallery() async throws {
        for (name, area) in [("sign", SpriteTile.sign.area), ("plain", PixelRect(x: 0, y: 0, width: 1, height: 1)), ("banner", SpriteTile.banner.area)] {
            let editor = Self.editor(.tileSet())
            editor.modeling.tool = .solid(.sprite)
            editor.modeling.brush.area = area
            try await ViewPicture.save("sprites-gallery-\(name)", size: CGSize(width: 520, height: 380), ShapeGallery(editor: editor, modeling: editor.modeling))
            if name == "sign" { try await ViewPicture.save("sprites-gallery-narrow", size: CGSize(width: 360, height: 560), style: .dark, ShapeGallery(editor: editor, modeling: editor.modeling)) }
        }
        let editor = Self.editor(Project(layers: [ModelLayer(name: "")], sheets: [SpriteSample.empty.sheet], palette: []))
        try await ViewPicture.save("sprites-gallery-empty", size: CGSize(width: 520, height: 380), ShapeGallery(editor: editor, modeling: editor.modeling))
    }
}
