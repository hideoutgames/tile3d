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

/// Everything that comes out of pictures from several sides.
nonisolated struct CarvedModel: Sendable {
    let revision = Revision()
    /// All sheets that it shows. Pictures from elsewhere share one.
    private(set) var sheets: [Sheet] = []
    private(set) var views: [ViewSide: ThingView] = [:]
    /// Nil until there are two views.
    private(set) var body: CarvedBody?
    private(set) var mesh = Mesh()
    /// The pixels of each view that did not get into the body.
    private var missing: [ViewSide: PixelMask] = [:]

    init() {}

    /// `turned` tells which pictures show front and back the other way around, as far as anybody has said so.
    init(_ sources: [ViewSide: ViewSource], turned: [ViewSide: Bool], pixelsPerUnit: Int) {
        var pictures: [(side: ViewSide, image: PixelImage)] = []
        for side in ViewSide.allCases {
            switch sources[side] {
            case .tiles(let sheet, let area):
                views[side] = ThingView(area, of: sheet)
                if !sheets.contains(where: { $0.id == sheet.id }) { sheets.append(sheet) }
            case .picture(let image): pictures.append((side, image))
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
        body = CarvedBody(views)
        guard let body else { return }
        mesh = body.mesh(pixelsPerUnit: pixelsPerUnit)
        for side in views.keys { missing[side] = body.missing(from: side) }
    }

    /// The colors on top of something from its back to its front, as far as a picture from the side or from above knows them.
    private func ridge(_ side: ViewSide) -> [SIMD3<Float>?]? {
        guard let view = views[side], let image = sheets.first(where: { $0.id == view.sheet })?.composite.cropped(to: view.area) else { return nil }
        let colors = (0..<(side == .side ? image.width : image.height)).map { place -> SIMD3<Float>? in
            let line = side == .side ? (0..<image.height).map { image[place, $0] } : (0..<image.width).map { image[$0, place] }, solid = line.filter { $0.a >= 128 }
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

    @concurrent static func made(of sources: [ViewSide: ViewSource], turned: [ViewSide: Bool], pixelsPerUnit: Int) async -> CarvedModel {
        CarvedModel(sources, turned: turned, pixelsPerUnit: pixelsPerUnit)
    }

    /// What a view shows. Whatever the body does not have of it is red.
    func picture(of side: ViewSide, opacity: UInt8 = 255) -> PixelImage? {
        guard let view = views[side], let sheet = sheets.first(where: { $0.id == view.sheet }) else { return nil }
        var image = sheet.composite.cropped(to: view.area)
        let missing = missing[side]
        image.edit { pixels in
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
        // Nobody knows yet how deep something is that was only seen from the front.
        return known.replacing(with: known.max() > 0 ? known.max() : 16, where: known .== 0)
    }
}

/// The pictures that somebody has chosen so far.
@Observable
final class ViewsDraft {
    /// The side that the next picture is for.
    var side = ViewSide.front
    private(set) var sources: [ViewSide: ViewSource] = [:]
    /// What comes out of them. It takes a moment to follow.
    private(set) var model = CarvedModel()
    private var turned: [ViewSide: Bool] = [:]
    @ObservationIgnored private let pixelsPerUnit: Int
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Whatever is larger in pixels has nothing to do with pixel art anymore.
    private nonisolated static let largest = 256

    init(pixelsPerUnit: Int) { self.pixelsPerUnit = pixelsPerUnit }

    /// Unpacks a picture in the background, because a photo takes a while.
    @concurrent static func picture(in data: Data?) async -> PixelImage? { data.flatMap(PixelImage.init(data:)).map(fitting) }

    private nonisolated static func fitting(_ image: PixelImage) -> PixelImage { image.withoutEnlargement.reduced(to: largest) }

    /// Without a side, the picture is for the marked one.
    func choose(_ image: PixelImage, for side: ViewSide? = nil) {
        let own = side ?? self.side
        sources[own] = .picture(Self.fitting(image))
        changed(own)
        if own == self.side { goOn() }
    }

    func choose(tiles: PixelRect, of sheet: Sheet) {
        let area = sheet.area(ofTiles: tiles)
        sources[side] = .tiles(sheet, PixelRect(x: area.x, y: area.y, width: min(area.width, Self.largest), height: min(area.height, Self.largest)))
        changed(side)
    }

    /// The next side that has nothing yet gets its turn.
    func goOn() { if let next = ViewSide.allCases.first(where: { sources[$0] == nil }) { side = next } }

    func remove(_ side: ViewSide) {
        sources[side] = nil
        self.side = side
        changed(side)
    }

    /// Lets front and back of a picture trade places.
    func turn(_ side: ViewSide) {
        turned[side] = !(model.views[side]?.isTurned ?? false)
        update()
    }

    private func changed(_ side: ViewSide) {
        // Nobody has said anything about the new picture yet.
        turned[side] = nil
        update()
    }

    private func update() {
        task?.cancel()
        task = Task { [sources, turned, pixelsPerUnit] in
            let model = await CarvedModel.made(of: sources, turned: turned, pixelsPerUnit: pixelsPerUnit)
            if !Task.isCancelled { self.model = model }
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
