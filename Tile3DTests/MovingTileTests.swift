import Foundation
import simd
import Testing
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
