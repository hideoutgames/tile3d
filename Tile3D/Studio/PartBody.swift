import Foundation
import simd

/// The picture that a tile of a part shows. They only get their places on a sheet once all of them are known.
nonisolated struct StudioPatch: Sendable {
    var image: PixelImage
}

/// The body of one piece of a part, in pixels of the sprite: x to the right, y up from its lower edge and z toward the viewer.
nonisolated struct PartBody: Sendable {
    private(set) var points: [SIMD3<Float>] = []
    /// Every tile with the number of the patch that it shows.
    private(set) var faces: [(corners: [Int], uv: [SIMD2<Float>], patch: Int)] = []
    /// Those for the sides and the ends. The first two are the front and the back, and belong to somebody else.
    private(set) var patches: [StudioPatch] = []
    static let front = 0, back = 1
    /// Whether light goes over it without any edges.
    private(set) var isSmooth = false

    private let width: Int
    private let height: Int
    private let part: StudioPart
    /// The color of every pixel from the front and from behind.
    private let colors: (front: [RGBA], back: [RGBA])
    private var numbers: [SIMD3<Float>: Int] = [:]

    /// `pixels` hang together.
    init(_ pixels: Set<Int>, of part: StudioPart, width: Int, height: Int, front: [RGBA], back: [RGBA]) {
        (self.width, self.height, self.part, colors) = (width, height, part, (front, back))
        switch part.shape {
        case .flat: addFlat(pixels)
        case .soft: addSoft(pixels)
        case .block, .round: addTurned(pixels, isRound: part.shape == .round)
        }
    }

    // MARK: Building

    private mutating func point(_ place: SIMD3<Float>) -> Int {
        // The same place always is the same number, so that everything is closed.
        let key = (place * 256).rounded(.toNearestOrAwayFromZero)
        if let known = numbers[key] { return known }
        numbers[key] = points.count
        points.append(place)
        return points.count - 1
    }

    /// Leaves out corners that have come together, and tiles that nothing is left of.
    private mutating func add(_ corners: [(place: SIMD3<Float>, uv: SIMD2<Float>)], patch: Int, isFlipped: Bool = false) {
        var result: [(Int, SIMD2<Float>)] = []
        for corner in isFlipped ? corners.reversed() : corners {
            let number = point(corner.place)
            if !result.contains(where: { $0.0 == number }) { result.append((number, corner.uv)) }
        }
        if result.count > 2 { faces.append((result.map(\.0), result.map(\.1), patch)) }
    }

    // MARK: Cut out

    private mutating func addFlat(_ pixels: Set<Int>) {
        let shape = Silhouette(parts: (0..<width * height).map { pixels.contains($0) ? 1 : 0 }, x: (0...width).map(Float.init), y: (0...height).map(Float.init))
        let flat = shape.flat(of: UUID(), on: PicturePlane(origin: SIMD3(0, Float(height), -Float(part.depth) / 2), right: .right, down: -.up))
        add(flat.thickened(Array(flat.faces.indices)) { $0 * Float(part.depth) })
    }

    /// Round on all sides and without the stairs of the pixels, like something that is blown up.
    private mutating func addSoft(_ pixels: Set<Int>) {
        var image = PixelImage(width: width, height: height)
        image.edit { colors in for index in pixels { colors[index] = .white } }
        guard let view = ThingView(image.bounds, of: Sheet(name: "", image: image, tileSize: 1)) else { return }
        let solid = view.parts.map { $0 > 0 }, area = view.area
        let outline = SoftOutline(solid, width: area.width) { [width, height, colors] x, y in
            let (x, y) = (x + area.x, y + area.y)
            return x >= 0 && y >= 0 && x < width && y < height && colors.front[y * width + x].a > 0 && !pixels.contains(y * width + x)
        }
        let skin = SoftSkin(solid, width: area.width, outline: outline).heights, half = Float(part.depth) / 2
        // A line of single pixels has no room for air. It is as deep everywhere, with edges.
        isSmooth = skin.contains { $0 > 0 }
        let heights = skin.map { isSmooth ? max(half * $0, min(half, 0.5)) : half }
        var mesh = DepthField(heights: heights, solid: solid, width: area.width).mesh(of: view, from: .front, pixelsPerUnit: 1, outline: outline)
        let corner = SIMD3(Float(area.x + area.width / 2), Float(height - area.maxY), 0)
        mesh.updateVertices(mesh.vertices.indices) { $1.position += corner }
        add(mesh)
    }

    /// Takes over a body whose tiles show the front from both sides.
    private mutating func add(_ mesh: Mesh) {
        let first = points.count
        points += mesh.vertices.map(\.position)
        for (index, face) in mesh.faces.enumerated() {
            // Walls go on with the pixel at their edge.
            let isBehind = mesh.normal(of: index).z < -1e-3
            faces.append((face.indices.map { $0 + first }, (0..<face.count).map { isBehind ? SIMD2(Float(width) - face.uv(at: $0).x, face.uv(at: $0).y) : face.uv(at: $0) }, isBehind ? Self.back : Self.front))
        }
    }

    // MARK: Row by row

    /// Something that goes on from row to row, or from column to column when it lies.
    private struct Stretch {
        /// The first row.
        var start: Int
        /// Where each row begins and ends.
        var rows: [Range<Int>]

        /// In pieces that can be turned on a lathe. A row that is much wider than the one before has to reach out on both sides, and be deeper as well.
        func turnable(depth: Float) -> [Stretch] {
            var result = [Stretch(start: start, rows: [])]
            for (number, row) in rows.enumerated() {
                if let last = result.last?.rows.last {
                    let isSlope = abs(last.lowerBound - row.lowerBound) <= 1 && abs(last.upperBound - row.upperBound) <= 1, small = min(last.count, row.count)
                    let isInside = last.clamped(to: row) == last || row.clamped(to: last) == row
                    if !isSlope, !isInside || Float(small) * depth < 1 { result.append(Stretch(start: start + number, rows: [])) }
                }
                result[result.count - 1].rows.append(row)
            }
            return result
        }
    }

    private func stretches(_ pixels: Set<Int>) -> [Stretch] {
        let lies = part.isLying, count = lies ? width : height, across = lies ? height : width
        var done: [Stretch] = [], open: [Stretch] = []
        for row in 0..<count {
            var runs: [Range<Int>] = [], start: Int?
            for place in 0...across {
                let isHere = place < across && pixels.contains(lies ? place * width + row : row * width + place)
                if isHere, start == nil { start = place }
                if !isHere, let first = start { (runs, start) = (runs + [first..<place], nil) }
            }
            var next: [Stretch] = []
            for run in runs {
                // Where something divides or comes together, new ones begin.
                let before = open.filter { $0.rows.last!.overlaps(run) }
                if before.count == 1, runs.count(where: { $0.overlaps(before[0].rows.last!) }) == 1 {
                    next.append(Stretch(start: before[0].start, rows: before[0].rows + [run]))
                } else {
                    next.append(Stretch(start: row, rows: [run]))
                }
            }
            done += open.filter { old in !next.contains { $0.start == old.start && $0.rows.count == old.rows.count + 1 && $0.rows.dropLast().elementsEqual(old.rows) } }
            open = next
        }
        return done + open
    }

    /// One line around the body.
    private struct Ring {
        var row: Float
        var low: Float
        var high: Float
        /// The row whose pixels a ledge shows that begins or ends here.
        var pixel: Int
        var width: Float { high - low }
    }

    /// Steps with slopes between them where the outline moves by a pixel, or only steps.
    private func rings(_ stretch: Stretch, isSloped: Bool) -> [Ring] {
        var groups: [(range: Range<Int>, run: Range<Int>)] = []
        for (row, run) in stretch.rows.enumerated() {
            if let last = groups.last, last.run == run { groups[groups.count - 1].range = last.range.lowerBound..<row + 1 } else { groups.append((row..<row + 1, run)) }
        }
        func isSlope(_ a: Range<Int>, _ b: Range<Int>) -> Bool { isSloped && abs(a.lowerBound - b.lowerBound) <= 1 && abs(a.upperBound - b.upperBound) <= 1 }
        var result: [Ring] = []
        for (number, group) in groups.enumerated() {
            let (range, run) = group, first = Float(stretch.start + range.lowerBound), last = Float(stretch.start + range.upperBound), half = min(Float(range.count) / 2, 1)
            func full(_ row: Float, _ pixel: Int) -> Ring { Ring(row: row, low: Float(run.lowerBound), high: Float(run.upperBound), pixel: stretch.start + pixel) }
            func meets(_ other: Range<Int>) -> Bool { max(run.lowerBound, other.lowerBound) == run.lowerBound && min(run.upperBound, other.upperBound) == run.upperBound }
            // Where the next one is smaller, this one is as wide as it gets a little before that. Nil where the one beside it already says how wide it is.
            let above = number > 0 ? groups[number - 1].run : nil, below = number + 1 < groups.count ? groups[number + 1].run : nil
            var begin: Float? = first, end: Float? = last
            if let above, isSlope(above, run) { begin = meets(above) ? nil : first + half }
            if let below, isSlope(run, below) { end = meets(below) ? nil : last - half }
            if let begin { result.append(full(begin, range.lowerBound)) }
            if let end, end != begin { result.append(full(end, range.upperBound - 1)) }
            if let below, isSlope(run, below) {
                result.append(Ring(row: last, low: Float(max(run.lowerBound, below.lowerBound)), high: Float(min(run.upperBound, below.upperBound)), pixel: stretch.start + range.upperBound - 1))
            }
        }
        return result
    }

    /// The corners around a ring, counterclockwise from above, as shares of its width and its depth.
    private static let box: [SIMD2<Float>] = [SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1), SIMD2(-1, 1)]
    private static let circle: [SIMD2<Float>] = {
        // A bit flatter than a circle on all four sides, so that a picture on the front bends less.
        let short: Float = 0.5
        return [SIMD2(short, 1), SIMD2(1, short), SIMD2(1, -short), SIMD2(short, -1), SIMD2(-short, -1), SIMD2(-1, -short), SIMD2(-1, short), SIMD2(-short, 1)]
    }()

    private mutating func addTurned(_ pixels: Set<Int>, isRound: Bool) {
        let stretches = stretches(pixels), widest = stretches.flatMap { $0.rows.map(\.count) }.max() ?? 1
        // Something that is only as wide as three pixels has no room for eight sides.
        let isRound = isRound && widest > 3, corners = isRound ? Self.circle : Self.box
        for stretch in isRound ? stretches.flatMap({ $0.turnable(depth: Float(part.depth) / Float(widest)) }) : stretches {
            // Each is closed on its own. Two of them that touch never share a corner, or more than two sides would meet at an edge.
            numbers = [:]
            add(stretch, widest: widest, corners: corners, isRound: isRound)
        }
    }

    private func index(_ row: Int, _ place: Int) -> Int { part.isLying ? place * width + row : row * width + place }

    private mutating func add(_ stretch: Stretch, widest: Int, corners: [SIMD2<Float>], isRound: Bool) {
        let rings = rings(stretch, isSloped: isRound), lies = part.isLying, full = part.depth, count = corners.count
        /// As deep as the ring is wide, compared to the widest place. Pixels of steps stay whole and in line with each other.
        func depth(_ ring: Ring) -> Float {
            let wanted = Float(full) * ring.width / Float(widest)
            return isRound ? max(wanted, min(Float(full), 1)) : Float(max(full - 2 * Int((Float(full) - wanted) / 2), full % 2 == 0 ? min(2, full) : 1))
        }
        func place(_ ring: Ring, _ corner: Int) -> SIMD3<Float> {
            let across = (ring.low + ring.high) / 2 + corners[corner % count].x * ring.width / 2, z = corners[corner % count].y * depth(ring) / 2
            return lies ? SIMD3(ring.row, Float(height) - across, z) : SIMD3(across, Float(height) - ring.row, z)
        }
        /// Where a place is on the picture from the front.
        func pixel(_ place: SIMD3<Float>) -> SIMD2<Float> { SIMD2(place.x, Float(height) - place.y) }
        func behind(_ uv: SIMD2<Float>) -> SIMD2<Float> { SIMD2(Float(width) - uv.x, uv.y) }

        // The sides have pixels of their own. They show what is as far from the corner in front and behind, as if the picture went on around it.
        let length = stretch.rows.count, first = patches.count + 2
        for isHigh in [true, false] {
            patches.append(StudioPatch(image: PixelImage(width: full, height: length, pixels: (0..<full * length).map { number in
                let row = number / full, run = stretch.rows[row], away = min(number % full, full - 1 - number % full, run.count - 1)
                return colors.back[index(stretch.start + row, isHigh ? run.upperBound - 1 - away : run.lowerBound + away)]
            })))
        }
        /// The place on such a side, which begins at the front on the one that is seen from the right.
        func side(_ place: SIMD3<Float>, isHigh: Bool) -> SIMD2<Float> {
            let row = (lies ? place.x : Float(height) - place.y) - Float(stretch.start)
            return SIMD2(isHigh ? Float(full) / 2 - place.z : Float(full) / 2 + place.z, row)
        }

        /// Where two rings of the same row lie on the same line at one of the sides. There is no ledge between them, and the walls above and below go on with each other.
        func isFlush(_ ring: Ring, _ other: Ring, _ corner: Int) -> Bool {
            let start = place(ring, corner), way = place(ring, corner + 1) - start
            return [corner, corner + 1].allSatisfy { simd_length(cross(place(other, $0) - start, way)) < 1e-3 }
        }
        /// The corners along one side of a ring, and those of the other ring in its row that lie between them.
        func chain(_ number: Int, _ corner: Int) -> [SIMD3<Float>] {
            let ring = rings[number], start = place(ring, corner), end = place(ring, corner + 1), way = end - start
            guard let other = [number - 1, number + 1].first(where: { rings.indices.contains($0) && rings[$0].row == ring.row }), isFlush(ring, rings[other], corner) else { return [start, end] }
            let between = [corner, corner + 1].map { place(rings[other], $0) }.map { (place: $0, share: dot($0 - start, way) / dot(way, way)) }.filter { $0.share > 1e-3 && $0.share < 1 - 1e-3 }
            return [start] + between.sorted { $0.share < $1.share }.map(\.place) + [end]
        }

        for number in rings.indices.dropLast() {
            let (ring, next) = (rings[number], rings[number + 1])
            for corner in 0..<count {
                let middle = (corners[corner] + corners[(corner + 1) % count]) / 2, isSide = abs(middle.x) > 0.9
                if ring.row == next.row {
                    guard !isFlush(ring, next, corner) else { continue }
                    let places = [place(next, corner), place(next, corner + 1), place(ring, corner + 1), place(ring, corner)]
                    // A ledge stretches the row of pixels that it belongs to: the one that reaches farther out on this side.
                    let isNext = middle.x > 0.1 ? next.high > ring.high : middle.x < -0.1 ? next.low < ring.low : next.width > ring.width
                    let own = isNext ? next : ring, row = Float(own.pixel), isBehind = middle.y < -0.1 && !isSide
                    let uv = places.enumerated().map { number, place -> SIMD2<Float> in
                        let along: Float = (isSide ? place.z > 0 : number < 2) ? 1 : 0, pixel = pixel(place), across = min(max(lies ? pixel.y : pixel.x, own.low), own.high)
                        let uv = lies ? SIMD2(row + along, across) : SIMD2(across, row + along)
                        return isBehind ? behind(uv) : uv
                    }
                    add(Array(zip(places, uv)).map { ($0, $1) }, patch: isBehind ? Self.back : Self.front, isFlipped: lies)
                    continue
                }
                let isBehind = !isSide && middle.y < 0, patch = isSide ? first + (middle.x > 0 ? 0 : 1) : isBehind ? Self.back : Self.front
                func textured(_ place: SIMD3<Float>) -> (place: SIMD3<Float>, uv: SIMD2<Float>) {
                    (place, isSide ? side(place, isHigh: middle.x > 0) : isBehind ? behind(pixel(place)) : pixel(place))
                }
                // One tile after the other from side to side. Where one end has more corners, the others come together in triangles beside the middle.
                let low = chain(number + 1, corner), high = chain(number, corner), steps = max(low.count, high.count) - 1
                let shift = (low: (steps - low.count + 1) / 2, high: (steps - high.count + 1) / 2)
                func link(_ chain: [SIMD3<Float>], _ step: Int) -> SIMD3<Float> { chain[min(max(step, 0), chain.count - 1)] }
                for step in 0..<steps {
                    let tile = [link(low, step - shift.low), link(low, step + 1 - shift.low), link(high, step + 1 - shift.high), link(high, step - shift.high)]
                    add(tile.map(textured), patch: patch, isFlipped: lies)
                }
            }
        }

        // Both ends have pixels of their own as well.
        for isEnd in [false, true] {
            let ring = isEnd ? rings.last! : rings[0], run = isEnd ? stretch.rows.last! : stretch.rows[0], row = isEnd ? stretch.start + length - 1 : stretch.start, deep = max(Int(depth(ring).rounded(.up)), 1)
            patches.append(StudioPatch(image: PixelImage(width: run.count, height: deep, pixels: (0..<run.count * deep).map { number in
                let away = min(number / run.count, deep - 1 - number / run.count, length - 1), place = run.lowerBound + number % run.count, other = index(isEnd ? row - away : row + away, place)
                return colors.back[other].a > 0 ? colors.back[other] : colors.back[index(row, place)]
            })))
            let outline = (0..<count).map { corner -> (SIMD3<Float>, SIMD2<Float>) in
                let place = place(ring, corner), across = lies ? Float(height) - place.y : place.x
                return (place, SIMD2(min(max(across - Float(run.lowerBound), 0), Float(run.count)), min(max(place.z + depth(ring) / 2, 0), Float(deep))))
            }
            let pieces = count == 4 ? [[0, 1, 2, 3]] : [[0, 1, 2, 3], [0, 3, 4, 7], [4, 5, 6, 7]]
            for piece in pieces { add(piece.map { outline[$0] }, patch: patches.count + 1, isFlipped: isEnd != lies) }
        }
    }
}
