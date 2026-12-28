import Observation
import SwiftUI
import simd

/// What somebody has chosen for one side of a body.
nonisolated enum ViewSource: Sendable {
    /// Some pixels of a sheet that is in the project.
    case tiles(Sheet, PixelRect)
    /// A picture from elsewhere.
    case picture(PixelImage)
}

/// A picture from elsewhere, which can have any size.
nonisolated struct LoosePicture: Sendable {
    /// The way it was drawn, or with as many pixels as suit a body when it was not drawn with any.
    let image: PixelImage
    /// The way it came, for somebody who wants another number of pixels. Nil when it is pixel art, and as large as it was drawn.
    private let original: PixelImage?

    /// Whatever is larger in pixels has nothing to do with pixel art any more.
    static let largest = 256
    /// How many pixels the longer side of a photo gets.
    private static let forPhotos = 48

    init(_ picture: PixelImage) {
        let real = picture.withRealPixels
        image = real.width < picture.width || real.hasHardPixels || max(real.width, real.height) <= 128 ? real.pixelated(to: Self.largest) : real.pixelated(to: Self.forPhotos)
        original = image.width < picture.width || max(picture.width, picture.height) > 16 && !picture.hasHardPixels ? picture.halved(below: 8 * Self.largest) : nil
    }

    /// Unpacks a picture in the background, because a photo takes a while.
    @concurrent static func read(_ data: Data?) async -> LoosePicture? { data.flatMap(PixelImage.init(data:)).map(LoosePicture.init) }

    /// How many pixels the longer side can have. Nil when there is nothing to choose.
    var choices: ClosedRange<Int>? { original.map { 8...max(min(max($0.width, $0.height), Self.largest), 8) } }
    /// How many it has as long as nobody says so.
    var count: Int { max(image.width, image.height) }

    func image(with count: Int?) -> PixelImage { count == nil || count == self.count ? image : original?.pixelated(to: count!) ?? image }
}

/// Everything that comes out of pictures from several sides.
nonisolated struct CarvedModel: Sendable {
    let revision = Revision()
    /// All sheets that it shows. Pictures from elsewhere share one.
    private(set) var sheets: [Sheet] = []
    private(set) var views: [ViewSide: ThingView] = [:]
    /// The cells that it is made of. Nil until there is a view, and for something with slopes.
    private(set) var body: CarvedBody?
    /// How deep it is at most, in pixels, when that is not known from any picture. Nil with more than one view.
    private(set) var depth: Int?
    private(set) var mesh = Mesh()
    /// The sides whose picture is plain around the thing, and whether that is left out.
    private(set) var backgrounds: [ViewSide: Bool] = [:]
    /// The pixels of each view that did not get into the body.
    private var missing: [ViewSide: PixelMask] = [:]

    init() {}

    /// `turned` tells which pictures show front and back the other way around, and `cutOut` which ones lose a plain background, as far as anybody has said
    /// so. A single picture gets its depth from the options.
    init(_ sources: [ViewSide: ViewSource], turned: [ViewSide: Bool], cutOut: [ViewSide: Bool] = [:], depth options: BodyDepth = BodyDepth(), pixelsPerUnit: Int) {
        var pictures: [(side: ViewSide, image: PixelImage)] = []
        for side in ViewSide.allCases {
            let background = sources[side]?.background
            if let background { backgrounds[side] = cutOut[side] ?? background.isLikely }
            let isCutOut = backgrounds[side] == true
            switch sources[side] {
            case .tiles(let sheet, let area):
                // The sheet stays as it is, because the project may show the same tiles elsewhere.
                views[side] = ThingView(area, of: sheet, only: isCutOut ? background?.thing(in: area) : nil)
                if !sheets.contains(where: { $0.id == sheet.id }) { sheets.append(sheet) }
            case .picture(let image): pictures.append((side, isCutOut ? background?.cut(from: image) ?? image : image))
            case nil: break
            }
        }
        if !pictures.isEmpty {
            let (sheet, places) = Sheet.collecting(pictures.map(\.image), name: String(localized: "Views"))
            sheets.append(sheet)
            for (picture, place) in zip(pictures, places) { views[picture.side] = ThingView(place, of: sheet) }
        }
        for (side, isTurned) in turned { views[side]?.isTurned = isTurned }
        if turned[.top] == nil, let side = ridge(.side), let above = ridge(.top) { views[.top]?.isTurned = Self.isTurned(above, beside: side) }
        if views.count == 1, let (side, view) = views.first, let sheet = sheets.first(where: { $0.id == view.sheet }) {
            let field = DepthField(view.parts.map { $0 > 0 }, width: view.area.width, brightness: options.relief > 0 ? Self.brightness(of: view, on: sheet) : [], options: options)
            depth = field.depth
            if options.isSmooth {
                mesh = field.mesh(of: view, from: side, pixelsPerUnit: pixelsPerUnit, outline: SoftOutline(view.parts.map { $0 > 0 }, width: view.area.width))
            } else {
                let body = CarvedBody(view, from: side, field)
                self.body = body
                mesh = body.mesh(pixelsPerUnit: pixelsPerUnit)
            }
            // Nobody knows before how far down something goes that was only seen from above. It stands on the floor like everything else.
            if side == .top, let low = mesh.bounds?.min.y { mesh.updateVertices(mesh.vertices.indices) { $1.position.y -= low } }
            return
        }
        body = CarvedBody(views)
        guard let body else { return }
        mesh = body.mesh(pixelsPerUnit: pixelsPerUnit, isSmooth: options.isSmooth)
        for side in views.keys { missing[side] = body.missing(from: side) }
    }

    /// How bright every pixel is, from 0 for the darkest one of the picture to 1.
    private static func brightness(of view: ThingView, on sheet: Sheet) -> [Float] {
        let image = sheet.composite.cropped(to: view.area), values = image.pixels.map { Float($0.r) * 0.299 + Float($0.g) * 0.587 + Float($0.b) * 0.114 }
        let seen = zip(values, view.parts).filter { $1 > 0 }.map(\.0), low = seen.min() ?? 0, range = (seen.max() ?? 0) - low
        return values.map { range > 0 ? ($0 - low) / range : 1 }
    }

    /// The colors on top of something from its back to its front, as far as a picture from the side or from above knows them.
    private func ridge(_ side: ViewSide) -> [SIMD3<Float>?]? {
        guard let view = views[side], let image = sheets.first(where: { $0.id == view.sheet })?.composite.cropped(to: view.area) else { return nil }
        let colors = (0..<(side == .side ? image.width : image.height)).map { place -> SIMD3<Float>? in
            let line = side == .side ? (0..<image.height).map { $0 * image.width + place } : (0..<image.width).map { place * image.width + $0 }
            let solid = line.filter { view.parts[$0] > 0 }.map { image.pixels[$0] }
            // From the side, only the highest pixel can be seen from above as well.
            let seen = side == .side ? Array(solid.prefix(1)) : solid
            return seen.isEmpty ? nil : seen.reduce(.zero) { $0 + $1.vector.xyz } / Float(seen.count)
        }
        return view.isTurned ? colors.reversed() : colors
    }

    /// Somebody seen from above may look up or down on the picture. As long as nobody says so, the colors tell. Down it is when there is no
    /// difference.
    private static func isTurned(_ above: [SIMD3<Float>?], beside side: [SIMD3<Float>?]) -> Bool {
        let count = min(above.count, side.count), first = side.dropFirst((side.count - count) / 2).prefix(count), second = above.dropFirst((above.count - count) / 2).prefix(count)
        func gap(_ other: some Sequence<SIMD3<Float>?>) -> Float { zip(first, other).reduce(0) { sum, pair in pair.0.flatMap { a in pair.1.map { sum + simd_distance(a, $0) } } ?? sum } }
        return gap(second.reversed()) < gap(second) * 0.9
    }

    /// `counts` has the pixels on the longer side of some pictures, for those that somebody wants to have more or fewer.
    @concurrent static func made(
        of tiles: [ViewSide: ViewSource], and pictures: [ViewSide: LoosePicture], counts: [ViewSide: Int], turned: [ViewSide: Bool], cutOut: [ViewSide: Bool], depth: BodyDepth, pixelsPerUnit: Int
    ) async -> CarvedModel {
        let loose = Dictionary(uniqueKeysWithValues: pictures.map { ($0, ViewSource.picture($1.image(with: counts[$0]))) })
        return CarvedModel(tiles.merging(loose) { $1 }, turned: turned, cutOut: cutOut, depth: depth, pixelsPerUnit: pixelsPerUnit)
    }

    /// What a view shows. Whatever the body does not have of it is red, unless it is only the background.
    func picture(of side: ViewSide, opacity: UInt8 = 255) -> PixelImage? {
        guard let view = views[side], let sheet = sheets.first(where: { $0.id == view.sheet }) else { return nil }
        var image = sheet.composite.cropped(to: view.area)
        let missing = missing[side], isCutOut = backgrounds[side] == true
        image.edit { pixels in
            if isCutOut { for index in pixels.indices where view.parts[index] == 0 { pixels[index] = .clear } }
            for index in pixels.indices where pixels[index].a > 0 {
                if missing?.contains(view.area.x + index % view.area.width, view.area.y + index / view.area.width) == true {
                    pixels[index] = pixels[index].mixed(with: RGBA(r: 255, g: 40, b: 50, a: 255), 0.75)
                    pixels[index].a = max(opacity, 200)
                } else {
                    pixels[index].a = opacity
                }
            }
        }
        return image
    }

    /// Where a view belongs, in pixels from the middle of the floor.
    func place(of side: ViewSide) -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
        if let body { return body.place(of: side) }
        return views[side].map { view in
            let (width, height) = (Float(view.area.width), Float(view.area.height)), (left, back) = ((width / 2).rounded(.down), (height / 2).rounded(.down))
            return switch side {
            case .front: (SIMD3(-left, 0, 0), SIMD3(width - left, height, 0))
            case .side: (SIMD3(0, 0, -left), SIMD3(0, height, width - left))
            case .top: (SIMD3(-left, 0, -back), SIMD3(width - left, 0, height - back))
            }
        }
    }

    /// How much room the pictures need around the middle of the floor, in pixels.
    var extent: SIMD3<Float> {
        let known = ViewSide.allCases.compactMap(place).reduce(SIMD3<Float>.zero) { simd_max($0, simd_max(simd_abs($1.low), simd_abs($1.high)) * SIMD3(2, 1, 2)) }
        // The room stays the same while somebody tries out how deep something should be that was only seen from the front.
        return known.replacing(with: known.max() > 0 ? max(known.max(), Float(depth ?? 0)) : 16, where: known .== 0)
    }
}

/// The pictures that somebody has chosen so far.
@Observable
final class ViewsDraft {
    /// The side that the next picture is for.
    var side = ViewSide.front
    private(set) var tiles: [ViewSide: ViewSource] = [:]
    private var pictures: [ViewSide: LoosePicture] = [:]
    /// What comes out of them. It takes a moment to follow.
    private(set) var model = CarvedModel()
    /// How a single picture gets its depth.
    var depth: BodyDepth {
        didSet {
            guard depth != oldValue else { return }
            chosen = (depth, pixels)
            update()
        }
    }
    private var turned: [ViewSide: Bool] = [:]
    private var cutOut: [ViewSide: Bool] = [:]
    private var counts: [ViewSide: Int] = [:]
    /// What somebody has said about the depth, and how many pixels there were.
    @ObservationIgnored private var chosen: (depth: BodyDepth, pixels: Int?)
    @ObservationIgnored private let pixelsPerUnit: Int
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isBehind = false

    init(pixelsPerUnit: Int, depth: BodyDepth = BodyDepth()) { (self.pixelsPerUnit, self.depth, chosen) = (pixelsPerUnit, depth, (depth, nil)) }

    /// The size of the only picture that shows anything. As long as there is no other one, its depth has to come from somebody.
    var single: PixelSize? { model.views.count == 1 ? model.views.values.first.map { PixelSize(width: $0.area.width, height: $0.area.height) } : nil }

    /// Unpacks a picture that somebody works with as it is, with its real pixels when it was enlarged.
    @concurrent static func picture(in data: Data?) async -> PixelImage? { data.flatMap(PixelImage.init(data:)).map { $0.withRealPixels.reduced(to: LoosePicture.largest) } }

    /// How many pixels the longer side of the only picture has. Nil when there is nothing to choose.
    var pixels: Int? {
        guard tiles.isEmpty, pictures.count == 1, let (side, picture) = pictures.first, picture.choices != nil else { return nil }
        return counts[side] ?? picture.count
    }

    var pixelChoices: ClosedRange<Int>? { pictures.count == 1 ? pictures.values.first?.choices : nil }

    /// Draws the only picture with more or fewer pixels. Its depth stays the same, compared to its size.
    func draw(with count: Int) {
        guard let side = pictures.keys.first, let before = pixels, count != before else { return }
        counts[side] = count
        let known = chosen
        depth = known.depth.scaled(by: Double(count) / Double(known.pixels ?? before))
        chosen = (known.depth, known.pixels ?? before)
        update()
    }

    /// Without a side, the picture is for the marked one.
    func choose(_ picture: LoosePicture, for side: ViewSide? = nil) {
        let own = side ?? self.side
        (pictures[own], tiles[own]) = (picture, nil)
        changed(own)
        if own == self.side { goOn() }
    }

    func choose(_ image: PixelImage, for side: ViewSide? = nil) { choose(LoosePicture(image), for: side) }

    func choose(tiles: PixelRect, of sheet: Sheet) {
        let area = sheet.area(ofTiles: tiles), largest = LoosePicture.largest
        (self.tiles[side], pictures[side]) = (.tiles(sheet, PixelRect(x: area.x, y: area.y, width: min(area.width, largest), height: min(area.height, largest))), nil)
        changed(side)
    }

    /// The next side that has nothing yet gets its turn.
    func goOn() { if let next = ViewSide.allCases.first(where: { tiles[$0] == nil && pictures[$0] == nil }) { side = next } }

    func remove(_ side: ViewSide) {
        (tiles[side], pictures[side]) = (nil, nil)
        self.side = side
        changed(side)
    }

    /// Lets front and back of a picture trade places.
    func turn(_ side: ViewSide) {
        turned[side] = !(model.views[side]?.isTurned ?? false)
        update()
    }

    /// Leaves out what is plain around a thing, or brings it back.
    func switchBackground(_ side: ViewSide) {
        cutOut[side] = !(cutOut[side] ?? model.backgrounds[side] ?? false)
        update()
    }

    private func changed(_ side: ViewSide) {
        // Nobody has said anything about the new picture yet.
        (turned[side], cutOut[side], counts[side], chosen) = (nil, nil, nil, (depth, nil))
        update()
    }

    /// While somebody drags a slider, there may be more to do than there is time for. Then only the latest one of all changes counts.
    private func update() {
        isBehind = true
        guard task == nil else { return }
        task = Task {
            while isBehind {
                isBehind = false
                model = await CarvedModel.made(of: tiles, and: pictures, counts: counts, turned: turned, cutOut: cutOut, depth: depth, pixelsPerUnit: pixelsPerUnit)
            }
            task = nil
        }
    }
}

nonisolated extension PixelImage {
    /// The same picture with fewer pixels where it is larger than a limit. They are left out and not mixed, so their colors stay what they are.
    func reduced(to limit: Int) -> PixelImage {
        let side = max(width, height)
        guard side > limit else { return self }
        let (columns, rows) = (max(width * limit / side, 1), max(height * limit / side, 1))
        return PixelImage(width: columns, height: rows, pixels: (0..<columns * rows).map { index in
            pixels[(index / columns * 2 + 1) * height / (rows * 2) * width + (index % columns * 2 + 1) * width / (columns * 2)]
        })
    }
}

extension Editor {
    /// Puts a body into the scene that was made from pictures. It looks at the viewer.
    func place(_ model: CarvedModel) {
        var mesh = model.mesh
        mesh.turn(camera.side.turnsFromFront)
        let shown = Set(mesh.faces.map(\.sheet)), project = Project(sprite: mesh, on: model.sheets.filter { shown.contains($0.id) }, pixelsPerUnit: project.pixelsPerUnit)
        place([ImportedModel(name: String(localized: "Body"), project: project)])
    }
}
