import Foundation
import simd
@testable import Tile3D

/// A small adventurer with sword, shield and scarf. Looks along positive z.
///
/// Everything is made of whole boxes that follow one bone each, so pixels stay square in every pose. All numbers are pixels.
struct Hero {
    private var layers: [(name: String, mesh: Mesh)] = []
    private var skeleton = Skeleton()
    private var page = Page()

    static func project() -> Project {
        var hero = Hero()
        hero.build()
        var project = Scene.project("hero", [Thing("Hero", hero.layers.map { layer in
            var shape = Sculptor()
            shape.mesh = layer.mesh
            return .init(layer.name, shape)
        })])
        project.sheets = [.hero, .tileSet]
        project.skeleton = hero.skeleton
        project.clips = HeroMotion(hero.skeleton, places: hero.layers.flatMap { $0.mesh.vertices.map(\.position) }).clips()
        return project
    }

    // MARK: Tools

    /// Hands out room on the hero's sheet. Every part of the body has a cell of its own, which fills up like lines of text.
    private struct Page {
        static let cell = 32
        private var corner = SIMD2(0, 0), next = SIMD2(0, 0), line = 0

        mutating func turn(to column: Int, _ row: Int) { (corner, next, line) = (SIMD2(column, row) &* Self.cell, SIMD2(0, 0), 0) }

        /// Leaves room for a picture.
        mutating func skip(to x: Int, _ y: Int) { (next, line) = (SIMD2(x, y), 0) }

        /// Starts a new line if the sides of a small box would not fit next to each other.
        mutating func keepTogether(_ width: Int) {
            if width < 18, next.x + width > Self.cell { (next, line) = (SIMD2(0, next.y + line), 0) }
        }

        mutating func place(_ width: Int, _ height: Int) -> SIMD2<Int> {
            if next.x + width > Self.cell { (next, line) = (SIMD2(0, next.y + line), 0) }
            precondition(next.x + width <= Self.cell && next.y + height <= Self.cell, "The cell at \(corner) is full")
            defer { (next.x, line) = (next.x + width, max(line, height)) }
            return corner &+ next
        }
    }

    private mutating func bone(_ name: String, _ role: BoneRole? = nil, _ parent: Int?, _ head: SIMD3<Float>, _ tail: SIMD3<Float>) -> Int {
        skeleton.add(name: name, role: role, parent: parent, head: head / 16, tail: tail / 16)
    }

    /// Adds a box. Sides that nobody can see have no place on the sheet.
    private mutating func box(_ low: SIMD3<Float>, _ size: SIMD3<Float>, _ bone: Int, without hidden: Set<BlockSide> = []) {
        var piece = Sculptor()
        piece.sheet = Sheet.hero.id
        let sides = [BlockSide.left, .front, .right, .back, .top, .bottom].filter { !hidden.contains($0) }.map { side in
            let (right, up) = Sculptor.axes(side)
            return (side: side, width: Int(dot(simd_abs(right), size)), height: Int(dot(simd_abs(up), size)))
        }
        page.keepTogether(sides.reduce(0) { $0 + $1.width })
        for (side, width, height) in sides {
            let place = page.place(width, height)
            piece.quad(side.corners.map { low + $0 * size }, x: place.x, y: place.y, width: width, height: height)
        }
        add(piece, to: bone)
    }

    private mutating func add(_ piece: Sculptor, to bone: Int) {
        var mesh = piece.mesh
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.setWeight(1, of: bone) }
        layers[layers.count - 1].mesh.append(mesh)
    }

    private mutating func layer(_ name: String, _ column: Int, _ row: Int) {
        layers.append((name, Mesh()))
        page.turn(to: column, row)
    }

    // MARK: Body

    private mutating func build() {
        let hips = bone("Hips", .hips, nil, SIMD3(0, 12, 0), SIMD3(0, 15, 0))
        let chest = bone("Chest", .spine, hips, SIMD3(0, 15, 0), SIMD3(0, 24, 0))
        let head = bone("Head", .head, chest, SIMD3(0, 24, 0), SIMD3(0, 42, 0))
        buildHead(head)
        buildHair(head)
        buildBody(hips, chest)
        let hands = buildLimbs(hips, chest)
        buildScarf(chest)
        buildSword(hands.right)
        buildShield(hands.left)
    }

    private mutating func buildHead(_ head: Int) {
        layer("Head", 0, 0)
        box(SIMD3(-7, 25, -6), SIMD3(14, 13, 13), head, without: [.top, .back])
        for x in [Float(7), -8] { box(SIMD3(x, 28, -1), SIMD3(1, 3, 2), head, without: [x > 0 ? .left : .right, .top]) }
        // Closed eyes wait inside of the head. They only come out to blink.
        let lids = bone("Eyelids", nil, head, SIMD3(0, 31, 6), SIMD3(0, 31, 8))
        box(SIMD3(-5, 28, 5), SIMD3(10, 5, 1), lids, without: [.left, .right, .back, .top, .bottom])
    }

    /// Locks lie on top of each other, so the hair has depth from every side. It is parted on the left.
    private mutating func buildHair(_ head: Int) {
        layer("Hair", 1, 0)
        box(SIMD3(-8, 36, -7), SIMD3(16, 4, 15), head)
        page.turn(to: 2, 0)
        // Locks fall to both sides of the parting.
        box(SIMD3(-7, 40, 2), SIMD3(9, 1, 5), head, without: [.bottom])
        box(SIMD3(-6, 40, -2), SIMD3(8, 2, 4), head, without: [.bottom])
        box(SIMD3(-7, 40, -6), SIMD3(9, 1, 4), head, without: [.bottom])
        box(SIMD3(3, 40, 1), SIMD3(4, 1, 5), head, without: [.bottom])
        box(SIMD3(4, 40, -5), SIMD3(3, 1, 5), head, without: [.bottom])
        // Two tufts that no comb can tame
        for (low, size) in [(SIMD3<Float>(-4, 40, -8), SIMD3<Float>(3, 3, 3)), (SIMD3(-5, 42, -10), SIMD3(2, 2, 3)), (SIMD3(-1, 40, -8), SIMD3(2, 2, 3)), (SIMD3(0, 41, -9), SIMD3(2, 2, 2))] {
            box(low, size, head)
        }
        // The fringe
        page.turn(to: 3, 0)
        box(SIMD3(-9, 35, 5), SIMD3(4, 4, 4), head)
        box(SIMD3(6, 35, 5), SIMD3(3, 4, 4), head)
        box(SIMD3(-5, 36, 7), SIMD3(3, 3, 3), head, without: [.back])
        box(SIMD3(3, 36, 7), SIMD3(3, 3, 3), head, without: [.back])
        box(SIMD3(-2, 36, 7), SIMD3(3, 3, 2), head, without: [.back])
        box(SIMD3(1, 35, 7), SIMD3(2, 4, 2), head, without: [.back])
        // Its tips curve in, so that no shadow falls on the eyes.
        box(SIMD3(-9, 32, 5), SIMD3(4, 3, 3), head, without: [.top])
        box(SIMD3(6, 32, 5), SIMD3(3, 3, 3), head, without: [.top])
        box(SIMD3(-5, 33, 7), SIMD3(3, 3, 1), head, without: [.back, .top])
        box(SIMD3(3, 34, 7), SIMD3(3, 2, 1), head, without: [.back, .top])
        box(SIMD3(-2, 34, 7), SIMD3(3, 2, 1), head, without: [.back, .top])
        // Above and behind the ears
        page.turn(to: 0, 1)
        box(SIMD3(-8, 31, -2), SIMD3(1, 5, 7), head, without: [.right, .top])
        box(SIMD3(7, 31, -2), SIMD3(1, 5, 7), head, without: [.left, .top])
        box(SIMD3(-9, 27, -7), SIMD3(3, 9, 5), head, without: [.right])
        box(SIMD3(6, 27, -7), SIMD3(3, 9, 5), head, without: [.left])
        // The back
        page.turn(to: 1, 1)
        box(SIMD3(-8, 31, -9), SIMD3(16, 7, 2), head, without: [.front])
        box(SIMD3(-7, 26, -8), SIMD3(14, 5, 2), head, without: [.front, .top])
        box(SIMD3(-6, 23, -8), SIMD3(3, 3, 2), head, without: [.top])
        box(SIMD3(-2, 24, -8), SIMD3(3, 2, 2), head, without: [.top])
        box(SIMD3(2, 23, -8), SIMD3(4, 3, 2), head, without: [.top])
    }

    private mutating func buildBody(_ hips: Int, _ chest: Int) {
        layer("Body", 2, 1)
        box(SIMD3(-5, 14, -3.5), SIMD3(10, 9, 7), chest, without: [.top, .bottom])
        box(SIMD3(-5.5, 13, -4), SIMD3(11, 2, 8), hips, without: [.bottom])
        page.turn(to: 3, 1)
        box(SIMD3(-6, 11, -4.5), SIMD3(12, 2, 9), hips)
        box(SIMD3(-2, 12, 4), SIMD3(4, 4, 1), hips, without: [.back])
        box(SIMD3(-5.5, 10, 4), SIMD3(3, 4, 3), hips, without: [.back])
    }

    private mutating func buildLimbs(_ hips: Int, _ chest: Int) -> (left: Int, right: Int) {
        var hands: [Int] = []
        for (side, x) in [("L", Float(9)), ("R", -9)] {
            page.turn(to: x > 0 ? 0 : 1, 2)
            let upper = bone("Upper Arm.\(side)", .upperArm, chest, SIMD3(x, 21, 0), SIMD3(x, 17.5, 0))
            let lower = bone("Forearm.\(side)", .forearm, upper, SIMD3(x, 17.5, 0), SIMD3(x, 13.5, 0))
            let hand = bone("Hand.\(side)", nil, lower, SIMD3(x, 13.5, 0), SIMD3(x, 10, 0))
            box(SIMD3(x - 3, 21, -3), SIMD3(6, 3, 6), upper)
            box(SIMD3(x - 2.5, 17, -2.5), SIMD3(5, 6, 5), upper, without: [.top])
            box(SIMD3(x - 2, 13, -2), SIMD3(4, 5, 4), lower, without: [.top, .bottom])
            box(SIMD3(x - 2.5, 10, -2.5), SIMD3(5, 4, 5), hand)
            hands.append(hand)
        }
        for (side, x) in [("L", Float(3)), ("R", -3)] {
            page.turn(to: x > 0 ? 2 : 3, 2)
            let upper = bone("Thigh.\(side)", .thigh, hips, SIMD3(x, 12, 0), SIMD3(x, 7, 0))
            let lower = bone("Shin.\(side)", .shin, upper, SIMD3(x, 7, 0), SIMD3(x, 3, 0))
            let foot = bone("Foot.\(side)", .foot, lower, SIMD3(x, 3, 0), SIMD3(x, 1, 5))
            box(SIMD3(x - 2, 6.5, -2), SIMD3(4, 6, 4), upper)
            box(SIMD3(x - 2.5, 6, -2.5), SIMD3(5, 2, 5), lower)
            box(SIMD3(x - 2, 2, -2), SIMD3(4, 4, 4), lower, without: [.top, .bottom])
            box(SIMD3(x - 2.5, 0, -2.5), SIMD3(5, 3, 6), foot)
            box(SIMD3(x - 2.5, 0, 3.5), SIMD3(5, 2, 2), foot, without: [.back])
        }
        return (hands[0], hands[1])
    }

    // MARK: Things

    /// Two loose ends hang down the back, each with three joints.
    private mutating func buildScarf(_ chest: Int) {
        layer("Scarf", 0, 3)
        box(SIMD3(-6, 21, -4.5), SIMD3(12, 4, 10), chest)
        page.turn(to: 1, 3)
        box(SIMD3(-3, 18, 3), SIMD3(5, 3, 2), chest, without: [.back, .top])
        box(SIMD3(-3, 19, -6.5), SIMD3(5, 4, 2), chest, without: [.front])
        for (side, x, z, length) in [("R", Float(-5), Float(-7.5), Float(5)), ("L", 0, -8.5, 4)] {
            var parent = chest
            for part in 0..<3 {
                let top = 20.5 - Float(part) * length, middle = SIMD3(x + 2, top, z + 0.5)
                parent = bone("Scarf \(part + 1).\(side)", .link, parent, middle, middle - SIMD3(0, length, 0))
                box(SIMD3(x, top - length, z), SIMD3(4, length, 1), parent)
            }
        }
    }

    private mutating func buildSword(_ hand: Int) {
        layer("Sword", 2, 3)
        box(SIMD3(-10, 10, 5), SIMD3(2, 4, 16), hand, without: [.back])
        box(SIMD3(-11, 8, 3), SIMD3(4, 8, 2), hand)
        box(SIMD3(-10, 11, 21), SIMD3(2, 2, 2), hand, without: [.back])
        box(SIMD3(-10, 11, -3), SIMD3(2, 2, 6), hand, without: [.front])
        box(SIMD3(-10.5, 10.5, -5), SIMD3(3, 3, 2), hand)
    }

    private mutating func buildShield(_ hand: Int) {
        layer("Shield", 3, 3)
        var disc = Sculptor()
        disc.sheet = Sheet.hero.id
        // A round board with a raised rim. The arm is behind it.
        let left = 3 * Page.cell, top = 3 * Page.cell, side = 14
        disc.cutout(PixelRect(x: left, y: top, width: side, height: side), of: .hero, back: PixelRect(x: left + 16, y: top, width: side, height: side),
                    origin: SIMD3(13, 7, 7), right: -.forward, up: .up)
        disc.cutout(PixelRect(x: left, y: top + 16, width: side, height: side), of: .hero, hasBack: false, origin: SIMD3(14, 7, 7), right: -.forward, up: .up)
        add(disc, to: hand)
        page.skip(to: 14, 16)
        box(SIMD3(13, 12, -2), SIMD3(1, 4, 4), hand, without: [.left])
        box(SIMD3(14, 13, -1), SIMD3(1, 2, 2), hand, without: [.left])
    }
}
