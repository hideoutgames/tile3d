import Foundation
import simd

/// Everything that comes out of a sprite that was divided into parts.
nonisolated struct StudioModel: Sendable {
    let revision = Revision()
    /// A layer for every piece, on a sheet of its own. Nil as long as there is nothing.
    private(set) var project: Project?
    /// The part that each layer belongs to.
    private(set) var parts: [UUID: Int] = [:]
    /// The space that a part takes up, in the scene.
    private(set) var bounds: [Int: (min: SIMD3<Float>, max: SIMD3<Float>)] = [:]
    /// The picture from behind, as somebody sees it who stands there.
    private(set) var back: PixelImage?
    /// How large the sprite is in the scene, and where its middle is.
    private(set) var plane = PicturePlane(origin: .zero, right: .right, down: -.up)
    /// Whether it is a box, and the sprite shows it from above at an angle.
    private(set) var isIsometric = false

    init() {}

    init(_ sprite: StudioSprite, _ recipe: StudioRecipe, name: String, pixelsPerUnit: Int) {
        if recipe.isIsometric, let box = sprite.box(withOutline: recipe.keepsOutline) {
            (project, isIsometric) = (Self.project(of: box, name: name, pixelsPerUnit: pixelsPerUnit), true)
            return
        }
        let paint = StudioPaint(sprite, recipe), (width, height) = (sprite.width, sprite.height)
        let front = PixelImage(width: width, height: height, pixels: paint.front), back = PixelImage(width: width, height: height, pixels: paint.back).mirrored
        self.back = back
        guard let seen = PixelRect(around: paint.owners.indices.filter { paint.owners[$0] >= 0 }.map { PixelPoint(x: $0 % width, y: $0 / width) }) else { return }

        /// A tile with the number of its patch among those of the whole model.
        typealias Tile = (corners: [Int], uv: [SIMD2<Float>], patch: Int)
        var patches = [StudioPatch(image: front), StudioPatch(image: back)], pieces: [(part: Int, name: String, points: [SIMD3<Float>], tiles: [Tile], isSmooth: Bool)] = []
        let forward = Self.forward(recipe, paint)
        for (number, part) in recipe.parts.enumerated() {
            let covered = paint.covered[number] ?? [:], pixels = Set(paint.owners.indices.filter { paint.owners[$0] == number }).union(covered.keys)
            guard !pixels.isEmpty else { continue }
            func colors(_ all: [RGBA]) -> [RGBA] {
                var all = all
                for (index, color) in covered { all[index] = color }
                return all
            }
            let (front, back) = (colors(paint.front), colors(paint.back))
            // Whatever others cover has no place on the pictures that all parts share.
            var own = (front: 0, back: 1, shift: SIMD2<Float>.zero, mirrored: SIMD2<Float>.zero)
            if !covered.isEmpty, let box = PixelRect(around: pixels.map { PixelPoint(x: $0 % width, y: $0 / width) }) {
                func picture(_ colors: [RGBA]) -> PixelImage {
                    PixelImage(width: width, height: height, pixels: colors.indices.map { pixels.contains($0) ? colors[$0] : .clear }).cropped(to: box)
                }
                own = (patches.count, patches.count + 1, SIMD2(Float(box.x), Float(box.y)), SIMD2(Float(width - box.maxX), Float(box.y)))
                patches += [StudioPatch(image: picture(front)), StudioPatch(image: picture(back).mirrored)]
            }
            let islands = StudioPaint.pieces(pixels, width: width), spread = part.isPaired ? Self.spread(of: number, recipe, paint) : 0
            let sizes = islands.map { Self.size(of: $0, width: width) }, largest = sizes.max() ?? 1
            for (place, island) in islands.enumerated() {
                var part = part
                // Next to something large, a spark or a fin is not as thick. Two legs are, also when one of them is a bit hidden.
                if part.shape == .soft { part.depth = max(min(part.depth, part.depth * 2 * sizes[place] / largest), 1) }
                let body = PartBody(island, of: part, width: width, height: height, front: front, back: back), first = patches.count
                patches += body.patches
                let tiles = body.faces.map { face -> Tile in
                    switch face.patch {
                    case PartBody.front: (face.corners, face.uv.map { $0 - own.shift }, own.front)
                    case PartBody.back: (face.corners, face.uv.map { $0 - own.mirrored }, own.back)
                    default: (face.corners, face.uv, first + face.patch - 2)
                    }
                }
                let isPair = islands.count == 2
                for side in part.isPaired ? [spread / 2, -spread / 2] : [0] {
                    let points = body.points.map { $0 + SIMD3(0, 0, forward[number] + side) }
                    pieces.append((number, Self.name(of: part, isLeft: isPair ? place == 1 : nil, isNear: part.isPaired ? side > 0 : nil), points, tiles, body.isSmooth))
                }
            }
        }

        let (sheet, places) = Self.sheet(patches.map(\.image), name: name), unit = 1 / Float(pixelsPerUnit)
        let corner = SIMD3(Float(seen.x + seen.width / 2), Float(height - seen.maxY), 0)
        plane = PicturePlane(origin: (SIMD3(0, Float(height), 0) - corner) * unit, right: .right * unit, down: -.up * unit)
        let layers = pieces.map { piece in
            ModelLayer(name: piece.name, mesh: Mesh(vertices: piece.points.map { Vertex(position: ($0 - corner) * unit) }, faces: piece.tiles.map { tile in
                var face = Face(zip(tile.corners, tile.uv).map { FaceCorner(vertex: $0, uv: $1 + places[tile.patch], tint: .white) }, sheet: sheet.id)
                face.isSmooth = piece.isSmooth
                return face
            }))
        }
        for (layer, piece) in zip(layers, pieces) {
            parts[layer.id] = piece.part
            guard let own = layer.mesh.bounds else { continue }
            bounds[piece.part] = bounds[piece.part].map { (simd_min($0.min, own.min), simd_max($0.max, own.max)) } ?? own
        }
        var project = Project(layers: layers, sheets: [sheet], palette: [])
        project.pixelsPerUnit = pixelsPerUnit
        project.updateObject(project.activeObjectID) { $0.name = name }
        self.project = project
    }

    @concurrent static func made(of sprite: StudioSprite, _ recipe: StudioRecipe, name: String, pixelsPerUnit: Int) async -> StudioModel {
        StudioModel(sprite, recipe, name: name, pixelsPerUnit: pixelsPerUnit)
    }

    // MARK: Isometric

    /// A box with a picture for each side, so that all of them can be painted on. Whatever nobody sees looks like what is across from it, and the lower
    /// side has the color that most of the box ends with.
    private static func project(of box: IsometricBox, name: String, pixelsPerUnit: Int) -> Project {
        let (width, height, depth) = (box.front.width, box.front.height, box.side.width)
        var feet: [RGBA: Int] = [:]
        for image in [box.front, box.side] { for x in 0..<image.width { feet[image[x, height - 1], default: 0] += 1 } }
        let foot = feet.max { ($0.value, $1.key.r, $1.key.g, $1.key.b) < ($1.value, $0.key.r, $0.key.g, $0.key.b) }!.key
        let images = [box.front, box.front, box.side, box.side, box.top, PixelImage(width: width, height: depth, fill: foot)]
        let (sheet, places) = sheet(images, name: name), unit = 1 / Float(pixelsPerUnit)
        // Its corners are on the grid of the pixels.
        let low = SIMD3(Float(-(width / 2)), 0, Float(-(depth / 2))), high = low + SIMD3(Float(width), Float(height), Float(depth))
        func corner(_ x: Bool, _ y: Bool, _ z: Bool) -> Int { (x ? 1 : 0) + (y ? 2 : 0) + (z ? 4 : 0) }
        // The upper left corner of each side as somebody sees it who looks at it, and on from there down, to the right and up.
        let sides = [
            [corner(false, true, true), corner(false, false, true), corner(true, false, true), corner(true, true, true)],
            [corner(true, true, false), corner(true, false, false), corner(false, false, false), corner(false, true, false)],
            [corner(true, true, true), corner(true, false, true), corner(true, false, false), corner(true, true, false)],
            [corner(false, true, false), corner(false, false, false), corner(false, false, true), corner(false, true, true)],
            [corner(false, true, false), corner(false, true, true), corner(true, true, true), corner(true, true, false)],
            [corner(false, false, true), corner(false, false, false), corner(true, false, false), corner(true, false, true)]
        ]
        let faces = sides.enumerated().map { number, corners -> Face in
            let size = SIMD2(Float(images[number].width), Float(images[number].height)), ends = [SIMD2(0, 0), SIMD2(0, size.y), size, SIMD2(size.x, 0)]
            return Face(zip(corners, ends).map { FaceCorner(vertex: $0, uv: $1 + places[number], tint: .white) }, sheet: sheet.id)
        }
        let vertices = (0..<8).map { Vertex(position: SIMD3($0 & 1 > 0 ? high.x : low.x, $0 & 2 > 0 ? high.y : low.y, $0 & 4 > 0 ? high.z : low.z) * unit) }
        var project = Project(layers: [ModelLayer(name: String(localized: "Body"), mesh: Mesh(vertices: vertices, faces: faces))], sheets: [sheet], palette: [])
        project.pixelsPerUnit = pixelsPerUnit
        project.updateObject(project.activeObjectID) { $0.name = name }
        return project
    }

    // MARK: Places

    /// How many pixels some of them have beside or below each other at their thickest place, whichever is less.
    private static func size(of pixels: Set<Int>, width: Int) -> Int {
        func runs(_ step: Int) -> [Int: Int] {
            var result: [Int: Int] = [:]
            for first in pixels where !pixels.contains(first - step) || step == 1 && first % width == 0 {
                var run = [first]
                while case let next = run.last! + step, pixels.contains(next), step > 1 || next % width > 0 { run.append(next) }
                for index in run { result[index] = run.count }
            }
            return result
        }
        return runs(1).merging(runs(width), uniquingKeysWith: min).values.max() ?? 1
    }

    /// How far each part stands in front of the middle. Whatever covers another part has to come out in front of it.
    private static func forward(_ recipe: StudioRecipe, _ paint: StudioPaint) -> [Float] {
        var result = recipe.parts.map { Float($0.forward) }
        for (behind, pixels) in paint.covered {
            for number in Set(pixels.keys.map { paint.owners[$0] }) where number >= 0 && number != behind {
                // The narrowest row of what is in front decides, because the depth of a block follows its rows.
                let touching = pixels.keys.filter { paint.owners[$0] == number }, rows = Set(touching.map { $0 / paint.width })
                func width(_ part: Int, _ row: Int) -> Int { (0..<paint.width).count { paint.owners[row * paint.width + $0] == part } }
                func widest(_ part: Int) -> Int { (0..<paint.height).map { width(part, $0) }.max() ?? 1 }
                func reach(_ part: Int, _ rows: Set<Int>, _ choose: ([Float]) -> Float?) -> Float {
                    let own = recipe.parts[part], shares = rows.map { own.shape == .block || own.shape == .round ? Float(width(part, $0)) / Float(max(widest(part), 1)) : 1 }
                    return result[part] + (choose(shares) ?? 1) * Float(own.depth) / 2
                }
                let gap = reach(behind, rows) { _ in 1 } + 1 - reach(number, rows) { $0.min() }
                if gap > 0 { result[number] += gap.rounded(.up) }
            }
        }
        return result
    }

    /// How far apart the middles of a pair are: as far as the part that it hangs from is wide.
    private static func spread(of number: Int, _ recipe: StudioRecipe, _ paint: StudioPaint) -> Float {
        var votes: [Int: Int] = [:]
        for index in paint.owners.indices where paint.owners[index] == number {
            for other in StudioSprite.around(index, width: paint.width, count: paint.owners.count) where paint.owners[other] >= 0 && paint.owners[other] != number { votes[paint.owners[other], default: 0] += 1 }
        }
        let depth = recipe.parts[number].depth, other = votes.max { ($0.value, $0.key) < ($1.value, $1.key) }.map { recipe.parts[$0.key].depth } ?? depth * 3
        return Float(max(other - depth, depth + 1))
    }

    /// Arms and legs get a layer for each side. Whoever looks at us has the left one on our right.
    private static func name(of part: StudioPart, isLeft: Bool?, isNear: Bool?) -> String {
        let one = [String(localized: "Arms"): String(localized: "Arm"), String(localized: "Legs"): String(localized: "Leg")][part.name] ?? part.name
        return switch (isLeft, isNear) {
        case (nil, nil): part.name
        case (let isLeft?, nil): "\(one) \(isLeft ? "L" : "R")"
        case (nil, let isNear?): "\(one) \(isNear ? "R" : "L")"
        // Two pairs belong to an animal. It looks to the right as long as nobody has turned it.
        case (let isFront?, let isNear?): "\(isFront ? String(localized: "Front") : String(localized: "Hind")) \(one) \(isNear ? "R" : "L")"
        }
    }

    // MARK: Sheet

    /// The pictures from the front and from behind side by side, each in tiles of its own, and the sides of all parts wherever there is room.
    private static func sheet(_ images: [PixelImage], name: String) -> (sheet: Sheet, places: [SIMD2<Float>]) {
        let tile = 16, cell = PixelSize(width: (images[0].width + tile - 1) / tile * tile, height: (images[0].height + tile - 1) / tile * tile)
        let order = images.indices.dropFirst(2).sorted { (images[$0].height, images[$0].width, -$0) > (images[$1].height, images[$1].width, -$1) }
        var best: (width: Int, height: Int, places: [PixelPoint])?
        var width = max(cell.width * 2, 32)
        while best == nil || width <= best!.height {
            // How far down every column is filled.
            var filled = (0..<width).map { $0 < cell.width * 2 ? cell.height : 0 }, places = [PixelPoint](repeating: .zero, count: images.count)
            for number in 0..<2 { places[number] = PixelPoint(x: number * cell.width + (cell.width - images[number].width) / 2, y: cell.height - images[number].height) }
            for number in order {
                let size = images[number], room = min(size.width + 1, width)
                let x = (0...width - room).min { a, b in filled[a..<a + room].max()! < filled[b..<b + room].max()! }!, y = filled[x..<x + room].max()!
                places[number] = PixelPoint(x: x, y: y)
                for column in x..<x + room { filled[column] = y + size.height + 1 }
            }
            let height = (max(filled.max()! - 1, cell.height) + tile - 1) / tile * tile
            if best.map({ max(width, height) < max($0.width, $0.height) }) ?? true { best = (width, height, places) } else if width > best!.height { break }
            width += tile
        }
        let (columns, rows, places) = best!
        var image = PixelImage(width: columns, height: rows)
        for (picture, place) in zip(images, places) { image.stamp(picture, x: place.x, y: place.y) }
        return (Sheet(name: name, image: image, tileSize: tile), places.map { SIMD2(Float($0.x), Float($0.y)) })
    }
}

nonisolated extension PixelImage {
    /// Left and right the other way around.
    var mirrored: PixelImage {
        PixelImage(width: width, height: height, pixels: pixels.indices.map { pixels[$0 / width * width + width - 1 - $0 % width] })
    }
}
