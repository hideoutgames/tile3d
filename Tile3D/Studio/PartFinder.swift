import Foundation
import simd

/// Divides a sprite into the parts that somebody would build it from: head, body, arms and legs, whatever is in a hand, and a tail.
///
/// Where the sprite has dark lines, they say where a part ends. Everything else goes by where the colors change and where the shape gets narrow. It
/// only looks at the pixels, so the same sprite always gets the same parts.
nonisolated struct PartFinder {
    /// What a thing was drawn like.
    enum Kind: Sendable { case figure, animal, thing }

    private let sprite: StudioSprite
    private let width: Int
    private let height: Int
    /// The number of an area for every pixel. Lines divide areas, and belong to none. -1 for them and for whatever is clear.
    private var areas: [Int]
    private var sizes: [Int] = []
    private var bounds: [PixelRect] = []
    /// How many pixels are more than a line.
    private let count: Int

    /// A line that may be something else stays, and tells nothing about the parts.
    static func recipe(for sprite: StudioSprite) -> (recipe: StudioRecipe, kind: Kind) {
        var finder = PartFinder(sprite.isOutlineLikely ? sprite : sprite.withoutLine), found = finder.divide()
        found.recipe.keepsOutline = sprite.hasOutline && !sprite.isOutlineLikely
        found.recipe.isIsometric = sprite.box(withOutline: found.recipe.keepsOutline)?.isLikely == true
        return found
    }

    private init(_ sprite: StudioSprite) {
        (self.sprite, width, height) = (sprite, sprite.width, sprite.height)
        areas = [Int](repeating: -1, count: sprite.isSolid.count)
        count = sprite.isSolid.indices.count { sprite.isSolid[$0] && !sprite.isLine[$0] }
        for start in areas.indices where isInside(start) && areas[start] < 0 { fill(from: start) }
    }

    private func isInside(_ index: Int) -> Bool { sprite.isSolid[index] && !sprite.isLine[index] }

    private mutating func fill(from start: Int) {
        let number = sizes.count
        var open = [start], size = 0, low = PixelPoint(x: width, y: height), high = PixelPoint(x: -1, y: -1)
        areas[start] = number
        while let index = open.popLast() {
            let x = index % width, y = index / width
            (size, low, high) = (size + 1, PixelPoint(x: min(low.x, x), y: min(low.y, y)), PixelPoint(x: max(high.x, x), y: max(high.y, y)))
            for next in sprite.neighbors(index) where isInside(next) && areas[next] < 0 {
                areas[next] = number
                open.append(next)
            }
        }
        sizes.append(size)
        bounds.append(PixelRect(from: low, to: high))
    }

    /// The first and the last pixel of everything that hangs together in a row, without lines.
    private func runs(_ y: Int, where isIncluded: (Int) -> Bool = { _ in true }) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = [], start: Int?
        for x in 0...width {
            let isHere = x < width && isInside(y * width + x) && isIncluded(y * width + x)
            if isHere, start == nil { start = x }
            if !isHere, let first = start { (result, start) = (result + [first...x - 1], nil) }
        }
        return result
    }

    // MARK: Dividing

    private mutating func divide() -> (recipe: StudioRecipe, kind: Kind) {
        if let animal = animal() { return (finish(animal), .animal) }
        if let figure = figure() { return (finish(figure), .figure) }
        return (finish(thing()), .thing)
    }

    /// A part on its way: which pixels it has, and what it will be like.
    private struct Draft {
        var part: StudioPart
        var pixels: Set<Int>
        /// Who gets a line between two of them.
        var weight = 3
    }

    /// Lines go to the parts beside them, and nothing is left over.
    private func finish(_ drafts: [Draft]) -> StudioRecipe {
        let drafts = drafts.filter { !$0.pixels.isEmpty }
        var owners = [Int](repeating: -1, count: areas.count)
        for (number, draft) in drafts.enumerated() { for index in draft.pixels { owners[index] = number } }
        PartFinder.spread(&owners, over: sprite.isSolid, width: width) { drafts[$0].weight }
        return StudioRecipe(parts: drafts.map(\.part), owners: owners)
    }

    /// Gives every solid pixel without an owner to the part that most of its neighbors belong to, step by step.
    static func spread(_ owners: inout [Int], over solid: [Bool], width: Int, weight: (Int) -> Int = { _ in 1 }) {
        while true {
            var next: [(index: Int, owner: Int)] = []
            for index in owners.indices where owners[index] < 0 && solid[index] {
                var votes: [Int: Int] = [:]
                for other in StudioSprite.neighbors(index, width: width, count: owners.count) where owners[other] >= 0 { votes[owners[other], default: 0] += 2 * weight(owners[other]) }
                if votes.isEmpty { for other in StudioSprite.around(index, width: width, count: owners.count) where owners[other] >= 0 { votes[owners[other], default: 0] += weight(owners[other]) } }
                if let best = votes.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) { next.append((index, best.key)) }
            }
            guard !next.isEmpty else { return }
            for (index, owner) in next { owners[index] = owner }
        }
    }

    private func pixels(ofArea number: Int) -> Set<Int> { Set(areas.indices.filter { areas[$0] == number }) }

    private func box(_ pixels: some Sequence<Int>) -> PixelRect {
        PixelRect(around: pixels.map { PixelPoint(x: $0 % width, y: $0 / width) }) ?? PixelRect(x: 0, y: 0, width: 0, height: 0)
    }

    /// How wide some pixels are at their widest place, or how high when they lie.
    private func widest(_ pixels: Set<Int>, isLying: Bool = false) -> Int {
        var counts: [Int: Int] = [:]
        for index in pixels { counts[isLying ? index % width : index / width, default: 0] += 1 }
        return counts.values.max() ?? 1
    }

    /// The pieces that hang together, the largest one first.
    private func pieces(_ pixels: Set<Int>, touchesCorners: Bool = false) -> [Set<Int>] {
        var rest = pixels, result: [Set<Int>] = []
        for start in pixels.sorted() where rest.remove(start) != nil {
            var piece: Set<Int> = [start], open = [start]
            while let index = open.popLast() {
                for next in touchesCorners ? StudioSprite.around(index, width: width, count: areas.count) : sprite.neighbors(index) where rest.remove(next) != nil {
                    piece.insert(next)
                    open.append(next)
                }
            }
            result.append(piece)
        }
        return result.sorted { ($0.count, -($0.min() ?? 0)) > ($1.count, -($1.min() ?? 0)) }
    }

    /// The areas of one color, from the upper left corner on.
    private func shades(_ pixels: Set<Int>) -> [Set<Int>] {
        var rest = pixels, result: [Set<Int>] = []
        for start in pixels.sorted() where rest.remove(start) != nil {
            var piece: Set<Int> = [start], open = [start]
            while let index = open.popLast() {
                for next in sprite.neighbors(index) where sprite.isAlike(index, next) && rest.remove(next) != nil {
                    piece.insert(next)
                    open.append(next)
                }
            }
            result.append(piece)
        }
        return result
    }

    // MARK: Things

    /// Something without arms and legs. Loose pieces are things of their own, and a crown comes apart from its trunk.
    private func thing() -> [Draft] {
        let all = Set(sprite.isSolid.indices.filter { sprite.isSolid[$0] }), loose = pieces(all, touchesCorners: true).filter { $0.count * 16 >= all.count }
        if loose.count > 1 {
            return loose.sorted { ($0.min() ?? 0) < ($1.min() ?? 0) }.enumerated().map { draft(String(localized: "Part \($0 + 1)"), $1.filter { areas[$0] >= 0 }) }
        }
        let inside = Set(areas.indices.filter { areas[$0] >= 0 })
        guard let cut = waist(of: inside) else { return [draft(String(localized: "Body"), inside)] }
        return [draft(String(localized: "Top"), inside.filter { $0 / width < cut }), draft(String(localized: "Base"), inside.filter { $0 / width >= cut })]
    }

    /// The row where something wide stands on something narrow of another color. Nil when there is none.
    private func waist(of pixels: Set<Int>) -> Int? {
        let box = box(pixels), widths = (0..<height).map { y in (0..<width).count { pixels.contains(y * width + $0) } }
        guard box.height >= 8 else { return nil }
        // Lines between both have no pixels of their own.
        let rows = (box.y + 2..<box.maxY - 1).filter { widths[$0] > 0 }
        let found = rows.compactMap { y -> (row: Int, cost: Float)? in
            guard let before = (box.y..<y).last(where: { widths[$0] > 0 }) else { return nil }
            let above = (max(before - 2, box.y)...before).map { widths[$0] }.max()!, below = widths[y]
            guard above >= below * 2, pixels.count(where: { $0 / width >= y }) * 14 >= pixels.count else { return nil }
            let touching = (0..<width).filter { pixels.contains(before * width + $0) && pixels.contains(y * width + $0) }
            // Where a line goes all the way, that is enough. Otherwise the colors have to be others.
            let cost = before < y - 1 ? 0 : touching.reduce(Float(0)) { $0 + (sprite.isAlike(before * width + $1, y * width + $1) ? 1 : 0) } / Float(max(touching.count, 1))
            return cost < 0.4 ? (y, cost) : nil
        }
        return found.min { ($0.cost, $0.row) < ($1.cost, $1.row) }?.row
    }

    /// One part with a shape that suits it.
    private func draft(_ name: String, _ pixels: Set<Int>) -> Draft {
        let box = box(pixels), wide = widest(pixels), short = min(box.width, box.height)
        func make(_ shape: PartShape, _ depth: Int, isLying: Bool = false, _ back: PartBack = .same) -> Draft {
            Draft(part: StudioPart(name: name, shape: shape, depth: max(depth, 1), back: back, isLying: isLying), pixels: pixels)
        }
        // A face would bend around something round.
        if hasFace(pixels), short > 3 { return make(.soft, min(wide, box.height + 2) * 85 / 100, .plain) }
        let runs = (box.y..<box.maxY).map { y in self.runs(y) { pixels.contains($0) } }, middle = Float(box.x) + Float(box.width - 1) / 2
        let widths = runs.map { $0.reduce(0) { $0 + $1.count } }, usual = widths.sorted()[widths.count / 2]
        // The cap of a mushroom is nearly as wide everywhere as a board, but it has no corners.
        let isWide = box.width * 10 >= box.height * 14, hasCorners = min(widths[0], widths[widths.count - 1]) * 10 >= usual * 6
        let isStraight = widths.count { abs($0 - usual) * 8 <= usual } * 10 >= widths.count * 7 && (hasCorners || !isWide)
        let isEven = runs.count { $0.count == 1 && abs(Float($0[0].lowerBound + $0[0].upperBound) / 2 - middle) <= 1 } * 100 >= runs.count * 85
        // Whatever leaves most of its box empty is a sword, a key or a leaf.
        if short <= 3 || pixels.count * 2 < box.width * box.height { return make(.flat, short / 5) }
        // Chests and crates are boxes, and doors and banners are not.
        if isStraight { return box.height * 10 > box.width * 15 || isWide ? make(.flat, short / 5) : make(.block, wide * 7 / 10) }
        // Apples and spots would be stretched around something round.
        if isEven { return make(spots(in: pixels).count > 3 ? .block : .round, wide) }
        // A car or a fish was drawn from the side.
        if isWide { return make(.soft, box.height * 9 / 10, isLying: true) }
        return make(.flat, short / 4)
    }

    /// Whether two small things of the same height are in the middle of something else, such as eyes.
    private func hasFace(_ pixels: Set<Int>) -> Bool { !eyes(in: pixels).isEmpty }

    /// Two of these spots that look the same, side by side.
    private func eyes(in pixels: Set<Int>) -> [Set<Int>] {
        // Darker than what is around them, or they are rivets.
        let spots = spots(in: pixels).filter { spot in
            let around = Set(spot.flatMap { sprite.neighbors($0) }).subtracting(spot)
            return !around.isEmpty && mainTone(spot).x < mainTone(around).x - 0.15
        }
        return spots.filter { spot in
            let own = box(spot)
            return spots.contains { other in
                let box = box(other)
                return other != spot && box.y == own.y && box.height == own.height && box.width == own.width && abs(box.x - own.x) >= own.width + 1
                    && StudioSprite.gap(mainTone(spot), mainTone(other)) < 0.05
            }
        }
    }

    /// Small areas of another color that do not reach the edge.
    private func spots(in pixels: Set<Int>) -> [Set<Int>] {
        shades(pixels).filter { piece in
            piece.count * 16 <= max(pixels.count, 48) && piece.allSatisfy { index in
                let beside = sprite.neighbors(index)
                return beside.count == 4 && beside.allSatisfy(pixels.contains)
            }
        }
    }

    // MARK: Figures

    /// Somebody seen from the front, who has a head above a body. Nil when there is no such thing.
    private func figure() -> [Draft]? {
        guard height * 10 >= width * 9, height >= 10 else { return nil }
        let legs = legs(), foot = legs.map { box($0.left.union($0.right)).y } ?? height
        guard let whole = head() else { return nil }
        /// Everything else, and what of that stands below the head in the middle.
        func remainder(_ head: Set<Int>) -> (rest: Set<Int>, trunk: Set<Int>?) {
            var rest = Set(areas.indices.filter { areas[$0] >= 0 }).subtracting(head)
            if let legs { rest.subtract(legs.left.union(legs.right)) }
            let headBox = box(head), middle = headBox.x + headBox.width / 2
            let trunk = pieces(rest).first { piece in
                let box = box(piece)
                return box.x <= middle && box.maxX >= middle && box.maxY > headBox.y + headBox.height / 2
            }
            return (rest, trunk.flatMap { $0.count * 14 >= count ? $0 : nil })
        }
        var head = legs.map { whole.subtracting($0.left.union($0.right)) } ?? whole, (rest, trunk) = remainder(head)
        // Without a line between them, the head ends at the neck.
        if trunk == nil, let neck = neck(in: head, above: foot) {
            head = pieces(head.filter { $0 / width < neck }).first ?? head
            (rest, trunk) = remainder(head)
        }
        // Whoever has neither legs nor a face is a bottle or a tree. Without a face, something low and wide with two feet is a table or a mushroom.
        let headBox = box(head), middle = headBox.x + headBox.width / 2
        guard let trunk, hasFace(head) || legs != nil && height * 10 >= headBox.width * 13, touches(head, trunk) else { return nil }
        rest.subtract(trunk)
        // Without lines, a shield would be a part of the body, and only its color tells.
        var body = trunk, things = sprite.hasOutline ? [] : carried(by: trunk, around: middle, skin: skin(of: head))
        for thing in things { body.subtract(thing) }
        var arms = arms(of: body, around: middle)
        if arms.isEmpty, let skin = skin(of: head) { arms = sleeves(of: body, around: middle, skin: skin) }
        body.subtract(arms)

        // Skin and sleeves beside the body are arms as well, and everything else is something that somebody holds or wears.
        var limbs = arms
        let bodyBox = box(body)
        for piece in pieces(rest) {
            let box = box(piece)
            if box.x > bodyBox.x, box.maxX < bodyBox.maxX, box.y >= bodyBox.y, box.maxY <= bodyBox.maxY { body.formUnion(piece) } else if isArm(piece, body: body, face: head) { limbs.formUnion(piece) } else { things.append(piece) }
        }
        things = things.filter { $0.count >= 3 }
        takeGrips(from: &limbs, to: &things, own: [mainTone(body), skin(of: head)].compactMap(\.self))
        let bodyWidth = widest(body), headWidth = widest(head), depth = max((bodyWidth * 65 + 50) / 100, 2)
        var drafts = [
            Draft(part: StudioPart(name: String(localized: "Head"), shape: .block, depth: max(headWidth * 85 / 100, 2)), pixels: head),
            Draft(part: StudioPart(name: String(localized: "Body"), shape: .block, depth: depth), pixels: body, weight: 6)
        ]
        if !limbs.isEmpty {
            let all = pieces(limbs), wide = all.map { widest($0) }.max() ?? 1
            // The other arm is often hidden behind a shield.
            let sides = Set(all.map { let box = box($0); return box.x + box.maxX < bodyBox.x + bodyBox.maxX })
            drafts.append(Draft(part: StudioPart(name: sides.count == 1 ? String(localized: "Arm") : String(localized: "Arms"), shape: .block, depth: max(min(wide + 1, depth), 1)), pixels: limbs))
        }
        if let legs {
            let wide = max(widest(legs.left), widest(legs.right))
            drafts.append(Draft(part: StudioPart(name: String(localized: "Legs"), shape: .block, depth: max(min(wide + 1, depth), 1)), pixels: legs.left.union(legs.right)))
        }
        for (number, thing) in things.enumerated() {
            let box = box(thing), name = number == 0 ? String(localized: "Item") : String(localized: "Item \(number + 1)")
            drafts.append(Draft(part: StudioPart(name: name, shape: .flat, depth: max(min(box.width, box.height) / 3, 1), back: .same), pixels: thing, weight: 1))
        }
        return drafts
    }

    /// Whether there is nothing but a line between two of them.
    private func touches(_ a: Set<Int>, _ b: Set<Int>) -> Bool {
        let around = { [width, areas] in StudioSprite.around($0, width: width, count: areas.count) }
        return across(a, around).contains { around($0).contains(where: b.contains) }
    }

    /// Some pixels, and the line that they touch from one side to the other.
    private func across(_ pixels: Set<Int>, _ next: (Int) -> [Int]) -> Set<Int> {
        (0..<sprite.lineWidth).reduce(pixels) { all, _ in all.union(all.flatMap(next).filter { sprite.isLine[$0] }) }
    }

    /// Large areas at the side of a body that have another color than it.
    private func carried(by trunk: Set<Int>, around middle: Int, skin: SIMD3<Float>?) -> [Set<Int>] {
        let clothes = mainTone(trunk)
        var result: [Set<Int>] = []
        for piece in shades(trunk) {
            let tone = mainTone(piece), box = box(piece)
            guard piece.count * 25 >= count, box.maxX <= middle || box.x > middle, StudioSprite.gap(tone, clothes) > 0.075, skin.map({ StudioSprite.gap(tone, $0) > 0.05 }) ?? true else { continue }
            // Together with whatever is drawn on it.
            let ends = Dictionary(grouping: piece) { $0 / width }.mapValues { ($0.min()!, $0.max()!) }
            result.append(piece.union(trunk.filter { index in ends[index / width].map { $0.0 < index && index < $0.1 } ?? false }))
        }
        return result
    }

    /// Without lines, hands tell where the arms are: right above them.
    private func sleeves(of trunk: Set<Int>, around middle: Int, skin: SIMD3<Float>) -> Set<Int> {
        let hands = pieces(trunk.filter { StudioSprite.gap(sprite.tones[$0], skin) < 0.05 }).filter { hand in
            let own = box(hand), whole = box(trunk)
            return hand.count >= 2 && hand.count * 14 <= count && own.width * 3 <= whole.width && (own.x <= whole.x + 1 && own.maxX <= middle || own.maxX >= whole.maxX - 1 && own.x > middle)
        }
        return hands.reduce(into: []) { result, hand in
            let own = box(hand)
            for x in own.x..<own.maxX {
                var y = own.maxY - 1
                while y >= 0, trunk.contains(y * width + x) {
                    result.insert(y * width + x)
                    y -= 1
                }
            }
        }
    }

    /// Two columns at the lower end, as far up as they stay apart.
    private func legs() -> (left: Set<Int>, right: Set<Int>)? {
        guard let bottom = (0..<height).last(where: { !runs($0).isEmpty }) else { return nil }
        let feet = runs(bottom).sorted { $0.count > $1.count }.prefix(2).sorted { $0.lowerBound < $1.lowerBound }
        guard feet.count == 2, min(feet[0].count, feet[1].count) * 5 >= max(feet[0].count, feet[1].count) * 3, feet[1].lowerBound - feet[0].upperBound - 1 <= max(width / 3, 2) else { return nil }
        var (left, right) = (feet[0], feet[1]), first: Set<Int> = [], second: Set<Int> = [], rows = 0
        for y in (0...bottom).reversed() {
            let here = runs(y), a = here.filter { $0.overlaps(left) }, b = here.filter { $0.overlaps(right) }
            // Where they meet, or where one of them gets much wider, there is more than a leg.
            guard a.count == 1, b.count == 1, a[0] != b[0], a[0].count <= feet[0].count + 3, b[0].count <= feet[1].count + 3 else { break }
            (left, right, rows) = (a[0], b[0], rows + 1)
            first.formUnion(left.map { y * width + $0 })
            second.formUnion(right.map { y * width + $0 })
        }
        return rows >= 2 && rows * 2 <= height ? (first, second) : nil
    }

    /// The largest area at the upper end, with everything small that is a part of it.
    private func head() -> Set<Int>? {
        let candidates = sizes.indices.filter { bounds[$0].y * 100 <= height * 30 && bounds[$0].x * 100 <= width * 60 && bounds[$0].maxX * 100 >= width * 40 }
        guard let area = candidates.max(by: { sizes[$0] < sizes[$1] }), sizes[area] * 9 >= count else { return nil }
        var head = pixels(ofArea: area)
        let box = bounds[area]
        for other in sizes.indices where other != area && bounds[other].x >= box.x && bounds[other].maxX <= box.maxX {
            // Something that floats above it, such as a plume or a halo, goes with it as well.
            if bounds[other].maxY <= box.y + box.height / 2 || bounds[other].y >= box.y && bounds[other].maxY <= box.maxY { head.formUnion(pixels(ofArea: other)) }
        }
        return head
    }

    /// The row where the body begins: the colors change there all the way, or it is narrow.
    private func neck(in pixels: Set<Int>, above foot: Int) -> Int? {
        let box = box(pixels), rows = box.y + max(box.height / 5, 2)..<min(box.maxY - 2, foot, box.y + box.height * 7 / 10), wide = Float(widest(pixels))
        guard !rows.isEmpty else { return nil }
        func cost(_ y: Int) -> Float {
            (box.x..<box.maxX).reduce(0) { sum, x in
                let (above, below) = ((y - 1) * width + x, y * width + x)
                guard pixels.contains(above), pixels.contains(below) else { return sum }
                return sum + (sprite.isAlike(above, below) ? 1 : 0.3)
            }
        }
        // Halfway is the most likely place.
        let best = rows.min { a, b in
            func total(_ y: Int) -> Float { cost(y) / wide + abs(Float(y - box.y) / Float(box.height) - 0.45) * 0.5 }
            return total(a) < total(b)
        }
        return best.flatMap { cost($0) / wide < 0.62 ? $0 : nil }
    }

    /// What hangs down on both sides of a body, where a line or a gap goes along it.
    private func arms(of trunk: Set<Int>, around middle: Int) -> Set<Int> {
        let box = box(trunk)
        var result: Set<Int> = []
        for side in [-1, 1] {
            let outer = side < 0 ? box.x : box.maxX - 1
            var best: (score: Int, pixels: Set<Int>) = (0, [])
            for column in stride(from: outer - side, to: middle, by: -side).prefix(box.width * 35 / 100 + 1) {
                let beyond = trunk.filter { side < 0 ? $0 % width < column : $0 % width > column }
                // From row to row as long as something is there. The lower end of a coat reaches out again, but that is no arm.
                var rows: [Int] = []
                func finish() {
                    let apart = rows.count { y in
                        let index = y * width + column
                        return sprite.isLine[index] || !sprite.isSolid[index]
                    }
                    if rows.count >= 2, apart >= 2, apart * 5 >= rows.count * 2, apart > best.score { best = (apart, beyond.filter { rows.contains($0 / width) }) }
                    rows = []
                }
                for y in box.y..<box.maxY { if (box.x..<box.maxX).contains(where: { beyond.contains(y * width + $0) }) { rows.append(y) } else { finish() } }
                finish()
            }
            // An arm is no half of the body.
            if best.pixels.count >= 3, best.pixels.count * 5 <= trunk.count * 2 { result.formUnion(best.pixels) }
        }
        return result
    }

    /// A grip and a guard are drawn on the hand, but they belong to the sword. Moves whatever of the limbs has none of their colors and touches a thing.
    private func takeGrips(from limbs: inout Set<Int>, to things: inout [Set<Int>], own: [SIMD3<Float>]) {
        var areas = shades(limbs).filter { area in !own.contains { StudioSprite.gap($0, mainTone(area)) < 0.045 } }
        for number in things.indices {
            while let next = areas.firstIndex(where: { area in
                // Right beside it, or on the other side of a line.
                across(area, sprite.neighbors).contains { sprite.neighbors($0).contains(where: things[number].contains) }
            }) {
                things[number].formUnion(areas[next])
                limbs.subtract(areas[next])
                areas.remove(at: next)
            }
        }
    }

    /// Whether something beside a body has mostly the colors of its clothes or of a face.
    private func isArm(_ piece: Set<Int>, body: Set<Int>, face: Set<Int>) -> Bool {
        let own = mainTone(piece), box = box(piece)
        guard piece.count >= 3, piece.count * 3 <= count, box.height * 100 <= height * 60 else { return false }
        return [mainTone(body), skin(of: face)].compactMap(\.self).contains { StudioSprite.gap(own, $0) < 0.06 }
    }

    /// The color around the eyes.
    private func skin(of face: Set<Int>) -> SIMD3<Float>? {
        let eyes = eyes(in: face), around = Set(eyes.flatMap { spot in spot.flatMap { sprite.neighbors($0) }.filter { !spot.contains($0) } })
        return around.isEmpty ? nil : mainTone(around)
    }

    private func mainTone(_ pixels: Set<Int>) -> SIMD3<Float> {
        var counts: [SIMD3<Float>: Int] = [:]
        for index in pixels { counts[sprite.tones[index], default: 0] += 1 }
        // Colors that are there equally often need an order too.
        return counts.max { ($0.value, $0.key.x, $0.key.y) < ($1.value, $1.key.x, $1.key.y) }?.key ?? .zero
    }

    // MARK: Animals

    /// Something on legs that was drawn from the side. Nil when there is no such thing.
    private func animal() -> [Draft]? {
        guard width * 10 >= height * 12, let bottom = (0..<height).last(where: { !runs($0).isEmpty }) else { return nil }
        let feet = runs(bottom)
        guard feet.count >= 2, feet.count <= 4, feet.last!.upperBound - feet[0].lowerBound + 1 >= width * 3 / 10, feet.allSatisfy({ $0.count * 3 <= width }) else { return nil }
        // Legs go up to where all of them hang together.
        var belly = bottom + 1
        for y in (0...bottom).reversed() {
            let here = runs(y).filter { run in run.lowerBound <= feet.last!.upperBound && run.upperBound >= feet[0].lowerBound }
            if here.contains(where: { $0.contains(feet[0].upperBound) && $0.contains(feet.last!.lowerBound) }) { break }
            belly = y
        }
        guard belly <= bottom, belly > height / 4 else { return nil }
        let all = Set(areas.indices.filter { areas[$0] >= 0 }), legs = all.filter { index in index / width >= belly && feet.contains { abs(index % width - ($0.lowerBound + $0.upperBound) / 2) <= $0.count } }
        guard legs.count >= 4 else { return nil }
        var rest = all.subtracting(legs)

        // The back is as high as the body is between its legs.
        let between = (feet[0].upperBound + 1)..<max(feet.last!.lowerBound, feet[0].upperBound + 2)
        let heights = between.compactMap { x in (0..<height).first { rest.contains($0 * width + x) } }.sorted()
        guard let back = heights.isEmpty ? nil : heights[heights.count / 2], back > 0 else { return nil }
        let left = rest.filter { $0 % width <= feet[0].upperBound && $0 / width < back }, right = rest.filter { $0 % width >= feet.last!.lowerBound && $0 / width < back }
        guard max(left.count, right.count) * 12 >= count else { return nil }
        let looksRight = right.count >= left.count, high = looksRight ? right : left, headTop = box(high), bodyHeight = belly - back
        // A head hangs down in front of the body as well.
        let chin = min(back + max(bodyHeight * 6 / 10, 1), belly), front = looksRight ? feet.last!.upperBound + 1 : feet[0].lowerBound - 1
        let head = rest.filter { index in
            let x = index % width, y = index / width
            return y < back ? high.contains(index) : y < chin && (looksRight ? x >= front - 1 && x >= headTop.x : x <= front + 1 && x < headTop.maxX)
        }
        rest.subtract(head)
        let tail = rest.filter { looksRight ? $0 % width < feet[0].lowerBound : $0 % width > feet.last!.upperBound }
        let hasTail = tail.count >= 3
        if hasTail { rest.subtract(tail) }

        let depth = max(widest(rest, isLying: true), 3), legWidth = feet.map(\.count).max() ?? 1
        var drafts = [
            Draft(part: StudioPart(name: String(localized: "Head"), shape: .soft, depth: max(widest(head, isLying: true) * 7 / 10, 2), back: .same, isLying: true), pixels: head),
            Draft(part: StudioPart(name: String(localized: "Body"), shape: .soft, depth: depth, back: .same, isLying: true), pixels: rest, weight: 6),
            Draft(part: StudioPart(name: String(localized: "Legs"), shape: .soft, depth: max(min(legWidth, depth / 2), 1), back: .same, isPaired: feet.count == 2), pixels: legs)
        ]
        if hasTail { drafts.append(Draft(part: StudioPart(name: String(localized: "Tail"), shape: .soft, depth: max(min(widest(tail, isLying: true), depth) * 7 / 10, 1), back: .same, isLying: true), pixels: tail)) }
        return drafts
    }
}
