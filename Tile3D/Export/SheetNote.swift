import Foundation
import simd

/// What the picture in a file says about the sheet that it was made from. It is a text inside of the PNG, which only the import of this app
/// looks for.
nonisolated struct SheetNote: Codable, Equatable, Sendable {
    private var tile: Int
    /// The sizes of the sheet and of the picture, because some app may change the picture and keep the note.
    private var sheet: [Int]
    private var picture: [Int]
    /// The width of the borders when everything is still where it was. Nil after areas have moved.
    private var margin: Int?
    /// Eight numbers for every area: its place in the picture, and the one on the sheet.
    private var areas: [Int]
    /// Set for the texture of unwrapped faces, see `Unwrapping`.
    private(set) var detail: Int?

    var tileSize: Int { tile }
    var sheetSize: SIMD2<Float> { SIMD2(Float(sheet[0]), Float(sheet[1])) }
    var pictureSize: SIMD2<Float> { SIMD2(Float(picture[0]), Float(picture[1])) }

    init(_ layout: TextureLayout, of sheet: Sheet) {
        (tile, self.sheet, picture, margin) = (sheet.tileSize, [sheet.width, sheet.height], [layout.size.width, layout.size.height], layout.margin)
        areas = layout.areas.flatMap { [$0.place, $0.source].flatMap { [$0.x, $0.y, $0.width, $0.height] } }
        detail = sheet.unwrapping?.detail
    }

    /// Nil when there is no note, or when it does not suit the picture any more.
    init?(in data: Data, of image: PixelImage) {
        guard let text = PNG.note(in: data), let note = try? JSONDecoder().decode(SheetNote.self, from: Data(text.utf8)) else { return nil }
        let largest = Project.largestSheet
        guard note.sheet.count == 2, note.sheet.allSatisfy((1...largest).contains), note.picture == [image.width, image.height], (1...1024).contains(note.tile), (1...note.tile).contains(note.detail ?? 1),
              !note.areas.isEmpty, note.areas.count % 8 == 0, note.areas.allSatisfy((-largest...largest).contains), (0...64).contains(note.margin ?? 0) else { return nil }
        self = note
        // Areas never overlap, so all of them together are no larger than what they are on.
        var room = (image.width * image.height, 2 * note.sheet[0] * note.sheet[1])
        for index in 0..<areas.count / 8 {
            let (place, source) = (place(of: index), source(of: index))
            guard !place.isEmpty, !source.isEmpty, place.intersection(image.bounds) == place else { return nil }
            room = (room.0 - place.width * place.height, room.1 - source.width * source.height)
        }
        guard min(room.0, room.1) >= 0 else { return nil }
    }

    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func rect(_ start: Int) -> PixelRect { PixelRect(x: areas[start], y: areas[start + 1], width: areas[start + 2], height: areas[start + 3]) }
    private func place(of area: Int) -> PixelRect { rect(area * 8) }
    private func source(of area: Int) -> PixelRect { rect(area * 8 + 4) }

    // MARK: The way back

    /// The sheet that a picture was made from, as far as it is still in there.
    func sheet(from image: PixelImage, isLight: Bool) -> PixelImage {
        let ground = isLight ? RGBA.black : .clear, width = sheet[0], bounds = PixelRect(x: 0, y: 0, width: width, height: sheet[1])
        let isInPlace = margin != nil && sheet == picture
        var pixels = isInPlace ? image.pixels : [RGBA](repeating: ground, count: width * sheet[1])
        func fill(_ area: PixelRect, _ color: (Int, Int) -> RGBA) {
            let area = area.intersection(bounds)
            for y in area.y..<max(area.maxY, area.y) { for x in area.x..<max(area.maxX, area.x) { pixels[y * width + x] = color(x, y) } }
        }
        for index in 0..<areas.count / 8 {
            let (place, source) = (place(of: index), source(of: index)), isPlain = place.width != source.width || place.height != source.height
            if isInPlace, !isPlain { fill(source.expanded(by: margin ?? 0)) { _, _ in ground } }
            fill(source) { x, y in
                let color = isPlain ? image[place.x, place.y] : image[place.x + x - source.x, place.y + y - source.y]
                return !isLight && (color.a == 0 || color.a == TextureLayout.filledAlpha) ? ground : color
            }
        }
        return PixelImage(width: width, height: sheet[1], pixels: pixels)
    }

    /// The number of the area that each pixel of the picture belongs to, or -1.
    var owners: [Int32] {
        var result = [Int32](repeating: -1, count: picture[0] * picture[1])
        for index in 0..<areas.count / 8 {
            let place = place(of: index)
            for y in place.y..<place.maxY { for x in place.x..<place.maxX { result[y * picture[0] + x] = Int32(index) } }
        }
        return result
    }

    /// Whether everything between two corners belongs to an area.
    func holds(_ low: SIMD2<Float>, _ high: SIMD2<Float>, in area: Int) -> Bool {
        let place = place(of: area)
        return all(low .> SIMD2(Float(place.x), Float(place.y)) - 0.1) && all(high .< SIMD2(Float(place.maxX), Float(place.maxY)) + 0.1)
    }

    /// Where a point of the picture was on the sheet, both in pixels.
    func home(of point: SIMD2<Float>, in area: Int) -> SIMD2<Float> {
        let (place, source) = (place(of: area), source(of: area)), scale = SIMD2(Float(source.width) / Float(place.width), Float(source.height) / Float(place.height))
        return SIMD2(Float(source.x), Float(source.y)) + (point.onPixels - SIMD2(Float(place.x), Float(place.y))) * scale
    }
}

nonisolated extension SIMD2 where Scalar == Float {
    /// The same place on the edge of a pixel, if it is as close to that as nobody can see.
    var onPixels: SIMD2<Float> {
        let near = rounded(.toNearestOrAwayFromZero)
        return replacing(with: near, where: simd_abs(near - self) .< 0.06)
    }
}
