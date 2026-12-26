import Foundation
import ImageIO
import Metal
import simd
import Testing
import UIKit
@testable import Tile3D

/// Tiles for trying out how things move, with their places on the tile set.
private enum Subject: String, CaseIterable {
    case water, shore, lava, campfire, grass, meadow, leaves, vine, lamp, gold, snow, banner, plain, pale

    var area: PixelRect {
        let (column, row, height) = switch self {
        case .water: (3, 0, 1)
        case .shore: (3, 1, 1)
        case .lava: (5, 13, 1)
        case .campfire: (7, 21, 1)
        case .grass: (0, 12, 1)
        case .meadow: (0, 0, 1)
        case .leaves: (6, 4, 1)
        case .vine: (5, 12, 1)
        case .lamp: (3, 11, 1)
        case .gold: (0, 13, 1)
        case .snow: (1, 0, 1)
        case .banner: (1, 20, 2)
        case .plain, .pale: (0, 0, 1)
        }
        return PixelRect(x: column * 16, y: row * 16, width: 16, height: height * 16)
    }

    var picture: PixelImage {
        switch self {
        case .plain: PixelImage(width: 16, height: 16, fill: Palette.tileSet[42])
        case .pale: PixelImage(width: 16, height: 16, fill: .white)
        default: Sheet.tileSet.composite.cropped(to: area)
        }
    }
}

struct TileMotionTests {
    @Test(arguments: TileMotion.allCases)
    func picturesOnlyUseColorsThatAreThere(motion: TileMotion) {
        for subject in Subject.allCases {
            let tile = subject.picture, pictures = motion.pictures(of: tile, palette: Palette.tileSet)
            #expect((4...8).contains(pictures.count), "\(subject)")
            #expect(pictures[0].pixels == tile.pixels)
            let colors = Set(tile.pixels + Palette.tileSet + [.clear])
            for picture in pictures {
                #expect(picture.width == tile.width && picture.height == tile.height)
                #expect(Set(picture.pixels).isSubset(of: colors), "\(subject)")
            }
        }
    }

    /// Nobody should have to wonder whether a motion works, not even on a plain color.
    @Test(arguments: TileMotion.allCases)
    func everythingMoves(motion: TileMotion) {
        for subject in Subject.allCases {
            let pictures = motion.pictures(of: subject.picture, palette: Palette.tileSet)
            #expect(Set(pictures.map(\.pixels)).count > 2, "\(subject)")
        }
    }

    /// A tile that is painted from edge to edge never gets a hole, and one with a shape keeps about as many pixels as it had.
    @Test(arguments: TileMotion.allCases)
    func shapesStayWhole(motion: TileMotion) {
        for subject in Subject.allCases {
            let tile = subject.picture, filled = tile.pixels.count { $0.a > 0 }
            for picture in motion.pictures(of: tile, palette: Palette.tileSet) {
                let count = picture.pixels.count { $0.a > 0 }
                #expect(filled == tile.pixels.count ? count == filled : abs(count - filled) * 4 < filled, "\(subject) has \(count) pixels instead of \(filled)")
            }
        }
    }

    /// Water next to water still fits in every picture: the step across the border is no larger than the ones inside.
    @Test func neighborsStillFit() {
        for (subject, motion) in [(Subject.water, TileMotion.flow), (.water, .ripple), (.lava, .flicker), (.leaves, .sway), (.plain, .ripple)] {
            for picture in motion.pictures(of: subject.picture, palette: Palette.tileSet) {
                func step(_ a: Int, _ b: Int) -> Int { (0..<16).count { picture[a, $0] != picture[b, $0] } }
                let inside = (0..<15).map { step($0, $0 + 1) }.max()!
                #expect(step(15, 0) <= inside + 1, "\(subject) \(motion)")
            }
        }
    }

    @Test func aFlowGoesWhereItShould() {
        let tile = Subject.water.picture
        for way in TileWay.allCases {
            let next = TileMotion.flow.pictures(of: tile, way: way, palette: [])[1]
            #expect((0..<256).allSatisfy { index in
                let x = index % 16, y = index / 16
                return next[(x + way.x * 2 + 16) % 16, (y + way.y * 2 + 16) % 16] == tile[x, y]
            })
        }
        // Any size works, with even steps where there are any.
        for (size, count) in [(8, 8), (12, 6), (18, 6), (20, 5), (24, 8), (22, 8), (4, 4)] {
            var tile = PixelImage(width: size, height: size, fill: .black)
            tile[1, 1] = .white
            #expect(TileMotion.flow.pictures(of: tile, palette: Palette.standard).count == count)
        }
    }

    /// All motions of some tiles, for looking at them closely. They only exist when PICTURES names a folder.
    @MainActor @Test(.enabled(if: Look.folder != nil)) func draw() throws {
        for subject in Subject.allCases {
            let tile = subject.picture, scale = 4, width = tile.width * scale * 2 + 6, height = tile.height * scale * 2 + 6
            var sheet = PixelImage(width: width * 8, height: height * TileMotion.allCases.count, fill: RGBA(r: 120, g: 120, b: 126, a: 255))
            for (row, motion) in TileMotion.allCases.enumerated() {
                for (column, picture) in motion.pictures(of: tile, palette: Palette.tileSet).enumerated() {
                    let large = picture.scaled(width: tile.width * scale, height: tile.height * scale)
                    for place in 0..<4 { sheet.stamp(large, x: column * width + place % 2 * large.width, y: row * height + place / 2 * large.height) }
                }
            }
            try Look.save(sheet, "moving-\(subject.rawValue)")
        }
    }
}

/// Moving tiles as a part of a sheet and of a model.
struct MovingSheetTests {
    /// A floor of eight tiles, each showing one tile of the first row.
    private static func floor(_ sheet: Sheet = .tileSet) -> Project {
        var project = Project(layers: [ModelLayer(name: "Floor")], sheets: [sheet], palette: Palette.tileSet)
        let size = Float(sheet.tileSize)
        for column in 0..<min(sheet.columns, 8) {
            let x = Float(column), low = x * size
            project.layers[0].mesh.setFace(
                [SIMD3(x, 0, 1), SIMD3(x + 1, 0, 1), SIMD3(x + 1, 0, 0), SIMD3(x, 0, 0)],
                uv: [SIMD2(low, size), SIMD2(low + size, size), SIMD2(low + size, 0), SIMD2(low, 0)], sheet: sheet.id)
        }
        return project
    }

    private static let water = PixelRect(x: 48, y: 0, width: 16, height: 16)

    @Test func picturesGetRowsOfTheirOwnAndLeaveNothingBehind() throws {
        var project = Self.floor()
        let before = project.sheets[0]
        let hasRoom = project.animate(Self.water, onSheet: 0, with: .flow)
        #expect(hasRoom)
        let sheet = project.sheets[0], tile = try #require(sheet.moving.first)
        #expect(sheet.height == before.height + 16 && sheet.ownHeight == before.height)
        #expect(tile.frames.count == 8 && tile.area == Self.water && tile.rate == TileMotion.flow.rate)
        #expect(tile.frames.dropFirst().map(\.x) == (0..<7).map { $0 * 16 } && tile.frames.dropFirst().allSatisfy { $0.y == before.height })
        #expect(sheet.composite.cropped(to: before.bounds).pixels == before.composite.pixels)
        #expect(sheet.composite.cropped(to: tile.area(of: 3)).pixels == TileMotion.flow.pictures(of: before.composite.cropped(to: Self.water), palette: project.palette)[3].pixels)

        // Another motion takes the place of the first one.
        project.animate(Self.water, onSheet: 0, with: .ripple)
        #expect(project.sheets[0].moving.count == 1 && project.sheets[0].height == before.height + 16)
        // Two of them need two rows, no matter which one goes first.
        let lava = PixelRect(x: 80, y: 208, width: 16, height: 16)
        project.animate(lava, onSheet: 0, with: .flicker)
        #expect(project.sheets[0].height == before.height + 32)
        project.settle(Self.water, onSheet: 0)
        #expect(project.sheets[0].moving.map(\.area) == [lava] && project.sheets[0].height == before.height + 32)
        project.settle(lava, onSheet: 0)
        #expect(project.sheets[0].height == before.height && project.sheets[0].ownHeight == nil && project.sheets[0].moving.isEmpty)
        #expect(project.sheets[0].composite.pixels == before.composite.pixels)
    }

    @Test func freePlacesAreUsedFirst() throws {
        var sheet = Sheet(name: "", width: 128, height: 64, tileSize: 16)
        sheet.layers[0].image.stamp(Subject.water.picture, x: 0, y: 0)
        var project = Self.floor(sheet)
        project.layers[0].mesh = Mesh()
        project.animate(PixelRect(x: 0, y: 0, width: 16, height: 16), onSheet: 0, with: .ripple)
        #expect(project.sheets[0].height == 64 && project.sheets[0].ownHeight == nil)
        #expect(project.sheets[0].moving[0].frames == (0..<8).map { PixelPoint(x: $0 * 16, y: 0) })
        project.settle(PixelRect(x: 0, y: 0, width: 16, height: 16), onSheet: 0)
        #expect(project.sheets[0].composite.pixels == sheet.composite.pixels)
    }

    /// A picture may be empty, such as a light that is off, and still nobody else may draw there.
    @Test func emptyPicturesAreTaken() throws {
        var sheet = Sheet(name: "", width: 64, height: 32, tileSize: 16)
        sheet.layers[0].image.stamp(Subject.lamp.picture, x: 0, y: 0)
        sheet.layers[0].image.stamp(Subject.lava.picture, x: 48, y: 0)
        var project = Self.floor(sheet)
        project.play([PixelRect(x: 0, y: 0, width: 16, height: 16), PixelRect(x: 16, y: 0, width: 16, height: 16)], onSheet: 0)
        let face = FaceID(layer: project.layers[0].id, face: 0)
        #expect(project.usedTiles(of: project.sheets[0]).count == 4)
        // The tile is unique already, but asking for a copy anyway shows where it goes.
        let place = project.makeUnique(face), way = try #require(place)
        let copy = try #require(project.sheets[0].moving.last)
        #expect(project.sheets[0].moving.count == 2 && copy.frames[0] == way && copy.frames.count == 2)
        #expect(Set(project.sheets[0].moving.flatMap(\.frames)).count == 4)
        #expect(copy.frames.allSatisfy { !project.sheets[0].moving[0].frames.contains($0) && $0 != PixelPoint(x: 48, y: 0) })
        #expect(project.sheets[0].composite.cropped(to: copy.area(of: 1)).pixels.allSatisfy { $0 == .clear })
    }

    @Test func largerPicturesShareRows() throws {
        var project = Self.floor()
        let banner = Subject.banner.area
        project.animate(banner, onSheet: 0, with: .sway)
        let tile = project.sheets[0].moving[0]
        #expect(tile.width == 16 && tile.height == 32 && project.sheets[0].height == 512 + 32)
        #expect(Set(tile.frames.dropFirst().map(\.y)) == [512])
        project.settle(banner, onSheet: 0)
        #expect(project.sheets[0].height == 512)
    }

    // MARK: Following

    private func change(_ project: inout Project, _ body: (inout Project) -> Void) {
        let before = project
        body(&project)
        project.updatePictures(since: before)
    }

    @Test func picturesFollowTheirTile() {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .flow)
        let tile = project.sheets[0].moving[0], red = RGBA(r: 255, g: 0, b: 0, a: 255)
        change(&project) { $0.sheets[0].layers[0].image[50, 5] = red }
        #expect(project.sheets[0].moving == [tile])
        for frame in 0..<8 { #expect(project.sheets[0].composite[tile.frames[frame].x + (2 + frame * 2) % 16, tile.frames[frame].y + 5] == red) }
        // Something else on the sheet changes nothing.
        let pixels = project.sheets[0].composite.pixels
        change(&project) { $0.sheets[0].layers[0].image[0, 0] = red }
        #expect(project.sheets[0].composite.pixels.dropFirst() == pixels.dropFirst() && project.sheets[0].moving == [tile])
    }

    @Test func whoeverDrawsAPictureTakesOver() {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .flow)
        let tile = project.sheets[0].moving[0], place = tile.frames[3], before = project.sheets[0].composite
        change(&project) { $0.sheets[0].layers[0].image[place.x, place.y] = .black }
        #expect(project.sheets[0].moving[0].motion == nil && project.sheets[0].moving[0].frames == tile.frames)
        change(&project) { $0.sheets[0].layers[0].image[48, 0] = .black }
        // From now on, every picture is on its own.
        #expect(project.sheets[0].composite.difference(from: before).width > 1)
        #expect(project.sheets[0].composite.cropped(to: tile.area(of: 1)).pixels == before.cropped(to: tile.area(of: 1)).pixels)
    }

    /// Light is a picture of its own, and goes where its pixels go.
    @Test func lightFollowsToo() {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .flow)
        let tile = project.sheets[0].moving[0]
        change(&project) { project in
            var glow = PixelLayer(name: "", image: PixelImage(width: 128, height: project.sheets[0].height))
            glow.image[48, 3] = .white
            project.sheets[0].glow = glow
        }
        for frame in 0..<8 { #expect(project.sheets[0].glow?.image[tile.frames[frame].x + frame * 2, tile.frames[frame].y + 3] == .white) }
    }

    @Test func layersKeepTheirOwnPixels() {
        var project = Self.floor()
        var layer = PixelLayer(name: "Fish", image: PixelImage(width: 128, height: 512))
        layer.image[50, 5] = .black
        project.sheets[0].layers.append(layer)
        project.animate(Self.water, onSheet: 0, with: .flow)
        let tile = project.sheets[0].moving[0], fish = project.sheets[0].layers[1].image
        #expect(fish.pixels.count { $0.a > 0 } == 8)
        for frame in 0..<8 { #expect(fish[tile.frames[frame].x + (2 + frame * 2) % 16, tile.frames[frame].y + 5] == .black) }
    }

    // MARK: Pictures that somebody draws

    /// A sheet with four plain tiles that are the pictures of the first one.
    private func strip() -> (Project, UUID) {
        var sheet = Sheet(name: "", width: 128, height: 16, tileSize: 16)
        for index in 0..<4 { sheet.layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: Palette.tileSet[index + 1]), x: index * 16, y: 0) }
        var project = Self.floor(sheet)
        project.layers[0].mesh.removeFaces([4, 5, 6, 7])
        project.play((0..<4).map { PixelRect(x: $0 * 16, y: 0, width: 16, height: 16) }, onSheet: 0)
        return (project, project.sheets[0].moving[0].id)
    }

    /// The colors of the pictures in the order in which they show, as places in the palette.
    private func colors(_ project: Project) -> [Int] {
        let sheet = project.sheets[0]
        return sheet.moving[0].frames.map { Palette.tileSet.firstIndex(of: sheet.composite[$0.x, $0.y])! }
    }

    @Test func picturesCanChangePlaces() {
        for (from, to, wanted) in [(0, 2, [2, 3, 1, 4]), (2, 0, [3, 1, 2, 4]), (1, 3, [1, 3, 4, 2]), (3, 1, [1, 4, 2, 3]), (0, 3, [2, 3, 4, 1]), (2, 2, [1, 2, 3, 4])] {
            var (project, id) = strip()
            project.movePicture(from, to: to, of: id, onSheet: 0)
            #expect(colors(project) == wanted)
            // The tile itself stays where the model looks for it.
            #expect(project.sheets[0].moving[0].frames[0] == PixelPoint(x: 0, y: 0))
        }
    }

    @Test func picturesCanBeAddedAndTakenAway() {
        var (project, id) = strip()
        let hasRoom = project.duplicatePicture(1, of: id, onSheet: 0)
        #expect(hasRoom)
        #expect(colors(project) == [1, 2, 2, 3, 4] && project.sheets[0].moving[0].added == [PixelPoint(x: 64, y: 0)])
        project.removePicture(0, of: id, onSheet: 0)
        #expect(colors(project) == [2, 2, 3, 4] && project.sheets[0].moving[0].frames[0] == PixelPoint(x: 0, y: 0))
        // What was added is free again, and tiles that were there before stay.
        #expect(project.sheets[0].composite[65, 0] == Palette.tileSet[2])
        project.removePicture(1, of: id, onSheet: 0)
        #expect(colors(project) == [2, 3, 4] && project.sheets[0].composite[65, 0] == .clear && project.sheets[0].composite[33, 0] == Palette.tileSet[3])
        project.removePicture(2, of: id, onSheet: 0)
        project.removePicture(1, of: id, onSheet: 0)
        #expect(project.sheets[0].moving.isEmpty && project.sheets[0].composite[0, 0] == Palette.tileSet[2] && project.sheets[0].height == 16)
    }

    @Test func theFirstPictureOfTwoCanGo() {
        var project = Self.floor()
        project.addPictures(to: Self.water, onSheet: 0)
        let id = project.sheets[0].moving[0].id, second = project.sheets[0].moving[0].frames[1]
        project.sheets[0].layers[0].image[second.x, second.y] = .black
        project.removePicture(0, of: id, onSheet: 0)
        #expect(project.sheets[0].moving.isEmpty && project.sheets[0].composite[48, 0] == .black && project.sheets[0].height == 512)
    }

    @Test func swappedTilesTakeTheirPicturesAlong() {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .flow)
        let tile = project.sheets[0].moving[0], before = tile.frames.map { project.sheets[0].composite.cropped(to: PixelRect(x: $0.x, y: $0.y, width: 16, height: 16)).pixels }
        change(&project) { $0.swapTiles(PixelPoint(x: 3, y: 0), PixelPoint(x: 6, y: 8), sheet: 0) }
        let moved = project.sheets[0].moving[0]
        #expect(moved.frames[0] == PixelPoint(x: 96, y: 128) && moved.frames.dropFirst() == tile.frames.dropFirst() && moved.motion == .flow)
        #expect(moved.frames.map { project.sheets[0].composite.cropped(to: PixelRect(x: $0.x, y: $0.y, width: 16, height: 16)).pixels } == before)
        #expect(project.layers[0].mesh.faces[3].uvBounds.min == SIMD2(96, 128))
        change(&project) { $0.swapTiles(PixelPoint(x: 0, y: 32), PixelPoint(x: 1, y: 0), sheet: 0) }
        #expect(project.sheets[0].moving[0].frames[1] == PixelPoint(x: 16, y: 0))
    }

    @Test func uniqueTilesMoveTheSameWay() throws {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .ripple)
        let place = project.makeUnique(FaceID(layer: project.layers[0].id, face: 3)), way = try #require(place)
        #expect(project.sheets[0].moving.count == 2)
        let old = project.sheets[0].moving[0], new = project.sheets[0].moving[1], picture = project.sheets[0].composite
        #expect(new.area == old.area.moved(x: way.x, y: way.y) && new.motion == .ripple && new.rate == old.rate && new.id != old.id)
        for frame in 0..<8 { #expect(picture.cropped(to: old.area(of: frame)).pixels == picture.cropped(to: new.area(of: frame)).pixels) }
        #expect(Set(old.frames + new.frames).count == 16)
    }

    @Test func smallerSheetsStopMoving() {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .ripple)
        project.sheets[0].resize(width: 64, height: project.sheets[0].height)
        #expect(project.sheets[0].moving[0].frames.count == 5 && project.sheets[0].moving[0].motion == nil && project.sheets[0].ownHeight == nil)
        project.sheets[0].resize(width: 64, height: 512)
        #expect(project.sheets[0].moving.isEmpty)
    }

    @Test func motionIsSaved() throws {
        var project = Self.floor()
        project.animate(Self.water, onSheet: 0, with: .flow, way: .down, rate: 5)
        let saved = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(saved.sheets[0].moving == project.sheets[0].moving && saved.sheets[0].ownHeight == 512)
        #expect(saved.sheets[0].moving[0].motion == .flow && saved.sheets[0].moving[0].way == .down && saved.sheets[0].moving[0].added.count == 7)
        // Files from before motions had names, and from a time when there will be others.
        let old = #"{"id":"71E5E7A0-3D00-4000-8000-000000000001","width":16,"height":16,"frames":[{"x":0,"y":0},{"x":16,"y":0}],"rate":6,"swings":false}"#
        #expect(try JSONDecoder().decode(MovingTile.self, from: Data(old.utf8)).motion == nil)
        let new = old.replacing(#""rate":6"#, with: #""rate":6000,"motion":"boil","way":"in""#)
        let tile = try JSONDecoder().decode(MovingTile.self, from: Data(new.utf8))
        #expect(tile.motion == nil && tile.way == nil && tile.rate == 24 && tile.frames.count == 2)
    }
}

/// Moving tiles on the canvas.
@MainActor
struct MovingCanvasTests {
    /// Looks straight down at one tile that has two pictures.
    private func frame(_ first: PixelImage, _ second: PixelImage) -> SceneFrame {
        var sheet = Sheet(name: "", width: 64, height: 16, tileSize: 16)
        sheet.layers[0].image.stamp(first, x: 0, y: 0)
        sheet.layers[0].image.stamp(second, x: 32, y: 0)
        var project = Project(layers: [ModelLayer(name: "")], sheets: [sheet], palette: [])
        project.layers[0].mesh.setFace([SIMD3(-1, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, -1), SIMD3(-1, 1, -1)], uv: Waterside.uv(PixelRect(x: 0, y: 0, width: 16, height: 16)), sheet: sheet.id)
        project.play([PixelRect(x: 0, y: 0, width: 16, height: 16), PixelRect(x: 32, y: 0, width: 16, height: 16)], onSheet: 0)
        var frame = Look.frame(project, OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0, pitch: .pi / 2 - 0.001, distance: 6))
        frame.isLit = false
        return frame
    }

    private func color(_ frame: SceneFrame, _ x: Float = 0, _ z: Float = 0) throws -> RGBA {
        let picture = try #require(Renderer.pictures?.picture(of: frame, width: 300, height: 300))
        let place = try #require(frame.camera.project(SIMD3(x, 1, z), in: CGSize(width: 300, height: 300)))
        return picture[Int(place.x), Int(place.y)]
    }

    private let red = RGBA(r: 220, g: 30, b: 30, a: 255), blue = RGBA(r: 30, g: 60, b: 220, a: 255)
    private func plain(_ color: RGBA) -> PixelImage { PixelImage(width: 16, height: 16, fill: color) }

    @Test func theModelShowsEveryPicture() throws {
        var frame = frame(plain(red), plain(blue))
        let sheet = frame.project.sheets[0].id
        #expect(try color(frame) == red)
        frame.pictures[sheet] = [1]
        #expect(try color(frame) == blue && color(frame, 0.95, 0.95) == blue)
        frame.pictures[sheet] = [0]
        #expect(try color(frame) == red)
        // Pictures that are not there any more show the first one.
        frame.pictures[sheet] = [7]
        #expect(try color(frame) == red)
        frame.project.sheets[0].moving = []
        frame.pictures[sheet] = [1]
        #expect(try color(frame) == red)
        // The same tile begins to move, although neither the model nor the picture changes.
        frame.project.play([PixelRect(x: 0, y: 0, width: 16, height: 16), PixelRect(x: 48, y: 0, width: 16, height: 16), PixelRect(x: 32, y: 0, width: 16, height: 16)], onSheet: 0)
        frame.pictures[sheet] = [2]
        #expect(try color(frame) == blue)
    }

    /// One picture is solid, one has a hole and one lets light through. Every one of them is drawn the right way.
    @Test func holesAndGlassMoveToo() throws {
        var hole = plain(red), glass = plain(red)
        hole.clear(PixelRect(x: 4, y: 4, width: 8, height: 8))
        glass.clear(PixelRect(x: 4, y: 4, width: 8, height: 8))
        for y in 4..<12 { for x in 4..<12 { glass[x, y] = RGBA(r: 30, g: 60, b: 220, a: 128) } }
        for (first, second, alpha) in [(plain(red), hole, UInt8(0)), (plain(red), glass, 128)] {
            var frame = frame(first, second)
            let sheet = frame.project.sheets[0].id
            #expect(try color(frame) == red)
            frame.pictures[sheet] = [1]
            #expect(try abs(Int(color(frame).a) - Int(alpha)) < 3)
            #expect(try color(frame, 0.9, 0.9) == red)
            frame.pictures[sheet] = [0]
            #expect(try color(frame) == red)
        }
    }

    /// A shadow gets a hole at the same time as the tile that casts it.
    @Test func shadowsFollowThePictures() throws {
        var frame = frame(plain(red), PixelImage(width: 16, height: 16))
        frame.isLit = true
        frame.camera.distance = 12
        let sheet = frame.project.sheets[0].id, sun = frame.light.direction, below = -SIMD3(sun.x, 0, sun.z) / sun.y
        func shadow() throws -> UInt8 {
            let picture = try #require(Renderer.pictures?.picture(of: frame, width: 300, height: 300))
            let place = try #require(frame.camera.project(below * 1 + SIMD3(0.75 * (below.x < 0 ? -1 : 1), 0, 0), in: CGSize(width: 300, height: 300)))
            return picture[Int(place.x), Int(place.y)].a
        }
        #expect(try shadow() > 60)
        frame.pictures[sheet] = [1]
        #expect(try shadow() < 10)
        frame.pictures[sheet] = [0]
        #expect(try shadow() > 60)
    }

    /// The canvas sleeps until the next picture of a tile that it shows, and not one image longer or shorter.
    @Test func theClockKnowsTheNextPicture() {
        let tile = MovingTile(width: 16, height: 16, frames: (0..<4).map { PixelPoint(x: $0 * 16, y: 0) }, rate: 7)
        var time = 1234.5, changes = 0
        while time < 1236.5 {
            let next = tile.nextChange(after: time)
            #expect(next > time && next - time < 1 / 7 + 1e-9)
            #expect(tile.frame(at: next + 1e-6) == (tile.frame(at: time) + 1) % 4 && tile.frame(at: (time + next) / 2) == tile.frame(at: time + 1e-7))
            (time, changes) = (next + 1e-7, changes + 1)
        }
        #expect(changes == 14 || changes == 15)
    }

    @Test func onlyTilesInSightAreWaitedFor() throws {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        project.animate(Waterside.fire, onSheet: 0, with: .flicker)
        // Nothing in the scene shows this one.
        project.animate(PixelRect(x: 80, y: 208, width: 16, height: 16), onSheet: 0, with: .flicker)
        let renderer = try #require(Renderer.pictures)
        _ = renderer.picture(of: Look.frame(project, Look.camera(project)), width: 64, height: 64)
        #expect(Set(renderer.movingTiles.map(\.area)) == [Waterside.water, Waterside.fire])
        #expect(ShownTiles(project).shown.map(\.area) == [Waterside.water, Waterside.fire])
        project.layers[0].isVisible = false
        _ = renderer.picture(of: Look.frame(project, OrbitCamera()), width: 64, height: 64)
        #expect(renderer.movingTiles.isEmpty && ShownTiles(project).isEmpty)
    }

    /// Whatever moves is drawn as sharp as everything else, and nothing starts over because of it.
    @Test func onlyThePictureOfATileChanges() throws {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        var frame = Look.frame(project, Look.camera(project, pitch: 0.8))
        let first = try Look.canvas(frame, width: 400, height: 300)
        frame.pictures[project.sheets[0].id] = [3]
        let next = try Look.canvas(frame, width: 400, height: 300)
        frame.pictures[project.sheets[0].id] = [0]
        #expect(try Look.canvas(frame, width: 400, height: 300).pixels == first.pixels)
        let share = Double(zip(first.pixels, next.pixels).count { $0 != $1 }) / Double(first.pixels.count)
        #expect(share > 0.005 && share < 0.2)
    }

    @Test func tilesRestWhileSomebodyPaintsOnThem() {
        let editor = Editor(document: ProjectDocument(project: Waterside.project())), settings = CanvasSettings.shared, before = settings.movesTiles
        defer { settings.movesTiles = before }
        settings.movesTiles = true
        editor.change { $0.animate(Waterside.water, onSheet: 0, with: .flow) }
        func pictures() -> [UUID: [Int]] { editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: CGSize(width: 800, height: 600), isPreview: false).pictures }
        for mode in [EditorMode.model, .pixel, .rig, .animate, .export] {
            editor.mode = mode
            #expect(editor.movesTiles && pictures().count == 1, "\(mode)")
        }
        editor.mode = .pixel
        editor.pixels.paintsOnModel = true
        #expect(editor.movesTiles)
        editor.pixels.tool = .pencil
        #expect(!editor.movesTiles && pictures().isEmpty)
        editor.mode = .model
        settings.movesTiles = false
        #expect(!editor.movesTiles && pictures().isEmpty)
    }
}

/// Moving tiles in files, videos and sprites.
@MainActor
struct MovingExportTests {
    private func json(_ data: Data) throws -> (document: [String: Any], binary: Data) {
        func number(at offset: Int) -> Int { data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) } }
        let length = number(at: 12), document = try JSONSerialization.jsonObject(with: data[20..<20 + length])
        return (try #require(document as? [String: Any]), Data(data[(28 + length)...]))
    }

    private func floats(_ accessor: Int, _ file: (document: [String: Any], binary: Data)) throws -> [Float] {
        let accessors = try #require(file.document["accessors"] as? [[String: Any]]), views = try #require(file.document["bufferViews"] as? [[String: Any]])
        let view = views[try #require(accessors[accessor]["bufferView"] as? Int)]
        let start = view["byteOffset"] as? Int ?? 0, length = try #require(view["byteLength"] as? Int)
        return file.binary.withUnsafeBytes { bytes in (0..<length / 4).map { bytes.loadUnaligned(fromByteOffset: start + $0 * 4, as: Float.self) } }
    }

    @Test func everyMovingTileGetsAnAnimation() throws {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow, rate: 4)
        project.animate(Waterside.fire, onSheet: 0, with: .flicker)
        let sheet = project.sheets[0], tile = sheet.moving[0]
        // `EdgeTests` checks the pictures in files where the texture has another layout.
        let file = try json(GLBExporter.data(for: project, name: "Pond", options: ExportOptions(hasCleanEdges: false)))
        #expect(file.document["extensionsUsed"] as? [String] == ["KHR_texture_transform", "KHR_animation_pointer"])
        let materials = try #require(file.document["materials"] as? [[String: Any]])
        #expect(materials.map { $0["name"] as? String } == ["Tiles Motion", "Tiles", "Tiles Motion 2"] || materials.count == 3)
        let animations = try #require(file.document["animations"] as? [[String: Any]])
        #expect(animations.compactMap { $0["name"] as? String } == ["Tiles", "Tiles 2"])
        for animation in animations {
            #expect((animation["extras"] as? [String: Any])?["loop"] as? Bool == true)
            let channel = try #require((animation["channels"] as? [[String: Any]])?.first), sampler = try #require((animation["samplers"] as? [[String: Any]])?.first)
            let target = try #require(channel["target"] as? [String: Any])
            #expect(target["node"] == nil && target["path"] as? String == "pointer" && sampler["interpolation"] as? String == "STEP")
            let pointer = try #require(((target["extensions"] as? [String: Any])?["KHR_animation_pointer"] as? [String: Any])?["pointer"] as? String)
            // The place that the animation points to is there, and starts with the first picture.
            var place: Any = file.document
            for part in pointer.split(separator: "/") {
                if let index = Int(part) { place = try #require(place as? [Any])[index] } else { place = try #require((place as? [String: Any])?[String(part)]) }
            }
            #expect(place as? [Double] == [0, 0])
        }
        // The water shows picture after picture, each for a quarter of a second, and ends where it began.
        let water = try #require(animations.first { animation in
            let sampler = (animation["samplers"] as! [[String: Any]])[0]
            return (try? floats(sampler["input"] as! Int, file))?.last == 2
        })
        let sampler = try #require((water["samplers"] as? [[String: Any]])?.first)
        #expect(try floats(#require(sampler["input"] as? Int), file) == (0...8).map { Float($0) / 4 })
        let offsets = try floats(#require(sampler["output"] as? Int), file)
        for step in 0...8 {
            let place = tile.frames[step % 8]
            #expect(abs(offsets[step * 2] * Float(sheet.width) - Float(place.x - 48)) < 1e-3 && abs(offsets[step * 2 + 1] * Float(sheet.height) - Float(place.y)) < 1e-3)
        }
    }

    @Test func plainModelsStayPlain() throws {
        let project = Waterside.project()
        let before = try GLBExporter.data(for: project, name: "Pond", options: ExportOptions()), text = String(decoding: before, as: UTF8.self)
        #expect(!text.contains("KHR_") && !text.contains("animations"))
        // Something that moves on the sheet, but not on the model, changes nothing but the picture.
        var other = project
        other.play([PixelRect(x: 0, y: 192, width: 16, height: 16), PixelRect(x: 16, y: 192, width: 16, height: 16)], onSheet: 0)
        other.layers[0].mesh.removeFaces(Set(other.layers[0].mesh.faces.indices.filter { other.layers[0].mesh.faces[$0].uvBounds.min == SIMD2(0, 192) }))
        #expect(try !String(decoding: GLBExporter.data(for: other, name: "Pond", options: ExportOptions()), as: UTF8.self).contains("KHR_"))
        // Without animations, all pictures are there, and the first one shows.
        var moving = project, options = ExportOptions()
        moving.animate(Waterside.water, onSheet: 0, with: .flow)
        options.includesAnimations = false
        #expect(try !String(decoding: GLBExporter.data(for: moving, name: "Pond", options: options), as: UTF8.self).contains("KHR_"))
    }

    /// A fire whose first picture is solid and whose second one has holes needs a material that can show both.
    @Test func materialsSuitAllPictures() throws {
        var sheet = Sheet(name: "Light", width: 48, height: 16, tileSize: 16)
        for (index, color) in [RGBA.white, .clear, RGBA(r: 255, g: 255, b: 255, a: 100)].enumerated() { sheet.layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: color), x: index * 16, y: 0) }
        for (second, mode) in [(1, "MASK"), (2, "BLEND")] {
            var project = Project(layers: [ModelLayer(name: "Lamp")], sheets: [sheet], palette: [])
            project.layers[0].mesh.setFace([.zero, .right, .right + .up, .up], uv: Waterside.uv(PixelRect(x: 0, y: 0, width: 16, height: 16)), sheet: sheet.id)
            project.play([0, second].map { PixelRect(x: $0 * 16, y: 0, width: 16, height: 16) }, onSheet: 0)
            let file = try json(GLBExporter.data(for: project, name: "Lamp", options: ExportOptions()))
            #expect((file.document["materials"] as? [[String: Any]])?.compactMap { $0["alphaMode"] as? String } == [mode])
        }
    }

    // MARK: Pictures

    private func plan(_ kind: ExportKind, _ change: (inout Project) -> Void = { _ in }) -> RenderPlan {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        project.animate(Waterside.fire, onSheet: 0, with: .flicker)
        project.animate(Waterside.grass, onSheet: 0, with: .sway)
        change(&project)
        var plan = RenderPlan(kind: kind, settings: RenderSettings(), leader: project.activeObjectID, tiles: ShownTiles(project))
        for clip in project.clips { plan.clips[project.activeObjectID] = clip }
        return plan
    }

    /// Checks that everything is back at its start at the end, having gone on at an even pace.
    private func expectLoop(_ plan: RenderPlan, stepsPerRow count: Int, tolerance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        for (sheet, pictures) in plan.shot(0).pictures {
            #expect(pictures.allSatisfy { $0 == 0 }, sourceLocation: sourceLocation)
            for (index, tile) in plan.tiles.shown.enumerated() {
                let shown = (0..<count).map { plan.shot($0).pictures[sheet]![index] }
                let changes = zip(shown, shown.dropFirst() + [shown[0]]).count { $0 != $1 }
                let steps = zip(shown, shown.dropFirst() + [shown[0]]).map { ($1 - $0 + tile.count) % tile.count }
                #expect(steps.reduce(0, +) % tile.count == 0 && steps.max()! <= max(Int((tile.rate / plan.framesPerSecond).rounded(.up)) + 1, 1), sourceLocation: sourceLocation)
                let length = Double(count) / plan.framesPerSecond, rate = Double(steps.reduce(0, +)) / length
                #expect(changes > 0 && abs(rate / tile.rate - 1) < tolerance, "\(tile.motion!.rawValue) runs at \(rate) instead of \(tile.rate)", sourceLocation: sourceLocation)
            }
        }
    }

    @Test func videosRepeatWithoutASeam() {
        var plan = plan(.video)
        #expect(plan.isMoving && !plan.isTurning && plan.shot(5).turn == 0)
        #expect(Double(plan.count) / 30 >= 3 && Double(plan.count) / 30 <= 10)
        expectLoop(plan, stepsPerRow: plan.count, tolerance: 0.13)
        plan.settings.videoFormat = .gif
        #expect(Double(plan.count) / 25 < 6)
        expectLoop(plan, stepsPerRow: plan.count, tolerance: 0.2)
        // Around the model, it takes as long as somebody chose.
        plan.settings.videoFormat = .mp4
        plan.turnsClip = true
        plan.settings.turnSeconds = 6
        #expect(plan.count == 180 && plan.isTurning && abs(plan.shot(90).turn - .pi) < 1e-4)
        expectLoop(plan, stepsPerRow: plan.count, tolerance: 0.13)
    }

    @Test func tilesKeepUpWithAClip() {
        let plan = plan(.video) { project in
            var clip = Clip(name: "Turn", frameCount: 30, framesPerSecond: 12)
            clip.setPose(Pose(translation: SIMD3(0, 1, 0)), of: .layer(project.layers[0].id), at: 10)
            project.clips = [clip]
        }
        let seconds = Double(plan.count) / plan.framesPerSecond
        #expect(plan.clip != nil && abs((seconds / 2.5).rounded() * 2.5 - seconds) < 0.05)
        #expect(plan.shot(plan.count).frames == plan.shot(0).frames)
        expectLoop(plan, stepsPerRow: plan.count, tolerance: 0.13)
    }

    @Test func spritesShowTheMotion() {
        let plan = plan(.sprites)
        #expect(plan.spriteFrames == 8 && plan.spriteGrid == (8, 8) && plan.count == 64)
        let row = (0..<8).map { plan.shot($0).pictures.values.first! }
        #expect(Set(row.map(\.description)).count == 8 && row[0].allSatisfy { $0 == 0 })
        // Every direction shows the same moments.
        #expect((0..<8).allSatisfy { plan.shot(24 + $0).pictures.values.first! == row[$0] && abs(plan.shot(24 + $0).turn - 3 / 8 * 2 * .pi) < 1e-5 })
        // A still picture shows everything the way it was painted.
        #expect(self.plan(.picture).shot(0).pictures.isEmpty)
        #expect(!RenderPlan(kind: .sprites, settings: RenderSettings()).isMoving && RenderPlan(kind: .sprites, settings: RenderSettings()).spriteFrames == 1)
    }

    /// Water in a video looks the way it does on the canvas.
    @Test func picturesOfAPlanMove() throws {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        let plan = RenderPlan(kind: .video, settings: RenderSettings(), leader: project.activeObjectID, tiles: ShownTiles(project))
        func picture(_ index: Int) throws -> [RGBA] {
            var frame = Look.frame(project, Look.camera(project, pitch: 0.8))
            plan.apply(plan.shot(index), to: &frame)
            return try #require(Renderer.pictures?.picture(of: frame, width: 160, height: 120)).pixels
        }
        #expect(try picture(0) == picture(plan.count) && picture(0) != picture(plan.count / 2 + 2))
    }
}

/// Files that people get, from the first tap to the last picture.
@MainActor @Suite(.serialized)
struct MovingFileTests {
    private func export(_ kind: ExportKind, _ change: (ExportController) -> Void) async throws -> (data: Data, plan: RenderPlan) {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        let editor = Editor(document: ProjectDocument(project: project)), export = editor.export!
        editor.mode = .export
        export.render = RenderSettings()
        change(export)
        export.kind = kind
        export.place(CGRect(x: 40, y: 90, width: 560, height: 560), in: CGSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(450))
        let plan = export.plan
        export.start(named: "Water")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(export.editor.problem == nil)
        return (try Data(contentsOf: #require(export.sharedFile).url), plan)
    }

    @Test func waterFlowsInAGIF() async throws {
        let (data, plan) = try await export(.video) { ($0.render.videoFormat, $0.render.gifSide) = (.gif, 240) }
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == plan.count)
        let pictures = try (0..<plan.count).map { PixelImage(try #require(CGImageSourceCreateImageAtIndex(source, $0, nil))).pixels }
        // One round has eight pictures, and each of them stays for a while.
        #expect(Set(pictures).count == 8 && zip(pictures, pictures.dropFirst()).contains { $0 == $1 } && pictures.first != pictures.last)
    }

    @Test func waterFlowsInSprites() async throws {
        let (data, plan) = try await export(.sprites) { ($0.render.directions, $0.render.spriteFrames, $0.render.spriteSide) = (4, 8, 64) }
        let image = try #require(PixelImage(data: data))
        #expect(plan.spriteGrid == (8, 4) && image.width == 512 && image.height == 256)
        for row in 0..<4 {
            #expect(Set((0..<8).map { image.cropped(to: PixelRect(x: $0 * 64, y: row * 64, width: 64, height: 64)).pixels }).count == 8)
        }
    }
}

/// The gallery and the strip of pictures.
@MainActor
struct MovingEditorTests {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    private func editor() -> Editor {
        let editor = Editor(document: ProjectDocument(project: Waterside.project()))
        Self.editors.append(editor)
        return editor
    }

    private func moving(_ editor: Editor) -> [MovingTile] { editor.project.sheets[0].moving }

    @Test func tryingSeveralMotionsIsOneStep() throws {
        let editor = editor(), before = editor.project.sheets[0].composite.pixels
        editor.inOneStep {
            let trial = TileMotionTrial(editor, area: Waterside.water)!
            for motion in TileMotion.allCases {
                trial.choose(.ready(motion))
                #expect(moving(editor).count == 1 && moving(editor)[0].motion == motion && trial.choice == .ready(motion))
            }
            trial.choose(.ready(.flow))
            trial.flow = .down
            trial.speed = 0.5
            trial.finish()
        }
        #expect(moving(editor)[0].way == .down && moving(editor)[0].rate == 4 && editor.project.sheets[0].height == 512 + 16)
        editor.undo()
        #expect(moving(editor).isEmpty && editor.project.sheets[0].composite.pixels == before)
        editor.redo()
        #expect(moving(editor)[0].way == .down)
    }

    @Test func whoeverEndsWhereTheyBeganHasChangedNothing() {
        let editor = editor(), count = editor.changeCount
        editor.inOneStep {
            let trial = TileMotionTrial(editor, area: Waterside.water)!
            trial.choose(.ready(.flow))
            trial.choose(.none)
            trial.finish()
        }
        #expect(editor.changeCount == count && moving(editor).isEmpty)
        // Looking is no change either.
        let trial = TileMotionTrial(editor, area: Waterside.water)!
        trial.finish()
        #expect(editor.changeCount == count)
    }

    @Test func theGalleryKnowsWhatATileDoes() throws {
        let editor = editor()
        editor.change { $0.animate(Waterside.water, onSheet: 0, with: .flow, way: .up, rate: 16) }
        var trial = try #require(TileMotionTrial(editor, area: Waterside.water))
        #expect(trial.choice == .ready(.flow) && trial.flow == .up && trial.speed == 2 && trial.own == nil && trial.row.isEmpty)
        // Any of its pictures stands for the tile.
        trial = try #require(TileMotionTrial(editor, area: moving(editor)[0].area(of: 4)))
        #expect(trial.area == Waterside.water && trial.choice == .ready(.flow))
        // Every motion begins at its own speed, and comes back with the one that was chosen for it.
        trial.choose(.ready(.ripple))
        #expect(trial.speed == 1)
        trial.speed = 1.5
        trial.choose(.ready(.flow))
        #expect(trial.speed == 2 && trial.flow == .up)
        trial.choose(.ready(.ripple))
        #expect(trial.speed == 1.5)
        trial.finish()
    }

    @Test func tilesInARowTakeTurns() throws {
        let editor = editor(), row = PixelRect(x: 0, y: 384, width: 48, height: 16)
        editor.modeling.brush.area = PixelRect(x: 0, y: 24, width: 3, height: 1)
        let trial = try #require(TileMotionTrial(editor, area: row))
        #expect(trial.row.count == 3 && trial.choice == .none)
        trial.choose(.turns)
        #expect(trial.choice == .turns && moving(editor)[0].frames == [0, 16, 32].map { PixelPoint(x: $0, y: 384) } && moving(editor)[0].added.isEmpty)
        trial.swings = true
        trial.finish()
        // The first one stands for all of them now.
        #expect(editor.modeling.brush.area == PixelRect(x: 0, y: 24, width: 1, height: 1) && moving(editor)[0].swings && editor.project.sheets[0].height == 512)
        let again = try #require(TileMotionTrial(editor, area: PixelRect(x: 0, y: 384, width: 16, height: 16)))
        #expect(again.choice == .own && again.own != nil)
        again.choose(.none)
        again.finish()
        #expect(moving(editor).isEmpty && editor.project.sheets[0].composite.pixels == Sheet.tileSet.composite.pixels)
    }

    @Test func onlyRowsAreOfferedAsPictures() {
        let sheet = Sheet.tileSet
        func count(_ column: Int, _ row: Int, _ width: Int, _ height: Int) -> Int { sheet.row(in: PixelRect(x: column * 16, y: row * 16, width: width * 16, height: height * 16)).count }
        #expect(count(3, 0, 1, 1) == 0 && count(0, 3, 3, 3) == 0 && count(0, 24, 3, 1) == 3 && count(0, 16, 4, 2) == 4)
        // Top, side and bottom of a block are no pictures of one thing, but a long strip is.
        #expect(count(0, 0, 1, 3) == 0 && count(3, 3, 1, 5) == 5)
        // Tiles of the model that show them side by side have to stay the way they are.
        let editor = editor(), row = PixelRect(x: 0, y: 384, width: 48, height: 16)
        #expect(TileMotionTrial(editor, area: row)?.row.count == 3)
        editor.modeling.tool = .select
        editor.modeling.selection.faces = [0]
        #expect(editor.modeling.editsTexture && TileMotionTrial(editor, area: row)?.row.isEmpty == true)
    }

    @Test func drawnPicturesComeBackInTheGallery() throws {
        let editor = editor()
        var trial = try #require(TileMotionTrial(editor, area: Waterside.water))
        trial.draw()
        #expect(editor.mode == .pixel && moving(editor)[0].frames.count == 2 && moving(editor)[0].motion == nil)
        // The new picture is the one to draw on.
        #expect(editor.pixels.focusedPicture?.frame == 1)
        let own = moving(editor)
        trial = try #require(TileMotionTrial(editor, area: Waterside.water))
        #expect(trial.choice == .own)
        trial.choose(.ready(.ripple))
        trial.choose(.own)
        #expect(moving(editor) == own)
        trial.finish()
    }

    @Test func tilesInTheBrushStandForTheirPictures() {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        let sheet = project.sheets[0]
        #expect(sheet.rows == 33 && sheet.rowsToChoose == 32)
        #expect(sheet.tiles(chosenBy: PixelRect(x: 4, y: 32, width: 1, height: 1)) == PixelRect(x: 3, y: 0, width: 1, height: 1))
        #expect(sheet.tiles(chosenBy: PixelRect(x: 4, y: 0, width: 1, height: 1)) == PixelRect(x: 4, y: 0, width: 1, height: 1))
        // Whoever draws something else down there can choose it.
        project.sheets[0].layers[0].image[127, 520] = .black
        #expect(project.sheets[0].rowsToChoose == 33)
    }

    // MARK: Drawing

    /// The fire in focus, with a pencil in the hand.
    private func drawing() -> Editor {
        let editor = editor()
        editor.mode = .pixel
        editor.inOneStep { editor.change { $0.animate(Waterside.fire, onSheet: 0, with: .flicker) } }
        editor.pixels.focus(on: PixelPoint(x: 7, y: 21))
        (editor.pixels.tool, editor.pixels.color) = (.pencil, RGBA(r: 1, g: 2, b: 3, a: 255))
        return editor
    }

    private func dot(_ editor: Editor, at point: PixelPoint) {
        editor.inOneStep {
            editor.pixels.begin(at: point)
            editor.pixels.end()
        }
    }

    @Test func aStrokeOnTheTileReachesAllPictures() {
        let editor = drawing(), color = editor.pixels.color
        dot(editor, at: PixelPoint(x: Waterside.fire.x + 8, y: Waterside.fire.maxY - 1))
        let sheet = editor.project.sheets[0]
        #expect(sheet.moving[0].motion == .flicker && sheet.moving[0].frames.allSatisfy { sheet.composite[$0.x + 8, $0.y + 15] == color })
        editor.undo()
        #expect(editor.project.sheets[0].composite.pixels.allSatisfy { $0 != color } && moving(editor)[0].motion == .flicker)
    }

    @Test func aStrokeOnAPictureStaysThere() {
        let editor = drawing(), color = editor.pixels.color
        editor.pixels.show(picture: 3)
        let place = moving(editor)[0].frames[3]
        #expect(editor.pixels.focusedPicture?.frame == 3)
        dot(editor, at: PixelPoint(x: place.x + 8, y: place.y + 8))
        #expect(moving(editor)[0].motion == nil && editor.project.sheets[0].composite.pixels.count { $0 == color } == 1)
    }

    @Test func theStripChangesPicturesInSteps() {
        let editor = drawing(), pixels = editor.pixels!
        editor.inOneStep { pixels.duplicatePicture(0) }
        #expect(moving(editor)[0].frames.count == 9 && pixels.focusedPicture?.frame == 1 && moving(editor)[0].motion == nil)
        editor.inOneStep { pixels.movePicture(1, to: 5) }
        #expect(pixels.focusedPicture?.frame == 5)
        editor.inOneStep { pixels.deletePicture(5) }
        #expect(moving(editor)[0].frames.count == 8 && pixels.focusedPicture?.frame == 5)
        editor.inOneStep { pixels.deletePicture(0) }
        #expect(pixels.focusedPicture?.frame == 4 && moving(editor)[0].area == Waterside.fire)
        for _ in 0..<4 { editor.undo() }
        #expect(moving(editor)[0].motion == .flicker && moving(editor)[0].frames.count == 8)
        // Taking them away one after the other ends with a tile that stands still.
        for _ in 0..<7 { editor.inOneStep { pixels.deletePicture(1) } }
        #expect(moving(editor).isEmpty && pixels.focusedPicture == nil && pixels.focus == PixelPoint(x: 7, y: 21) && editor.project.sheets[0].height == 512)
    }

    /// Whatever takes a picture away while it is in focus leads back to the tile, and never to an empty place on the sheet.
    @Test func lostPicturesLeadHome() throws {
        let editor = drawing(), pixels = editor.pixels!, home = PixelPoint(x: 7, y: 21)
        pixels.show(picture: 5)
        editor.undo()
        #expect(moving(editor).isEmpty && pixels.focus == home)
        editor.redo()
        pixels.show(picture: 5)
        let trial = try #require(TileMotionTrial(editor, area: pixels.motionArea!))
        trial.choose(.ready(.pulse))
        #expect(pixels.focusedPicture?.frame == 5)
        trial.choose(.none)
        #expect(pixels.focus == home)
        trial.finish()
        editor.undo()
        // A new picture is gone as well when it is taken back.
        editor.inOneStep { pixels.duplicatePicture(0) }
        #expect(pixels.focusedPicture?.frame == 1)
        editor.undo()
        #expect(pixels.focus == home && pixels.focusedPicture?.frame == 0)
    }

    @Test func comingBackToTheSameMotionIsNoChange() throws {
        let editor = drawing(), count = editor.changeCount
        let trial = try #require(TileMotionTrial(editor, area: Waterside.fire))
        trial.choose(.ready(.sway))
        trial.choose(.ready(.flicker))
        trial.finish()
        #expect(editor.changeCount == count && moving(editor)[0].motion == .flicker)
    }

    /// In the strip, a picture that was dragged somewhere stays the same one, even when it was the first.
    @Test func picturesKeepTheirNames() {
        let editor = drawing(), pixels = editor.pixels!, names = PictureNames()
        func shown() -> [Int] { names.names(of: moving(editor)[0].frames) }
        let before = shown(), pictures = moving(editor)[0].areas.map(editor.project.sheets[0].composite.cropped)
        #expect(Set(before).count == 8)
        for (from, to) in [(0, 3), (5, 1), (2, 0), (7, 0)] {
            let last = shown()
            editor.inOneStep { pixels.movePicture(from, to: to) }
            names.move(from, to: to, among: moving(editor)[0].frames)
            #expect(shown()[to] == last[from])
        }
        // Every name still belongs to what was on its picture.
        let sheet = editor.project.sheets[0].composite
        for (index, name) in shown().enumerated() {
            #expect(sheet.cropped(to: moving(editor)[0].area(of: index)).pixels == pictures[before.firstIndex(of: name)!].pixels)
        }
        editor.inOneStep { pixels.duplicatePicture(2) }
        #expect(shown().count == 9 && Set(shown()).isSuperset(of: before) && !before.contains(shown()[3]))
    }

    @Test func theFirstTouchStopsThePictures() {
        let editor = drawing(), pixels = editor.pixels!, before = editor.project.sheets[0].composite.pixels
        pixels.playsPictures = true
        #expect((0..<20).contains { pixels.shownPicture(at: Double($0) / 10).shift != PixelPoint(x: 0, y: 0) })
        #expect(pixels.shownPicture(at: 0).ghost == PixelPoint(x: 0, y: 0))
        editor.inOneStep {
            pixels.begin(at: PixelPoint(x: Waterside.fire.x + 8, y: Waterside.fire.y + 8))
            pixels.move(to: PixelPoint(x: Waterside.fire.x + 2, y: Waterside.fire.y + 3))
            pixels.end()
        }
        #expect(!pixels.playsPictures && editor.project.sheets[0].composite.pixels == before)
        // While somebody draws, the picture before shines through. Before the first one comes the last one.
        let tile = moving(editor)[0], ghosts = pixels.showsGhosts
        defer { pixels.showsGhosts = ghosts }
        pixels.showsGhosts = true
        #expect(pixels.shownPicture(at: 3).ghost == PixelPoint(x: tile.frames[7].x - tile.frames[0].x, y: tile.frames[7].y - tile.frames[0].y))
        pixels.showsGhosts = false
        #expect(pixels.shownPicture(at: 3).ghost == PixelPoint(x: 0, y: 0))
        pixels.playsPictures = true
        pixels.leaveFocus()
        #expect(!pixels.playsPictures)
    }

    @Test func largerPicturesAreInFocusAsAWhole() {
        let editor = editor(), pixels = editor.pixels!, banner = PixelRect(x: 16, y: 320, width: 16, height: 32)
        editor.mode = .pixel
        editor.change { $0.animate(banner, onSheet: 0, with: .sway) }
        pixels.focus(on: PixelPoint(x: 1, y: 21))
        #expect(pixels.region(from: PixelPoint(x: 20, y: 330)).area == banner && pixels.motionArea == banner)
        pixels.step(x: 0, y: 1)
        #expect(pixels.focus == PixelPoint(x: 1, y: 22))
        pixels.step(x: 0, y: -1)
        #expect(pixels.focus == PixelPoint(x: 1, y: 21) && pixels.region(from: PixelPoint(x: 20, y: 330)).area == banner)
        // The mirror goes through the middle of the picture.
        pixels.sheetMirror.isOn = true
        pixels.sheetMirror.axes = [1]
        #expect(pixels.symmetry.copies(of: PixelPoint(x: 20, y: 320)) == [PixelPoint(x: 20, y: 320), PixelPoint(x: 20, y: 351)])
        #expect(pixels.mirrorLine(1)?.place == 320 + 352)
    }

    @Test func selectedTilesCanMove() {
        let editor = editor(), pixels = editor.pixels!
        #expect(pixels.motionArea == nil)
        editor.mode = .pixel
        pixels.lastTile = PixelPoint(x: 3, y: 0)
        #expect(pixels.motionArea == Waterside.water)
        // A finger does not have to be exact.
        pixels.selection = PixelMask(PixelRect(x: 2, y: 383, width: 44, height: 18))
        #expect(pixels.motionArea == PixelRect(x: 0, y: 384, width: 48, height: 16))
        pixels.selection = PixelMask(PixelRect(x: 7, y: 383, width: 44, height: 18))
        #expect(pixels.motionArea == Waterside.water)
    }

    /// Whatever tool somebody chooses a tile with, it is the one that moves.
    @Test func everyWayToChooseATileCounts() {
        let editor = editor(), pixels = editor.pixels!
        editor.mode = .pixel
        func drag(_ tool: PixelTool, _ places: [(Int, Int)]) {
            pixels.tool = tool
            pixels.deselect()
            pixels.begin(at: PixelPoint(x: places[0].0, y: places[0].1), isTap: places.count == 1)
            for (x, y) in places.dropFirst() { pixels.move(to: PixelPoint(x: x, y: y)) }
            pixels.end()
        }
        drag(.select, [(50, 3)])
        #expect(pixels.selection?.bounds == Waterside.water && pixels.motionArea == Waterside.water)
        drag(.select, [(110, 334), (129, 354)])
        #expect(pixels.motionArea == Waterside.fire)
        drag(.select, [(4, 196), (9, 199)])
        #expect(pixels.motionArea == Waterside.grass)
        drag(.lasso, [(114, 306), (126, 307), (120, 317), (114, 312)])
        #expect(pixels.motionArea == Waterside.reeds)
        drag(.wand, [(52, 6)])
        #expect(pixels.selection != nil && pixels.motionArea == Waterside.water)
        // Without the selection, it is still the last one.
        pixels.deselect()
        #expect(pixels.motionArea == Waterside.water)
        // A tile that is picked next to several selected ones counts instead of them, until something else is selected.
        let row = PixelRect(x: 0, y: 384, width: 48, height: 16)
        pixels.selection = PixelMask(row)
        #expect(pixels.motionArea == row)
        pixels.pick(PixelPoint(x: 7, y: 21))
        #expect(pixels.motionArea == Waterside.fire && pixels.selection != nil)
        pixels.selection = PixelMask(row)
        #expect(pixels.motionArea == row)
    }

    /// The Tiles panel in Model mode and the sheet in Pixel mode mean the same tile.
    @Test func theTileFromModelModeIsChosenInPixelMode() throws {
        let editor = editor(), pixels = editor.pixels!, modeling = editor.modeling!
        func go() {
            editor.mode = .model
            editor.mode = .pixel
        }
        modeling.brush.area = PixelRect(x: 7, y: 21, width: 1, height: 1)
        go()
        #expect(pixels.motionArea == Waterside.fire)
        // Whoever picks another one here finds it again after a look at the model.
        pixels.pick(PixelPoint(x: 0, y: 12))
        go()
        #expect(pixels.motionArea == Waterside.grass)
        modeling.brush.area = PixelRect(x: 7, y: 19, width: 1, height: 1)
        go()
        #expect(pixels.motionArea == Waterside.reeds)
        // What selected tiles show comes before the tile for the next ones.
        editor.mode = .model
        let mesh = editor.activeLayer!.mesh, face = try #require(mesh.faces.firstIndex { $0.pixelArea == Waterside.water })
        modeling.tool = .select
        modeling.select(faces: [face])
        go()
        #expect(pixels.motionArea == Waterside.water)
    }

    /// While the model is in front, the last tile that was touched there counts, whatever is in focus on the sheet.
    @Test func tilesOnTheModelCanMoveToo() throws {
        let editor = editor(), pixels = editor.pixels!, size = CGSize(width: 1000, height: 800)
        editor.mode = .pixel
        pixels.focus(on: PixelPoint(x: 7, y: 21))
        #expect(pixels.motionArea == Waterside.fire)
        pixels.paintsOnModel = true
        editor.camera = OrbitCamera(target: SIMD3(-1, 0, 0), yaw: 0, pitch: 1.2, distance: 9)
        let place = try #require(editor.camera.project(SIMD3(-1.5, -0.1, 0.5), in: size))
        pixels.tap(CanvasTouch(location: place, size: size, camera: editor.camera))
        #expect(pixels.motionArea == Waterside.water && pixels.markedTile == PixelPoint(x: 3, y: 0))
        pixels.paintsOnModel = false
        #expect(pixels.motionArea == Waterside.fire)
    }

    // MARK: Painting on the model

    /// Pictures that somebody drew all get what is painted on the model.
    @Test func paintingOnTheModelReachesEveryPicture() throws {
        var project = Waterside.project()
        project.addPictures(to: Waterside.water, onSheet: 0)
        let face = try #require(project.layers[0].mesh.faces.firstIndex { $0.uvBounds.min == SIMD2(48, 0) && $0.uvBounds.max == SIMD2(64, 16) })
        let id = FaceID(layer: project.layers[0].id, face: face), sheet = project.sheets[0], color = RGBA(r: 1, g: 2, b: 3, a: 255)
        var stroke = SurfaceStroke(project, ink: Ink(effect: .color(color)), pixelLayers: [sheet.id: sheet.layers[0].id])
        stroke.paint(FacePixels(faces: [id], points: [id: [PixelPoint(x: 50, y: 4)]]))
        let second = sheet.moving[0].frames[1]
        #expect(stroke.project.sheets[0].composite[50, 4] == color && stroke.project.sheets[0].composite[second.x + 2, second.y + 4] == color)
        // A tile of its own brings pictures of its own, and nothing else changes.
        let unique = stroke.withUniqueTiles()
        #expect(unique.sheets[0].moving.count == 2 && unique.sheets[0].composite[50, 4] != color)
        let copy = unique.sheets[0].moving[1], picture = unique.sheets[0].composite
        #expect(copy.frames.allSatisfy { picture[$0.x + 2, $0.y + 4] == color } && unique.layers[0].mesh.faces[face].uvBounds.min == SIMD2(Float(copy.area.x), Float(copy.area.y)))
        // Ready made pictures follow later, when the stroke has ended.
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        var other = SurfaceStroke(project, ink: Ink(effect: .color(color)), pixelLayers: [sheet.id: sheet.layers[0].id])
        other.paint(FacePixels(faces: [id], points: [id: [PixelPoint(x: 50, y: 4)]]))
        #expect(other.project.sheets[0].composite.pixels.count { $0 == color } == 1)
        var next = other.project
        next.updatePictures(since: project)
        #expect(next.sheets[0].composite.pixels.count { $0 == color } == 8)
        // Those of a copy do the same, and the tile that it comes from stays as it is.
        next = other.withUniqueTiles()
        next.updatePictures(since: project)
        let own = next.sheets[0].moving[1], image = next.sheets[0].composite
        #expect(own.motion == .flow && image.pixels.count { $0 == color } == 8)
        #expect(own.areas.allSatisfy { image.cropped(to: $0).pixels.contains(color) })
    }

    /// A tap may reach other pixels in every picture. A tile of its own gets exactly the same.
    @Test func everyPictureKeepsItsOwnPixels() throws {
        var project = Waterside.project()
        project.addPictures(to: Waterside.water, onSheet: 0)
        let face = try #require(project.layers[0].mesh.faces.firstIndex { $0.uvBounds.min == SIMD2(48, 0) && $0.uvBounds.max == SIMD2(64, 16) })
        let id = FaceID(layer: project.layers[0].id, face: face), sheet = project.sheets[0], tile = sheet.moving[0], color = RGBA(r: 1, g: 2, b: 3, a: 255)
        var stroke = SurfaceStroke(project, ink: Ink(effect: .color(color)), pixelLayers: [sheet.id: sheet.layers[0].id])
        stroke.paint(FacePixels(faces: [id], points: [id: [PixelPoint(x: 50, y: 4)]]), onAllPictures: false)
        stroke.paint([PixelPoint(x: tile.frames[1].x + 7, y: tile.frames[1].y + 9)], onPicture: 1, of: id)
        func places(_ project: Project, _ tile: MovingTile) -> [[PixelPoint]] {
            tile.areas.map { area in
                let image = project.sheets[0].composite.cropped(to: area)
                return image.pixels.indices.filter { image.pixels[$0] == color }.map { PixelPoint(x: $0 % area.width, y: $0 / area.width) }
            }
        }
        let expected = [[PixelPoint(x: 2, y: 4)], [PixelPoint(x: 7, y: 9)]] + tile.frames.dropFirst(2).map { _ in [] }
        #expect(places(stroke.project, tile) == expected)
        let unique = stroke.withUniqueTiles()
        #expect(places(unique, unique.sheets[0].moving[1]) == expected && places(unique, unique.sheets[0].moving[0]).allSatisfy(\.isEmpty))
    }
}

/// Pictures of a moving tile on the flat sheet.
@MainActor
struct MovingPlaceTests {
    private let editor: Editor
    private let view: PixelCanvasView
    private var pixels: PixelController { editor.pixels }

    init() {
        editor = Editor(document: ProjectDocument(project: Waterside.project()))
        editor.mode = .pixel
        editor.change { $0.animate(Waterside.fire, onSheet: 0, with: .flicker) }
        view = PixelCanvasView(editor: editor)
        view.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        view.draw(in: view)
    }

    /// Where the picture in focus is on screen.
    private var place: [CGFloat] {
        let area = view.rect(editor.project.sheets[0].workArea(ofTile: pixels.focus!))
        return [area.minX, area.minY, area.width].map { ($0 * 10).rounded() / 10 }
    }

    @Test func everyPictureShowsInTheSamePlace() {
        let whole = view.offset
        pixels.focus(on: PixelPoint(x: 7, y: 21))
        view.draw(in: view)
        let first = place
        for frame in [3, 1, 7] {
            pixels.show(picture: frame)
            view.draw(in: view)
            #expect(place == first && view.wayHome != .zero)
        }
        // It stays there after somebody has moved it, and new pictures come up there too.
        view.zoom(by: 1.7, at: CGPoint(x: 420, y: 300))
        view.pan(by: CGPoint(x: 31, y: -12))
        view.draw(in: view)
        let moved = place
        #expect(moved != first)
        pixels.show(picture: 0)
        view.draw(in: view)
        #expect(place == moved && view.wayHome == .zero)
        pixels.duplicatePicture(0)
        view.draw(in: view)
        #expect(place == moved && pixels.focusedPicture?.frame == 1)
        pixels.deletePicture(1)
        view.draw(in: view)
        #expect(place == moved)
        // The way back leads to the whole sheet, wherever the picture was.
        pixels.show(picture: 5)
        view.draw(in: view)
        pixels.leaveFocus()
        view.draw(in: view)
        #expect(view.wayHome == .zero && abs(view.offset.x - whole.x) < 0.1 && abs(view.offset.y - whole.y) < 0.1)
    }

    @Test func picturesHaveTheNeighborsOfTheirTile() {
        pixels.focus(on: PixelPoint(x: 7, y: 21))
        pixels.show(picture: 4)
        #expect(pixels.focus!.y > 21 && !pixels.canStep(x: 1, y: 0))
        pixels.step(x: -1, y: 0)
        #expect(pixels.focus == PixelPoint(x: 6, y: 21))
    }

    /// Adding the first picture gives the strip its room, and the sheet more rows.
    @Test func theTileMakesRoomForTheStrip() {
        pixels.focus(on: PixelPoint(x: 0, y: 12))
        view.draw(in: view)
        let before = place
        editor.change { $0.animate(Waterside.grass, onSheet: 0, with: .sway) }
        view.draw(in: view)
        let strip = view.bounds.maxY - 86 - PictureStrip.height - PictureStrip.gap, area = view.rect(Waterside.grass)
        #expect(place != before && area.maxY + 34 + 22 < strip)
        // A tile that somebody has moved keeps the size they gave it.
        editor.change { $0.settle(Waterside.grass, onSheet: 0) }
        view.draw(in: view)
        view.zoom(by: 0.8, at: CGPoint(x: 420, y: 300))
        let width = view.rect(Waterside.grass).width
        editor.change { $0.animate(Waterside.grass, onSheet: 0, with: .sway) }
        view.draw(in: view)
        #expect(abs(view.rect(Waterside.grass).width - width) < 0.01)
    }

    // MARK: Drawing

    /// Draws the sheet without a window, ten pixels wide for every pixel of it.
    private func picture(_ sheet: Sheet, focus: PixelRect, _ shown: ShownPicture) throws -> PixelImage {
        let renderer = try #require(SheetRenderer()), size = 480
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: SheetRenderer.colorFormat, width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try #require(renderer.device.makeTexture(descriptor: descriptor)), pass = MTLRenderPassDescriptor()
        (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (target, .clear, .store)
        let commands = try #require(renderer.device.makeCommandQueue()?.makeCommandBuffer()), encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        renderer.update(sheet)
        // The picture in focus is in the middle.
        let offset = CGPoint(x: 160 - focus.x * 10, y: 160 - focus.y * 10)
        renderer.encode(SheetScene(
            sheet: sheet, offset: offset, scale: 10, focus: focus, dimming: 0, repeating: 0, barHeight: 0, showsGrid: false, showsFrame: false,
            picture: shown, traits: UITraitCollection(userInterfaceStyle: .light)), pointScale: 1, into: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [RGBA](repeating: .clear, count: size * size)
        pixels.withUnsafeMutableBytes { target.getBytes($0.baseAddress!, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0) }
        return PixelImage(width: size, height: size, pixels: pixels.map { RGBA(r: $0.b, g: $0.g, b: $0.r, a: $0.a) })
    }

    @Test func theSheetAroundAPictureIsTheOneAroundItsTile() throws {
        let red = RGBA(r: 220, g: 30, b: 30, a: 255), blue = RGBA(r: 30, g: 60, b: 220, a: 255), green = RGBA(r: 20, g: 160, b: 60, a: 255), gray = RGBA(r: 90, g: 90, b: 90, a: 255)
        var sheet = Sheet(name: "", width: 80, height: 80, tileSize: 16)
        func fill(_ column: Int, _ row: Int, _ color: RGBA) { sheet.layers[0].image.stamp(PixelImage(width: 16, height: 16, fill: color), x: column * 16, y: row * 16) }
        // The tile and its neighbors on the right and below, and then a picture of it with others.
        fill(0, 0, red); fill(1, 0, green); fill(0, 1, green)
        fill(3, 3, blue); fill(4, 3, gray); fill(3, 4, gray)
        let picture = PixelRect(x: 48, y: 48, width: 16, height: 16), home = PixelPoint(x: -48, y: -48)
        var image = try self.picture(sheet, focus: picture, ShownPicture(home: home))
        #expect(image[240, 240] == blue && image[360, 240] == green && image[240, 360] == green)
        // Left of the tile, the sheet ends.
        #expect(image[100, 240] == image[100, 100] && image[100, 240] != gray)
        image = try self.picture(sheet, focus: picture, ShownPicture(shift: home, home: home))
        #expect(image[240, 240] == red && image[360, 240] == green)
        // The one before is faint behind clear pixels, and even fainter on others.
        image = try self.picture(sheet, focus: picture, ShownPicture(ghost: home, home: home))
        #expect(image[240, 240] != blue && image[240, 240].b > 150 && image[240, 240].r < 100)
        sheet.layers[0].image.clear(picture)
        image = try self.picture(sheet, focus: picture, ShownPicture(home: home))
        let empty = image[240, 240]
        image = try self.picture(sheet, focus: picture, ShownPicture(ghost: home, home: home))
        #expect(empty.r == empty.g && image[240, 240].r > image[240, 240].g + 30 && image[240, 240].g > 120)
    }
}

/// Moving tiles together with everything else that objects can do.
@MainActor
struct MovingObjectTests {
    /// The waterside with an exact collision around it.
    private func withCollision() -> Project {
        var project = Waterside.project()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        var layer = ModelLayer(name: "Collision")
        layer.mesh = project.activeObject.collisionMesh(.exact, sheets: project.sheets)
        layer.collision = Collision()
        project.layers.append(layer)
        return project
    }

    /// Nobody sees a collision, so nothing has to move for it.
    @Test func collisionsNeverMove() throws {
        var project = withCollision()
        #expect(ShownTiles(project).shown.count == 1)
        let renderer = try #require(Renderer.pictures)
        _ = renderer.picture(of: Look.frame(project, Look.camera(project)), width: 64, height: 64)
        #expect(renderer.movingTiles.count == 1)
        project.layers[0].isVisible = false
        _ = renderer.picture(of: Look.frame(project, OrbitCamera()), width: 64, height: 64)
        #expect(ShownTiles(project).isEmpty && renderer.movingTiles.isEmpty)
        let plan = RenderPlan(kind: .video, settings: RenderSettings(), leader: project.activeObjectID, tiles: ShownTiles(project))
        #expect(!plan.isMoving && plan.isTurning && plan.count == Int(plan.settings.turnSeconds * 30))
        // Taking the water off the model leaves nothing on the sheet that anybody uses.
        project.layers.remove(at: 0)
        #expect(project.usedTiles(of: project.sheets[0]).isEmpty)
    }

    @Test func filesWithCollisionsKeepTheMotion() throws {
        let project = withCollision()
        var options = ExportOptions()
        options.collisions = .godot
        let scene = try ExportScene(project, options: options, rotation: .quaternion)
        #expect(!scene.colliders.isEmpty && scene.motions.count == 1 && scene.motions[0].materials.count == 1)
        var hidden = project
        hidden.layers[0].isVisible = false
        #expect(try ExportScene(hidden, options: options, rotation: .quaternion).motions.isEmpty)
    }

    /// Both copies show the same tiles of the same sheet, so they move together, and a tile of its own moves on both.
    @Test func linkedCopiesMoveTogether() throws {
        let editor = Editor(document: ProjectDocument(project: Waterside.project()))
        editor.inOneStep { editor.change { _ = $0.addLinkedCopy(of: $0.activeObjectID, named: "Copy") } }
        editor.inOneStep { editor.change { $0.animate(Waterside.water, onSheet: 0, with: .flow) } }
        let water = try #require(editor.project.objects[0].layers[0].mesh.faces.firstIndex { $0.uvBounds.min == SIMD2(48, 0) && $0.uvBounds.max == SIMD2(64, 16) })
        let id = FaceID(layer: editor.project.objects[0].layers[0].id, face: water)
        var place: PixelPoint?
        editor.inOneStep { editor.change { place = $0.makeUnique(id) } }
        let sheet = editor.project.sheets[0]
        #expect(place != nil && sheet.moving.count == 2 && sheet.moving[1].motion == .flow)
        for object in editor.project.objects {
            #expect(object.layers[0].mesh.faces[water].uvBounds.min == SIMD2(Float(sheet.moving[1].area.x), Float(sheet.moving[1].area.y)))
        }
        #expect(ShownTiles(editor.project).shown.count == 2)
        // Drawing on the tile reaches its pictures, whichever copy it was drawn on.
        editor.inOneStep { editor.change { $0.sheets[0].layers[0].image[sheet.moving[1].area.x + 1, sheet.moving[1].area.y + 1] = RGBA(r: 1, g: 2, b: 3, a: 255) } }
        let after = editor.project.sheets[0], picture = after.composite
        #expect(after.moving[1].motion == .flow && after.moving[1].areas.allSatisfy { area in picture.cropped(to: area).pixels.contains(RGBA(r: 1, g: 2, b: 3, a: 255)) })
        for _ in 0..<4 { editor.undo() }
        #expect(editor.project.sheets[0].moving.isEmpty && editor.project.objects.count == 1)
    }

    /// Sheets from the library bring their motion along, but only once.
    @Test func sheetsFromElsewhereKeepMoving() {
        var file = Waterside.project()
        file.animate(Waterside.water, onSheet: 0, with: .flow)
        file.animate(Waterside.fire, onSheet: 0, with: .flicker)
        var project = Project.starter()
        for _ in 0..<3 { for object in project.adoptObjects(of: file) { project.add(object) } }
        #expect(project.sheets.count == 2 && project.sheets[1].moving.count == 2 && project.sheets[1].ownHeight == 512)
        #expect(ShownTiles(project).shown.count == 2)
        // The same tiles at another speed are another sheet.
        file.sheets[0].moving[0].rate = 3
        for object in project.adoptObjects(of: file) { project.add(object) }
        #expect(project.sheets.count == 3 && ShownTiles(project).shown.count == 4)
    }

    /// Something that is about to be placed moves in the hand already.
    @Test func previewsMoveToo() throws {
        var file = Waterside.project()
        file.animate(Waterside.water, onSheet: 0, with: .flow)
        let editor = Editor(document: ProjectDocument(project: .starter())), settings = CanvasSettings.shared, before = settings.movesTiles
        defer { settings.movesTiles = before }
        settings.movesTiles = true
        editor.placing = PlacingPreview(mesh: file.layers[0].mesh, sheets: file.sheets)
        let frame = editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: CGSize(width: 800, height: 600), isPreview: false)
        #expect(frame.pictures[file.sheets[0].id]?.count == 1)
    }
}
