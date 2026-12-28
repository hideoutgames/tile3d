import Foundation
import simd

/// How a body gets its depth that somebody has only one picture of.
nonisolated struct BodyDepth: Codable, Equatable, Sendable {
    /// Drawing apps call them the same.
    enum Kind: String, CaseIterable, Codable, Sendable {
        /// As deep everywhere, with straight sides.
        case extrude
        /// Round on all sides, like a balloon. It is as deep as it is wide, so arms are thinner than what they belong to.
        case inflate
        /// Every row is a circle, like something that was made on a lathe.
        case revolve
    }

    var kind = Kind.inflate
    /// How deep it is at most, in pixels. Nil for as much as suits the picture.
    var depth: Int?
    /// How far the edges of something extruded are rounded off, in pixels.
    var bevel = 0
    /// How much thinner the others get toward their outline, in percent. Without any of it, they are as deep there as in the middle.
    var roundness = 100
    /// How far dark pixels lie behind the bright ones, in pixels.
    var relief = 0
    /// Whether only the front has a shape, such as for something on a wall.
    var isFlatBehind = false
    /// Whether it has slopes instead of steps. Without it, every pixel is a block.
    var isSmooth = true

    /// Whatever is deeper has nothing to do with the picture any more.
    static let deepest = 256

    /// What suits the next picture as well, whatever size it has. Nothing that is counted in pixels does.
    var forAnyPicture: BodyDepth { BodyDepth(kind: kind, roundness: roundness, isFlatBehind: isFlatBehind, isSmooth: isSmooth) }

    /// How far the front of something is from its middle, or from a flat back. Nothing can be rounded off or lie behind by more than that.
    func reach(ofDepth depth: Int) -> Float { isFlatBehind ? Float(depth) : Float(depth) / 2 }

    /// The same shape for a picture with more or fewer pixels.
    func scaled(by factor: Double) -> BodyDepth {
        func scaled(_ amount: Int) -> Int { amount == 0 ? 0 : max(Int((Double(amount) * factor).rounded()), 1) }
        var result = self
        (result.depth, result.bevel, result.relief) = (depth.map { min(scaled($0), Self.deepest) }, scaled(bevel), scaled(relief))
        return result
    }
}

extension BodyDepth {
    private nonisolated enum CodingKeys: String, CodingKey {
        case kind, depth, bevel, roundness, relief, isFlatBehind
        // Under its old name, projects say that something has steps although nobody has asked for that.
        case isSmooth = "hasSlopes"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        kind = try values.decodeIfPresent(Kind.self, forKey: .kind) ?? kind
        depth = try values.decodeIfPresent(Int.self, forKey: .depth)
        bevel = try values.decodeIfPresent(Int.self, forKey: .bevel) ?? bevel
        roundness = try values.decodeIfPresent(Int.self, forKey: .roundness) ?? roundness
        relief = try values.decodeIfPresent(Int.self, forKey: .relief) ?? relief
        isFlatBehind = try values.decodeIfPresent(Bool.self, forKey: .isFlatBehind) ?? isFlatBehind
        isSmooth = try values.decodeIfPresent(Bool.self, forKey: .isSmooth) ?? isSmooth
    }
}

/// How far a thing reaches toward the viewer and away from there, at every place of its picture.
nonisolated struct DepthField: Sendable {
    let options: BodyDepth
    /// How deep it is at most, in pixels.
    let depth: Int
    /// How many pixels beside and below each other share a step or a slope. In large pictures that is more than one, or a photo would have more tiles
    /// than a whole scene. The outline always has all its pixels.
    let grain: Int
    /// How far the front is from the plane that both sides share. That one is the back when it is flat. There is a number for every pixel with steps, and
    /// for every corner of one with slopes.
    private let reach: [Float]
    private let columns: Int
    /// Whether every pixel that is not flat has a tile, also without stairs. Something that is shaded smoothly has no facets that anybody could see.
    private let isFine: Bool

    /// How many steps or slopes there may be on each side.
    private static let most = 5000
    /// How many facets something without stairs has on each side, besides those along its outline. More would not be low poly any more.
    private static let facets = 150

    /// `solid` and `brightness` have a value for every pixel of the picture. From dark to bright, that is 0 to 1.
    init(_ solid: [Bool], width: Int, brightness: [Float], options: BodyDepth) {
        // This grid has two lines for every pixel, one along its edge and one through the middle.
        let height = solid.count / width, wide = 2 * width + 1, high = 2 * height + 1
        func middle(_ pixel: Int) -> Int { (2 * (pixel / width) + 1) * wide + 2 * (pixel % width) + 1 }
        func corners(_ pixel: Int) -> [Int] { [-wide - 1, 1 - wide, wide - 1, wide + 1].map { middle(pixel) + $0 } }

        // How far it is from every crossing to whatever is clear, squared and in halves of a pixel.
        let gaps = Self.lowest((0..<wide * high).map { index in
            let column = index % wide, row = index / wide
            // One pixel is around a middle, two are beside an edge, and four at a corner.
            for y in (row - 1) >> 1...row >> 1 { for x in (column - 1) >> 1...column >> 1 where x < 0 || y < 0 || x >= width || y >= height || !solid[y * width + x] { return 0 } }
            return .infinity
        }, columns: wide)
        /// How deep it is before anybody has said so, and for all of it at the widest place.
        var share: [Float], widest: Float
        switch options.kind {
        case .extrude: (share, widest) = ([Float](repeating: 1, count: gaps.count), Float(min(width, height)) / 4)
        case .inflate:
            // Around every place, the largest ball that fits in. All of them together are the body.
            share = Self.lowest(gaps.map { $0 > 0 ? -$0 : .infinity }, columns: wide).map { max(-$0, 0).squareRoot() / 2 }
            widest = 2 * (share.max() ?? 0)
        case .revolve:
            share = [Float](repeating: 0, count: gaps.count)
            for y in 0..<height {
                var x = 0
                while x < width {
                    guard solid[y * width + x] else { x += 1; continue }
                    let first = x
                    while x < width, solid[y * width + x] { x += 1 }
                    // From one end to the other, in halves of a pixel.
                    let radius = Float(x - first), middle = first + x
                    for column in 2 * first...2 * x { share[(2 * y + 1) * wide + column] = max(radius * radius - Float((column - middle) * (column - middle)), 0).squareRoot() / 2 }
                }
            }
            // Between two rows, the wider one counts.
            for row in stride(from: 0, to: high, by: 2) {
                for column in 0..<wide { share[row * wide + column] = max(row > 0 ? share[(row - 1) * wide + column] : 0, row + 1 < high ? share[(row + 1) * wide + column] : 0) }
            }
            widest = 2 * (share.max() ?? 0)
        }
        if options.isSmooth {
            // A line that is only one pixel wide has all corners on its outline. They are as deep as the middle, or it would stay thin for ever.
            let thin = solid.indices.filter { solid[$0] && corners($0).allSatisfy { share[$0] <= 0 } }
            for pixel in thin { for corner in corners(pixel) { share[corner] = max(share[corner], share[middle(pixel)]) } }
        }

        let depth = min(max(options.depth ?? Int((options.isFlatBehind && options.kind != .extrude ? widest / 2 : widest).rounded()), 1), BodyDepth.deepest)
        let full = options.reach(ofDepth: depth), bevel = min(Float(options.bevel), full), relief = min(Float(options.relief), full), roundness = Float(options.roundness) / 100, least: Float = options.isFlatBehind ? 1 : 0.5
        let isSmooth = options.isSmooth, columns = isSmooth ? width + 1 : width, count = isSmooth ? columns * (height + 1) : columns * height, solids = solid.count { $0 }
        let grain = (1...).first { solids <= Self.most * $0 * $0 }!, around = isSmooth ? -grain..<grain : 0..<1
        /// The crossing that a pixel or a corner is at.
        func crossing(_ index: Int) -> Int { isSmooth ? 2 * (index / columns) * wide + 2 * (index % columns) : middle(index) }
        // The deepest place that counts is as deep as somebody has said, also when it is not in the very middle.
        let most = (0..<count).reduce(0) { max($0, share[crossing($1)]) }
        var reach = (0..<count).map { index -> Float in
            let place = crossing(index)
            var reach = options.kind == .extrude || most <= 0 ? full : full * (1 - (1 - share[place] / most) * roundness)
            if options.kind == .extrude, bevel > 0, case let rest = bevel - gaps[place].squareRoot() / 2, rest > 0 { reach -= bevel - (bevel * bevel - rest * rest).squareRoot() }
            if relief > 0 {
                var sum: Float = 0, count: Float = 0
                for y in around {
                    for x in around {
                        let (x, y) = (index % columns + x, index / columns + y)
                        if x >= 0, y >= 0, x < width, y < height, solid[y * width + x] { (sum, count) = (sum + brightness[y * width + x], count + 1) }
                    }
                }
                if count > 0 { reach -= relief * (1 - sum / count) }
            }
            return max(reach, least)
        }
        if !isSmooth, grain > 1 {
            for block in Self.blocks(of: grain, in: solid, width: width) {
                let pixels = block.filter { solid[$0] }, height = pixels.reduce(0) { $0 + reach[$1] } / Float(max(pixels.count, 1))
                for pixel in pixels { reach[pixel] = height }
            }
        }
        (self.options, self.depth, self.grain, self.reach, self.columns, isFine) = (options, depth, grain, reach, columns, false)
    }

    /// Slopes with heights that somebody else knows, at every corner of the pixels.
    init(heights: [Float], solid: [Bool], width: Int) {
        let solids = solid.count { $0 }
        (options, columns, reach, isFine) = (BodyDepth(kind: .extrude, isSmooth: true), width + 1, heights, true)
        depth = max(Int((2 * (heights.max() ?? 0)).rounded()), 1)
        grain = (1...).first { solids <= Self.most * $0 * $0 }!
    }

    /// The pixels that belong together, from the upper left corner on. The last ones in a row or below may be fewer.
    private static func blocks(of grain: Int, in picture: some Collection, width: Int) -> [[Int]] {
        let height = picture.count / width
        return stride(from: 0, to: height, by: grain).flatMap { top in
            stride(from: 0, to: width, by: grain).map { left in (top..<min(top + grain, height)).flatMap { y in (left..<min(left + grain, width)).map { y * width + $0 } } }
        }
    }

    /// In whole steps, which cells a pixel fills on its way from the back to the viewer.
    func cells(atPixel x: Int, _ y: Int) -> Range<Int> {
        let reach = reach[y * columns + x]
        if options.isFlatBehind { return 0..<min(max(Int(reach.rounded()), 1), depth) }
        // Both sides give way by as much, so that they stay the same.
        let gap = min(max(Int((Float(depth) / 2 - reach).rounded()), 0), (depth - 1) / 2)
        return gap..<depth - gap
    }

    // MARK: Slopes

    /// A closed body with slopes, in the middle of the world. It has a tile for every pixel, or for several of them in a large picture, and few large ones
    /// where it is flat. The outline has all stairs of the pixels, unless there is one without them.
    func mesh(of view: ThingView, from side: ViewSide, pixelsPerUnit: Int, outline: SoftOutline? = nil) -> Mesh {
        let area = view.area, (width, height) = (area.width, area.height)
        // Two pixels that hang together at a corner have more than four corners, so they are no part of the grid.
        let own = outline?.doublePixels(of: view) ?? [], stops = Set(own.flatMap { SoftOutline.corners(of: $0, width: width) })
        var parts = view.parts
        for pixel in own { parts[pixel] = 0 }
        parts = if let outline, !isFine { facets(of: parts, width: width, outline) } else { slopes(of: parts, width: width, outline) }
        let shape = Silhouette(parts: parts, x: (area.x...area.maxX).map(Float.init), y: (area.y...area.maxY).map(Float.init), isStop: stops.contains)
        var flat = shape.flat(of: view.sheet, on: PicturePlane(origin: SIMD3(-Float(area.x), Float(area.maxY), 0), right: .right, down: -.up))
        outline?.add(own, of: view, to: &flat)
        var body = flat.thickened(Array(flat.faces.indices)) { $0 }
        body.updateVertices(body.vertices.indices) { _, vertex in
            let place = SIMD2(vertex.position.x, Float(height) - vertex.position.y), crossing = place.rounded(.toNearestOrAwayFromZero)
            let reach = reach[Int(crossing.y) * columns + Int(crossing.x)], move = outline?.move(at: Int(crossing.y) * columns + Int(crossing.x), toward: place - crossing) ?? .zero
            vertex.position = SIMD3(crossing.x + move.x, Float(height) - crossing.y - move.y, vertex.position.z > 0.5 ? reach : options.isFlatBehind ? 0 : -reach)
        }
        body.bendAlongContours()
        if outline != nil { body.divideFromTheMiddle() }

        // Whoever draws something from the side stands on its left, and from above over it.
        let (left, back, half) = (Float(width / 2), Float(height / 2), Float(options.isFlatBehind ? depth / 2 : 0)), turn: Float = view.isTurned ? -1 : 1, pixel = 1 / Float(pixelsPerUnit)
        let (right, down) = (view.isTurned ? Float(width) - left : left, view.isTurned ? Float(height) - back : back)
        body.updateVertices(body.vertices.indices) { _, vertex in
            let place = vertex.position
            vertex.position = switch side {
            case .front: SIMD3(place.x - left, place.y, place.z - half)
            case .side: SIMD3((half - place.z) * turn, place.y, (place.x - right) * turn)
            case .top: SIMD3((place.x - right) * turn, place.z, (Float(height) - place.y - down) * turn)
            }
            vertex.position *= pixel
        }
        return body
    }

    /// Which pixels share a tile when the outline has stairs, or when there are no facets. Those with a corner that has moved stay alone.
    private func slopes(of view: [UInt8], width: Int, _ outline: SoftOutline?) -> [UInt8] {
        func isMoved(_ pixel: Int) -> Bool { outline.map { SoftOutline.corners(of: pixel, width: width).contains(where: $0.isMoved) } ?? false }
        func isFlat(_ pixel: Int) -> Bool {
            let first = pixel / width * columns + pixel % width, own = reach[first]
            return reach[first + 1] == own && reach[first + columns] == own && reach[first + columns + 1] == own && !isMoved(pixel)
        }
        // Slopes beside each other never have the same number, so none of them becomes a part of the next one. Flat pixels that touch have the same height.
        // A sheet never needs these numbers for moving tiles, see `solidParts`.
        var parts = view
        for (index, block) in Self.blocks(of: grain, in: parts, width: width).enumerated() {
            let part = view[block[0]], across = (width + grain - 1) / grain
            if part > 0, block.count == grain * grain, block.allSatisfy({ view[$0] == part && (grain == 1 || !isMoved($0)) }) {
                if !block.allSatisfy(isFlat) { for pixel in block { parts[pixel] = UInt8(254 + (index % across + index / across) % 2) } }
            } else {
                for pixel in block where parts[pixel] > 0 && !isFlat(pixel) { parts[pixel] = UInt8(252 + (pixel % width + pixel / width) % 2) }
            }
        }
        return parts
    }

    /// Which pixels share a tile when there are no stairs: all in one plane, and otherwise those in a square. Toward the outline the squares get smaller.
    /// Pixels with a corner that has moved stay alone, or it would pull at those beside them.
    private func facets(of parts: [UInt8], width: Int, _ outline: SoftOutline) -> [UInt8] {
        let height = parts.count / width, solids = parts.count { $0 > 0 }
        var size = 1, squares: [[Int]] = []
        while size < 64, options.relief > 0 ? size < grain : solids > Self.facets * size * size { size *= 2 }
        /// The square that a row or column belongs to. They begin in the middle, so something with two equal halves stays that way.
        func places(_ length: Int) -> [Int] {
            (0..<length).map { place in
                let way = 2 * place + 1 - length, gap = abs(way) / 2, number = length % 2 == 0 ? gap / size + 1 : (gap + size - 1) / size
                return way < 0 ? -number : number
            }
        }
        var isFree = parts.indices.map { parts[$0] > 0 && !SoftOutline.corners(of: $0, width: width).contains(where: outline.isMoved) }
        while size > 1 {
            let (across, down) = (places(width), places(height))
            for square in Dictionary(grouping: parts.indices, by: { SIMD2(across[$0 % width], down[$0 / width]) }).values where square.allSatisfy({ isFree[$0] && parts[$0] == parts[square[0]] }) {
                squares.append(square)
                for pixel in square { isFree[pixel] = false }
            }
            size /= 2
        }
        return Silhouette.joining(parts.map(Int.init), columns: width, blocks: squares) { crossing in
            let place = SIMD2(Float(crossing % columns), Float(crossing / columns)) + outline.moves[crossing]
            return SIMD3(place, reach[crossing])
        }
    }

    // MARK: Distances

    /// At every crossing the lowest of all parabolas that stand on the others: the smallest sum of a value and how far away it is, squared. Goes along
    /// the rows and then along the columns.
    private static func lowest(_ values: [Float], columns: Int) -> [Float] {
        let rows = values.count / columns
        var result = values
        for row in 0..<rows {
            let line = lowest(Array(result[row * columns..<(row + 1) * columns]))
            for column in 0..<columns { result[row * columns + column] = line[column] }
        }
        for column in 0..<columns {
            let line = lowest((0..<rows).map { result[$0 * columns + column] })
            for row in 0..<rows { result[row * columns + column] = line[row] }
        }
        return result
    }

    private static func lowest(_ values: [Float]) -> [Float] {
        // The parabolas that are the lowest somewhere, from left to right, and where each of them begins to be that.
        var places: [Int] = [], starts: [Float] = []
        for (place, value) in values.enumerated() where value < .infinity {
            var start = -Float.infinity
            while let last = places.last {
                start = (value + Float(place * place) - values[last] - Float(last * last)) / Float(2 * (place - last))
                guard start <= starts.last! else { break }
                places.removeLast()
                starts.removeLast()
                start = -.infinity
            }
            places.append(place)
            starts.append(start)
        }
        guard !places.isEmpty else { return values }
        var current = 0
        return values.indices.map { place in
            while current + 1 < places.count, starts[current + 1] <= Float(place) { current += 1 }
            let way = Float(place - places[current])
            return values[places[current]] + way * way
        }
    }
}
