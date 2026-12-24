import Foundation
import simd

/// Plain bodies of many kinds and proportions, for trying out skeletons and motions by hand. The tests measure the same ones.
nonisolated enum TestModel: Hashable, Sendable {
    /// Separate boxes, the way people place blocks that they stretch.
    case figure
    /// Whole blocks that touch become one closed shape, the way the block tool builds.
    case joined
    /// A layer for every part.
    case layered
    case armsOut
    /// On a small body with stubby legs.
    case bigHead
    /// The sword reaches further than the arms and only exists on one side.
    case fighter(Facing)
    case horse
    case dog(Facing)
    case bird, snake, crate

    /// How they stand in the scene: people in the back, and what is lower in front of them.
    static let rows: [[TestModel]] = [
        [.figure, .joined, .layered, .armsOut, .bigHead, .fighter(.front), .fighter(.left)],
        [.horse, .dog(.front), .dog(.right), .bird, .snake, .crate]
    ]

    var name: String {
        switch self {
        case .figure: String(localized: "Figure")
        case .joined: String(localized: "Joined Figure")
        case .layered: String(localized: "Layered Figure")
        case .armsOut: String(localized: "Arms Out")
        case .bigHead: String(localized: "Big Head")
        case .fighter(let facing): facing == .front ? String(localized: "Fighter") : String(localized: "Turned Fighter")
        case .horse: String(localized: "Horse")
        case .dog(let facing): facing == .front ? String(localized: "Dog") : String(localized: "Turned Dog")
        case .bird: String(localized: "Bird")
        case .snake: String(localized: "Snake")
        case .crate: String(localized: "Crate")
        }
    }

    var kind: SkeletonKind {
        switch self {
        case .figure, .joined, .layered, .armsOut, .bigHead, .fighter: .person
        case .horse, .dog: .animal
        case .bird: .bird
        case .snake: .chain
        case .crate: .object
        }
    }

    // MARK: Shape

    /// Corners in pixels, and the number of a tile on the sheet of plain colors.
    private typealias Box = (low: SIMD3<Float>, high: SIMD3<Float>, tile: Int)

    static let pixel: Float = 1 / 16, shirt = 16
    private static let skin = 3, trousers = 24, shoes = 41, fur = 42, dark = 45, red = 19, beak = 20, feathers = 21, wing = 13

    /// The same on both sides, the left one first.
    private static func pair(_ low: SIMD3<Float>, _ high: SIMD3<Float>, _ tile: Int) -> [Box] {
        [(low, high, tile), (SIMD3(-high.x, low.y, low.z), SIMD3(-low.x, high.y, high.z), tile)]
    }

    private var boxes: [Box] {
        switch self {
        case .figure:
            [(SIMD3(-4, 24, -4), SIMD3(4, 32, 4), 11), (SIMD3(-4, 12, -2), SIMD3(4, 24, 2), Self.shirt)]
                + Self.pair(SIMD3(4, 12, -2), SIMD3(8, 24, 2), 11) + Self.pair(SIMD3(0, 0, -2), SIMD3(4, 12, 2), 32)
        case .joined:
            Self.pair(SIMD3(0, 0, 0), SIMD3(4, 12, 4), Self.trousers) + [(SIMD3(-4, 12, 0), SIMD3(4, 24, 4), Self.shirt)]
                + Self.pair(SIMD3(4, 12, 0), SIMD3(8, 24, 4), Self.skin) + [(SIMD3(-4, 24, -4), SIMD3(4, 32, 4), Self.skin)]
        case .layered: parts.map(\.box)
        case .armsOut:
            Self.pair(SIMD3(1, 0, -2), SIMD3(5, 12, 2), Self.trousers) + [(SIMD3(-5, 12, -3), SIMD3(5, 24, 3), Self.shirt)]
                + Self.pair(SIMD3(5, 20, -2), SIMD3(18, 24, 2), Self.skin)
                + [(SIMD3(-4, 25, -4), SIMD3(4, 33, 4), Self.skin), (SIMD3(-1, 24, -1), SIMD3(1, 25, 1), Self.skin)]
        case .bigHead:
            Self.pair(SIMD3(0.5, 0, -2), SIMD3(3.5, 4, 3), Self.shoes) + [(SIMD3(-4, 4, -3), SIMD3(4, 11, 3), Self.red)]
                + Self.pair(SIMD3(4, 5, -1.5), SIMD3(6, 10, 1.5), Self.skin) + [(SIMD3(-7, 11, -6), SIMD3(7, 23, 6), Self.skin)]
        case .fighter:
            Self.pair(SIMD3(0, 0, -2), SIMD3(4, 12, 2), Self.trousers) + Self.pair(SIMD3(0, 0, 2), SIMD3(4, 3, 4), Self.shoes)
                + [(SIMD3(-4, 12, -2), SIMD3(4, 24, 2), Self.shirt)] + Self.pair(SIMD3(4, 12, -2), SIMD3(8, 24, 2), Self.skin)
                + [(SIMD3(-4, 24, -4), SIMD3(4, 32, 4), Self.skin), (SIMD3(-7, 11, 2), SIMD3(-5, 13, 18), Self.dark)]
        case .horse:
            [Float(7), -10].flatMap { z in Self.pair(SIMD3(1, 0, z), SIMD3(4, 6, z + 3), Self.fur) + Self.pair(SIMD3(1, 6, z), SIMD3(4, 13, z + 3), Self.fur) }
                + [(SIMD3(-5, 13, -11), SIMD3(5, 22, 11), Self.fur), (SIMD3(-2, 20, 8), SIMD3(2, 32, 12), Self.fur)]
                + [(SIMD3(-3, 30, 8), SIMD3(3, 36, 18), Self.fur), (SIMD3(-1, 10, -14), SIMD3(1, 21, -11), Self.dark)]
        case .dog:
            [Float(6), -8].flatMap { z in Self.pair(SIMD3(1, 0, z), SIMD3(4, 7, z + 3), Self.fur) }
                + [(SIMD3(-4, 7, -9), SIMD3(4, 14, 9), Self.fur), (SIMD3(-3.5, 11, 9), SIMD3(3.5, 18, 15), Self.fur)]
                + [(SIMD3(-1.5, 11, 15), SIMD3(1.5, 14, 18), Self.dark), (SIMD3(-1, 12, -16), SIMD3(1, 14, -9), Self.dark)]
                + Self.pair(SIMD3(2, 18, 10), SIMD3(3.5, 20, 12), Self.dark)
        case .bird:
            Self.pair(SIMD3(1, 0, -1), SIMD3(2, 4, 1), Self.beak)
                + [(SIMD3(-4, 4, -5), SIMD3(4, 11, 5), Self.feathers), (SIMD3(-3, 11, 0), SIMD3(3, 17, 6), Self.feathers), (SIMD3(-1, 13, 6), SIMD3(1, 15, 9), Self.beak)]
                + Self.pair(SIMD3(4, 8, -4), SIMD3(12, 9, 4), Self.wing) + Self.pair(SIMD3(12, 8, -3), SIMD3(18, 9, 2), Self.wing)
                + [(SIMD3(-2, 8, -10), SIMD3(2, 9, -5), Self.wing)]
        case .snake:
            (0..<7).map { index in
                let front = 14 - Float(index) * 4, half: Float = index == 0 ? 3 : 2.5 - Float(index) * 0.25
                return (SIMD3(-half, 0, front - 4), SIMD3(half, half * 1.6, front), index % 2 == 0 ? 14 : 22)
            }
        case .crate: [(SIMD3(-4, 0, -4), SIMD3(4, 8, 4), 40)]
        }
    }

    /// Named after the bones that move them.
    private var parts: [(name: String, box: Box)] {
        let sides = ["L", "R"].enumerated().flatMap { side, letter -> [(name: String, box: Box)] in
            func part(_ name: String, _ low: SIMD3<Float>, _ high: SIMD3<Float>, _ tile: Int) -> (name: String, box: Box) { ("\(name).\(letter)", Self.pair(low, high, tile)[side]) }
            return [
                part("Thigh", SIMD3(0, 6, -2), SIMD3(4, 12, 2), Self.trousers), part("Shin", SIMD3(0, 2, -2), SIMD3(4, 6, 2), Self.trousers),
                part("Foot", SIMD3(0, 0, -2), SIMD3(4, 2, 4), Self.shoes),
                part("Upper Arm", SIMD3(4, 16, -2), SIMD3(8, 22, 2), Self.shirt), part("Forearm", SIMD3(4, 10, -2), SIMD3(8, 16, 2), Self.skin)
            ]
        }
        return [("Hips", (SIMD3(-4, 12, -2), SIMD3(4, 14, 2), Self.trousers)), ("Spine", (SIMD3(-4, 14, -2), SIMD3(4, 22, 2), Self.shirt))]
            + sides + [("Head", (SIMD3(-4, 22, -4), SIMD3(4, 30, 4), Self.skin))]
    }

    /// The model on a sheet of plain colors. It stands in the middle of the scene.
    func layers(on sheet: Sheet) -> [ModelLayer] {
        func layer(_ name: String, _ mesh: Mesh) -> ModelLayer {
            var layer = ModelLayer(name: name)
            layer.mesh = mesh
            return layer
        }
        func uv(_ tile: Int) -> [SIMD2<Float>] {
            let corner = SIMD2(Float(tile % sheet.columns), Float(tile / sheet.columns)), size = Float(sheet.tileSize)
            return [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)].map { (corner + $0) * size }
        }
        if self == .layered { return parts.map { layer($0.name, Self.mesh($0.box, uv: uv($0.box.tile), sheet: sheet.id)) } }
        var mesh = Mesh()
        for box in boxes {
            switch self {
            case .joined, .crate: mesh.addBlocks(at: box.low * Self.pixel, count: SIMD3<Int>((box.high - box.low) / 4), size: 4 * Self.pixel, uv: { _, _ in uv(box.tile) }, sheet: sheet.id)
            default: mesh.append(Self.mesh(box, rows: self == .figure ? 3 : 1, uv: uv(box.tile), sheet: sheet.id))
            }
        }
        if case .fighter(let facing) = self { mesh.transform(by: simd_float4x4(facing.turn)) }
        if case .dog(let facing) = self { mesh.transform(by: simd_float4x4(facing.turn)) }
        return [layer(String(localized: "Layer 1"), mesh)]
    }

    /// The model with its skeleton, the way a tap in Rig mode adds it.
    fileprivate func object(in project: Project) -> SceneObject {
        var project = project
        project.layers = layers(on: project.sheets[0])
        if let skeleton = Skeleton.fitted(kind, to: project.layers.map(\.mesh), pixel: Self.pixel) { project.replaceSkeleton(with: skeleton) }
        project.addMissingWeights()
        return project.activeObject.copied(named: name)
    }

    /// A closed box with some rows of tiles from bottom to top.
    private static func mesh(_ box: Box, rows: Int = 1, uv: [SIMD2<Float>], sheet: UUID) -> Mesh {
        var mesh = Mesh()
        for row in 0..<rows {
            for side in BlockSide.allCases where (side != .bottom || row == 0) && (side != .top || row == rows - 1) {
                let points = side.corners.map { corner in
                    (box.low + (box.high - box.low) * SIMD3(corner.x, (Float(row) + corner.y) / Float(rows), corner.z)) * pixel
                }
                mesh.setFace(points, uv: uv, sheet: sheet)
            }
        }
        return mesh
    }
}

nonisolated extension Project {
    /// Every test model on one floor, each with the skeleton that the app finds for it.
    static func testModels() -> Project {
        let empty = Project.starter(), gap: Float = 0.75
        var scene = empty
        scene.objects = TestModel.rows.enumerated().flatMap { row, models -> [SceneObject] in
            let objects = models.map { $0.object(in: empty) }, widths = objects.map { object in object.bounds.map { $0.max.x - $0.min.x } ?? 0 }
            // Whole pixels keep everything on the grid.
            var left = -((widths.reduce(0, +) + gap * Float(widths.count - 1)) / 2 / TestModel.pixel).rounded() * TestModel.pixel
            return zip(objects, widths).map { object, width in
                var object = object
                object.transform(by: simd_float4x4(translation: SIMD3(left - (object.bounds?.min.x ?? 0), 0, Float(row) * 3)))
                left += width + gap
                return object
            }
        }
        scene.activeObjectID = scene.objects[0].id
        return scene
    }
}
