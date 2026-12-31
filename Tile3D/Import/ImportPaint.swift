import Foundation
import simd

/// Turns the pictures and colors of a file into sheets, and tells what every polygon shows of them.
nonisolated struct ImportPaint {
    /// A sheet in the making.
    struct Canvas {
        var sheet: Sheet
        /// The size of the picture in pixels. For a sheet of plain colors, how many of them lay next to and below each other.
        var size: SIMD2<Float>
        /// Every polygon shows a whole tile, because each tile is one plain color.
        var isPlain: Bool
        var isSharp = false
        /// Whether it is a sheet of this app that was brought back.
        fileprivate var isRestored = false
        /// Whether nothing that the model shows of the picture says how large its tiles are.
        fileprivate var isGuessed = false
        fileprivate var glow: PixelImage?
        /// The tiles of plain colors that something shows, or anything at all for a picture.
        fileprivate var used: Set<Int> = []

        func area(ofTile number: Int) -> PixelRect { sheet.area(ofTile: PixelPoint(x: number % sheet.columns, y: number / sheet.columns)) }

        fileprivate func number(ofTileAt face: Face) -> Int {
            let place = sheet.tile(at: PixelPoint(x: face.pixelArea.x, y: face.pixelArea.y))
            return place.y * sheet.columns + place.x
        }

        /// The place on the picture of the file that a pixel of the sheet shows, from 0 to 1.
        fileprivate func uv(x: Int, y: Int) -> SIMD2<Float> {
            guard isPlain else { return (SIMD2(Float(x), Float(y)) + 0.5) / size }
            let tile = y / sheet.tileSize * sheet.columns + x / sheet.tileSize, columns = Int(size.x)
            return (SIMD2(Float(tile % columns), Float(tile / columns)) + 0.5) / size
        }

        /// The largest square around a pixel that has no other color in it, up to the size of a tile.
        func plainArea(around pixel: PixelPoint) -> PixelRect {
            let image = sheet.layers[0].image, color = image[pixel.x, pixel.y]
            var area = PixelRect(x: pixel.x, y: pixel.y, width: 1, height: 1), grows = true
            while grows, area.width < 16 || area.height < 16 {
                grows = false
                for (left, up, right, down) in [(1, 1, 0, 0), (0, 0, 1, 1), (0, 1, 1, 0), (1, 0, 0, 1)] {
                    let next = PixelRect(x: area.x - left, y: area.y - up, width: area.width + left + right, height: area.height + up + down)
                    guard next.width <= 16, next.intersection(image.bounds) == next, (next.y..<next.maxY).allSatisfy({ y in (next.x..<next.maxX).allSatisfy { image[$0, y] == color } }) else { continue }
                    (area, grows) = (next, true)
                }
            }
            return area
        }
    }

    /// What a polygon shows.
    struct Look {
        var canvas: Int
        /// The number of its tile on a sheet of plain colors.
        var tile = 0
        /// Multiplied with the colors of its corners. Nil when the tile has their color already.
        var tint: RGBA?
        /// How many times larger the picture has to be, because it would repeat too often.
        var stretch: Float = 1
    }

    private enum Source {
        case canvas(Int)
        /// Every polygon shows a single pixel of a picture that has too many colors to keep them all.
        case pixels(PixelImage)
        case color
    }

    private struct Swatch: Hashable {
        var color: RGBA
        /// How strongly it shines.
        var light: UInt8 = 0
    }

    private var materials: [ImportScene.Material]
    /// The colors below pictures that only shine.
    private var grounds: [Int: RGBA] = [:]
    private var pictures: [Int: PixelImage] = [:]
    private var sources: [Source]
    private var stretches: [Float]
    private(set) var canvases: [Canvas] = []
    private var swatches: [Swatch] = []
    /// The tile of every color that was asked for.
    private var places: [Swatch: Int] = [:]
    private var swatchCanvas = 0
    private var names = UniqueNames()

    /// Sheets are saved again with every change, so photos must not be too large.
    private static let largestPhoto = 2048
    private static let mostSwatches = 256
    /// More plain squares than this in a picture are no palette.
    private static let mostSquares = 1024
    /// A picture that repeats becomes a tile each time, but not more often than this.
    private static let mostRepeats = 20_000

    init(_ scene: ImportScene, parts: [ImportScene.Part], name: String) {
        materials = scene.materials
        sources = scene.materials.map { _ in .color }
        stretches = scene.materials.map { _ in 1 }
        for material in materials.indices { simplify(material) }
        readPictures(of: scene, parts: parts, name: name)
        limitRepeats(of: parts)
        collectColors(of: parts)
        addColors(named: name)
    }

    /// For shapes that nobody ever sees. They still have to name a sheet.
    init(blank sheet: Sheet) {
        (materials, sources, stretches) = ([], [], [])
        canvases = [Canvas(sheet: sheet, size: SIMD2(Float(sheet.columns), Float(sheet.rows)), isPlain: true)]
    }

    /// Finds out what the light of a material is good for.
    private mutating func simplify(_ index: Int) {
        let material = materials[index]
        guard let light = material.lightPicture else { return }
        if material.picture == light {
            // It only wants to be seen without shading.
            (materials[index].light, materials[index].lightPicture) = (.black, nil)
        } else if material.color.brightest < 3 {
            (materials[index].picture, materials[index].color) = (light, material.light)
            (materials[index].light, materials[index].lightPicture) = (.black, nil)
        } else if material.picture == nil {
            (materials[index].picture, materials[index].color, grounds[index]) = (light, .white, material.color)
        }
    }

    // MARK: Pictures

    private mutating func readPictures(of scene: ImportScene, parts: [ImportScene.Part], name: String) {
        let used = Set(parts.flatMap { $0.polygons.map(\.material) })
        var users: [Int: [Int]] = [:], wanted: Set<Int> = []
        for material in materials.indices where used.contains(Int32(material)) {
            wanted.formUnion([materials[material].picture, materials[material].lightPicture].compactMap(\.self))
            if let picture = materials[material].picture { users[picture, default: []].append(material) }
        }
        let list = wanted.filter(scene.pictures.indices.contains).sorted()
        var images = [PixelImage?](repeating: nil, count: list.count)
        images.withUnsafeMutableBufferPointer { images in
            nonisolated(unsafe) let images = images
            DispatchQueue.concurrentPerform(iterations: list.count) { images[$0] = Self.image(scene.pictures[list[$0]]) }
        }
        for (picture, image) in zip(list, images) {
            guard let image else { continue }
            pictures[picture] = image
            guard let users = users[picture] else { continue }
            let title = scene.pictures[picture].name
            if let tileSize = scene.pictures[picture].tileSize {
                for user in users { sources[user] = .canvas(canvases.count) }
                canvases.append(Canvas(
                    sheet: Sheet(name: names.next(title, fallback: name), image: image, tileSize: tileSize),
                    size: SIMD2(Float(image.width), Float(image.height)), isPlain: false, isSharp: true, isRestored: scene.pictures[picture].isRestored))
                canvases[canvases.count - 1].sheet.unwrapping = scene.pictures[picture].unwrapping
            } else {
                add(image, named: title, for: users, parts: parts, fallback: name)
            }
        }
    }

    private static func image(_ picture: ImportScene.Picture) -> PixelImage? { picture.image ?? (picture.data.isEmpty ? nil : PixelImage(importing: picture.data, limit: largestPhoto * 2)) }

    private mutating func add(_ image: PixelImage, named title: String, for users: [Int], parts: [ImportScene.Part], fallback: String) {
        let square = image.plainSquare, columns = image.width / square.width, rows = image.height / square.height
        let isPlain = staysInside(square, of: image, users: Set(users.map(Int32.init)), parts: parts)
        if isPlain, !(2...Self.mostSquares).contains(columns * rows) {
            for user in users { sources[user] = .pixels(image) }
            return
        }
        for user in users { sources[user] = .canvas(canvases.count) }
        let title = title.isEmpty ? materials[users[0]].name : title, name = names.next(title, fallback: fallback)
        if isPlain {
            let colors = (0..<columns * rows).map { image[$0 % columns * square.width, $0 / columns * square.height] }
            let sheet = Sheet.plain(colors, columns: max(columns, rows) <= 32 ? columns : 16, name: name)
            canvases.append(Canvas(sheet: sheet, size: SIMD2(Float(columns), Float(rows)), isPlain: true))
            return
        }
        let small = image.shrunk(by: Self.greatestDivisor(square.width, square.height))
        let isSharp = users.contains { materials[$0].isSharp } || small.width < image.width || small.isPixelArt
        let fitted = small.fitted(into: isSharp ? Self.largestPhoto * 2 : Self.largestPhoto)
        let shown = isSharp ? tileSize(of: fitted, users: Set(users.map(Int32.init)), parts: parts) : (size: 16, isSure: true), grid = shown == nil ? TileGrid(recognizing: fitted) : nil
        let tile = shown?.size ?? (grid!.spacing > 0 ? 16 : grid!.tileSize)
        canvases.append(Canvas(
            sheet: Sheet(name: name, image: fitted, tileSize: min(tile, fitted.width, fitted.height)),
            size: SIMD2(Float(fitted.width), Float(fitted.height)), isPlain: false, isSharp: isSharp, isGuessed: shown?.isSure != true))
    }

    /// Where the model itself says nothing about the tiles of a picture, they are as large as one unit.
    mutating func settleTiles(_ pixels: Int) {
        for index in canvases.indices where canvases[index].isGuessed {
            let sheet = canvases[index].sheet
            if sheet.width % pixels == 0, sheet.height % pixels == 0 { canvases[index].sheet.tileSize = pixels }
        }
    }

    /// Nothing tells more about the tiles of a picture than what a model shows of them. Nil when that is something else every time, and not
    /// sure when there is a size that comes up again and again, but not for most of the model.
    private func tileSize(of image: PixelImage, users: Set<Int32>, parts: [ImportScene.Part]) -> (size: Int, isSure: Bool)? {
        let size = SIMD2(Float(image.width), Float(image.height)), sizes = [8, 16, 18, 24, 32, 48, 64].filter { image.width % $0 == 0 && image.height % $0 == 0 }
        var counts = [Int](repeating: 0, count: sizes.count), all = 0
        for part in parts {
            for polygon in part.polygons where users.contains(polygon.material) {
                let area = part.area(of: polygon), low = area.low * size, high = area.high * size
                all += 1
                // What repeats is one tile as a whole.
                if any(high - low .> size * 1.01), let whole = sizes.firstIndex(of: image.width), image.width == image.height { counts[whole] += 1 }
                for (index, side) in sizes.enumerated() {
                    let start = low / Float(side), way = (high - low) / Float(side) - 1
                    if simd_reduce_max(simd_abs(start - start.rounded(.toNearestOrAwayFromZero))) < 0.02, simd_reduce_max(simd_abs(way)) < 0.02 { counts[index] += 1 }
                }
            }
        }
        guard let best = counts.indices.max(by: { counts[$0] < counts[$1] }), counts[best] * 4 > all else { return nil }
        return (sizes[best], counts[best] * 2 > all)
    }

    private static func greatestDivisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : greatestDivisor(b, a % b) }

    /// Whether every polygon only shows one of the plain squares that a picture is made of. That is how many kits of low
    /// poly models store their colors.
    private func staysInside(_ square: PixelSize, of image: PixelImage, users: Set<Int32>, parts: [ImportScene.Part]) -> Bool {
        let size = SIMD2(Float(image.width), Float(image.height)), side = SIMD2(Float(square.width), Float(square.height))
        for part in parts {
            for polygon in part.polygons where users.contains(polygon.material) {
                let (low, high) = part.area(of: polygon), a = low * size, b = high * size
                if any(b - a .> 0.02), any(((a + 0.01) / side).rounded(.down) .!= ((b - 0.01) / side).rounded(.down)) { return false }
            }
        }
        return true
    }

    /// Makes pictures larger that would repeat too often.
    private mutating func limitRepeats(of parts: [ImportScene.Part]) {
        var areas: [Int: [(low: SIMD2<Float>, high: SIMD2<Float>)]] = [:]
        for part in parts {
            for polygon in part.polygons where polygon.material >= 0 {
                guard case .canvas(let canvas) = sources[Int(polygon.material)], !canvases[canvas].isPlain else { continue }
                let area = part.area(of: polygon)
                if any(area.high - area.low .> 1) { areas[Int(polygon.material), default: []].append(area) }
            }
        }
        func count(_ material: Int) -> Float {
            let stretch = stretches[material]
            let wrap = wrap(of: Int32(material)), most = SIMD2<Float>(wrap.across == .stays ? 3 : .infinity, wrap.down == .stays ? 3 : .infinity)
            return areas[material]!.reduce(0) { sum, area in
                let size = simd_clamp((area.high / stretch).rounded(.up) - (area.low / stretch).rounded(.down), .one, most)
                return sum + size.x * size.y
            }
        }
        var counts = Dictionary(uniqueKeysWithValues: areas.keys.map { ($0, count($0)) })
        while counts.values.reduce(0, +) > Float(Self.mostRepeats), let most = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, stretches[most] < 1e12 {
            stretches[most] *= 2
            counts[most] = count(most)
        }
    }

    // MARK: Colors

    /// A color together with the light that its material adds to it. What shines hides the color below.
    private static func swatch(_ color: RGBA, _ light: RGBA) -> Swatch {
        let strength = light.brightest
        guard strength > 5 else { return Swatch(color: color) }
        // Light of the same color, only weaker, leaves the color the way it is. That is how files from here give it to everything that shines.
        let own = min(Int(strength) * 255 * 255 / max(Int(color.brightest) * Int(color.a), 1), 255), same = color.glowing(UInt8(own))
        if [(same.r, light.r), (same.g, light.g), (same.b, light.b)].allSatisfy({ abs(Int($0) - Int($1)) < 3 }) { return Swatch(color: color, light: UInt8(own)) }
        var shown = color.mixed(with: light.full, Float(strength) / 255)
        shown.a = color.a
        return Swatch(color: shown, light: strength)
    }

    private mutating func collectColors(of parts: [ImportScene.Part]) {
        for part in parts {
            for polygon in part.polygons {
                guard let swatch = swatch(of: polygon, in: part), places[swatch] == nil else { continue }
                places[swatch] = place(for: swatch)
            }
        }
    }

    /// Colors that nobody can tell apart share a tile.
    private mutating func place(for swatch: Swatch) -> Int {
        func isClose(_ a: UInt8, _ b: UInt8) -> Bool { abs(Int(a) - Int(b)) <= 2 }
        let known = swatches.firstIndex { other in
            isClose(other.color.r, swatch.color.r) && isClose(other.color.g, swatch.color.g) && isClose(other.color.b, swatch.color.b)
                && isClose(other.color.a, swatch.color.a) && isClose(other.light, swatch.light)
        }
        if let known { return known }
        guard swatches.count < Self.mostSwatches else {
            func distance(_ index: Int) -> Float { simd_distance(swatches[index].color.lab, swatch.color.lab) }
            return swatches.indices.min { distance($0) < distance($1) }!
        }
        swatches.append(swatch)
        return swatches.count - 1
    }

    /// The plain color of a polygon. Nil when it shows a picture.
    private func swatch(of polygon: ImportScene.Polygon, in part: ImportScene.Part) -> Swatch? {
        let first = part.corners[Int(polygon.start)], isEven = part.isEven(polygon)
        guard polygon.material >= 0 else { return Swatch(color: isEven ? first.color : .white) }
        let material = materials[Int(polygon.material)], color = isEven ? material.color * first.color : material.color
        switch sources[Int(polygon.material)] {
        case .canvas: return nil
        case .color: return Self.swatch(color, material.light)
        case .pixels(let image): return Self.swatch(image.pixel(at: first.uv) * color, material.light)
        }
    }

    private mutating func addColors(named name: String) {
        guard !swatches.isEmpty else { return }
        swatchCanvas = canvases.count
        var sheet: Sheet
        if canvases.isEmpty, swatches == [Swatch(color: .white)] {
            // A model without any color gets those that every new project starts with, and wears a light gray.
            sheet = .starter(palette: Palette.standard)
            places = places.mapValues { _ in Palette.standard.count - 7 }
        } else {
            let sorted = Palette.sorted(Palette.unique(swatches.map(\.color)))
            let ranks = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, $0) })
            let order = swatches.indices.sorted { (ranks[swatches[$0].color]!, $0) < (ranks[swatches[$1].color]!, $1) }
            var places = [Int](repeating: 0, count: order.count)
            for (place, index) in order.enumerated() { places[index] = place }
            self.places = self.places.mapValues { places[$0] }
            swatches = order.map { swatches[$0] }
            sheet = .starter(palette: swatches.map(\.color), name: names.next(name, fallback: "Colors"))
        }
        var canvas = Canvas(sheet: sheet, size: SIMD2(Float(sheet.columns), Float(sheet.rows)), isPlain: true)
        // When everything shines, a file only wants to be seen without shading.
        if swatches.contains(where: { $0.light > 0 }), swatches.count < 4 || swatches.contains(where: { $0.light == 0 }) {
            canvas.glow = Sheet.starter(palette: swatches.map { RGBA(r: 255, g: 255, b: 255, a: $0.light) }).layers[0].image
        }
        canvases.append(canvas)
    }

    // MARK: Polygons

    func look(of polygon: ImportScene.Polygon, in part: ImportScene.Part) -> Look {
        if let swatch = swatch(of: polygon, in: part) { return Look(canvas: swatchCanvas, tile: places[swatch] ?? 0, tint: part.isEven(polygon) ? nil : .white) }
        let material = Int(polygon.material)
        guard case .canvas(let index) = sources[material] else { return Look(canvas: 0) }
        var tint = materials[material].color
        tint.a = 255
        var look = Look(canvas: index, tint: tint, stretch: stretches[material])
        let canvas = canvases[index]
        if canvas.isPlain {
            let area = part.area(of: polygon), uv = (area.low + area.high) / 2, place = (uv - uv.rounded(.down)) * canvas.size
            look.tile = min(Int(place.y), Int(canvas.size.y) - 1) * Int(canvas.size.x) + min(Int(place.x), Int(canvas.size.x) - 1)
        }
        return look
    }

    func wrap(of material: Int32) -> (across: ImportScene.Material.Wrap, down: ImportScene.Material.Wrap) {
        material < 0 ? (.repeats, .repeats) : (materials[Int(material)].across, materials[Int(material)].down)
    }

    /// How many pixels one unit has on tiles of pixel art. Nil when there is none, or when it is stretched differently
    /// everywhere.
    func density(of parts: [ImportScene.Part]) -> Float? {
        var samples: [(density: Float, area: Float)] = [], total: Float = 0
        for part in parts {
            for polygon in part.polygons where polygon.material >= 0 {
                guard case .canvas(let index) = sources[Int(polygon.material)], !canvases[index].isPlain, canvases[index].isSharp else { continue }
                let corners = (0..<3).map { part.corners[Int(polygon.start) + $0] }, points = corners.map { part.points[Int($0.point)] }
                let a = points[1] - points[0], b = points[2] - points[0], across = cross(a, b), area = simd_length(across)
                // Nobody can tell how far a plain color is stretched, so it says nothing about the size of pixels.
                guard area > 1e-12, !canvases[index].isRestored || !showsPlainColor(polygon, in: part, canvases[index]) else { continue }
                total += area
                let places = corners.map { ($0.uv * canvases[index].size).onPixels }, uv = simd_float2x2(places[1] - places[0], places[2] - places[0])
                let right = simd_normalize(a), up = cross(across / area, right)
                let shape = simd_float2x2(SIMD2(simd_length(a), 0), SIMD2(dot(b, right), dot(b, up))), map = uv * shape.inverse
                let pixels = abs(map.determinant), squares = simd_length_squared(map.columns.0) + simd_length_squared(map.columns.1)
                // Only pixels that are nearly square say something about their size.
                // On a fine texture, several of them lie along one of the tiles.
                if pixels > 1e-9, squares < pixels * 2.02 { samples.append((pixels.squareRoot() / Float(canvases[index].sheet.unwrapping?.detail ?? 1), area)) }
            }
        }
        samples.sort { $0.density < $1.density }
        var half = samples.reduce(0) { $0 + $1.area } / 2
        guard let middle = samples.first(where: { half -= $0.area; return half <= 0 })?.density else { return nil }
        let even = samples.reduce(0) { abs($1.density / middle - 1) < 0.08 ? $0 + $1.area : $0 }
        return even > total * 0.6 ? middle : nil
    }

    private func showsPlainColor(_ polygon: ImportScene.Polygon, in part: ImportScene.Part, _ canvas: Canvas) -> Bool {
        let area = part.area(of: polygon), low = (area.low * canvas.size + 0.1).rounded(.down), high = (area.high * canvas.size - 0.1).rounded(.up)
        return canvas.sheet.layers[0].image.isPlain(in: PixelRect(x: Int(low.x), y: Int(low.y), width: max(Int(high.x - low.x), 1), height: max(Int(high.y - low.y), 1)))
    }

    // MARK: Finishing

    /// Settles what is only known once every tile has its place: light, and where a picture may let something through.
    mutating func finish(_ tiles: [ImportTiles.Tile]) {
        var done: Set<Shown> = [], budget = 64 << 20
        let groups = Dictionary(grouping: tiles, by: \.canvas)
        for (index, tiles) in groups {
            canvases[index].used = canvases[index].isPlain ? Set(tiles.map { canvases[index].number(ofTileAt: $0.face) }) : [0]
            let canvas = canvases[index], original = canvas.sheet.layers[0].image, width = original.width, hasHoles = original.pixels.contains { $0.a < 255 }
            // In some pictures the alpha stands for something else, such as how smooth a surface is. Others have only lost a little of it, mostly
            // along their border, and nobody meant them to be glass.
            let holes = original.pixels.count { $0.a == 0 }, veils = original.pixels.count { $0.a > 0 && $0.a < 255 }
            let isSolid = veils * 4 > original.pixels.count && veils > holes || !original.pixels.contains { $0.a < 200 }
            var pixels = original.pixels, glow = [RGBA](repeating: .clear, count: pixels.count), shines = false
            for tile in tiles where tile.material >= 0 {
                let number = Int(tile.material), material = materials[number], light = material.lightPicture.flatMap { pictures[$0] }
                guard case .canvas = sources[number], hasHoles && material.alpha != .clear || material.color.a < 255 || material.light.brightest > 5, budget > 0,
                      done.insert(Shown(uv: tile.face.uv, corners: tile.face.count, material: tile.material)).inserted else { continue }
                func settle(_ x: Int, _ y: Int) {
                    let place = y * width + x
                    var color = original.pixels[place]
                    switch material.alpha {
                    // Beside the pieces of a texture there is nothing, and rounding may touch a pixel of that.
                    case .opaque: if color.a > 0 || canvas.sheet.unwrapping == nil { color.a = 255 }
                    case .cutout(let limit): color.a = Float(color.a) >= limit * 255 ? 255 : 0
                    case .unknown where isSolid: color.a = material.color.a
                    case .clear, .unknown: color.a = UInt8(Int(color.a) * Int(material.color.a) / 255)
                    }
                    if material.light.brightest > 5 {
                        let swatch = Self.swatch(grounds[number] ?? color, light.map { $0.pixel(at: canvas.uv(x: x, y: y)) * material.light } ?? material.light)
                        color = swatch.color
                        if swatch.light > 0 { (glow[place], shines) = (RGBA(r: 255, g: 255, b: 255, a: swatch.light), true) }
                    }
                    pixels[place] = color
                    budget -= 1
                }
                if canvas.isPlain {
                    let area = canvas.area(ofTile: canvas.number(ofTileAt: tile.face))
                    for y in area.y..<area.maxY { for x in area.x..<area.maxX { settle(x, y) } }
                } else {
                    tile.face.forEachPixel(in: original.bounds, settle)
                }
            }
            if hasHoles, !canvas.isPlain { settleRest(of: &pixels, for: Set(tiles.map(\.material)), isSolid: isSolid) }
            if pixels != original.pixels { canvases[index].sheet.layers[0].image = PixelImage(width: width, height: original.height, pixels: pixels) }
            if shines { canvases[index].glow = PixelImage(width: width, height: original.height, pixels: glow) }
            canvases[index].sheet.glow = canvases[index].glow.map { PixelLayer(name: "", image: $0) }
        }
    }

    /// What nobody can see follows the same rule. Otherwise every part of a kit would bring its own copy of the same picture, each of them
    /// repaired at other places.
    private func settleRest(of pixels: inout [RGBA], for users: Set<Int32>, isSolid: Bool) {
        let kinds = users.filter { $0 >= 0 }.map { materials[Int($0)].alpha }
        guard let kind = kinds.first, kinds.allSatisfy({ $0 == kind }) else { return }
        for index in pixels.indices where pixels[index].a > 0 && pixels[index].a < 255 {
            switch kind {
            case .opaque: pixels[index].a = 255
            case .unknown where isSolid: pixels[index].a = 255
            case .cutout(let limit): pixels[index].a = Float(pixels[index].a) >= limit * 255 ? 255 : 0
            case .clear, .unknown: return
            }
        }
    }

    private struct Shown: Hashable {
        var uv: SIMD8<Float>
        var corners: Int
        var material: Int32
    }

    var sheets: [Sheet] { canvases.filter { !$0.used.isEmpty }.map(\.sheet) }

    /// The main colors of everything that is used.
    var palette: [RGBA] {
        if canvases.count == 1, canvases[0].isPlain, canvases[0].sheet.layers[0].image.pixels == Sheet.starter(palette: Palette.standard).layers[0].image.pixels {
            return Palette.standard
        }
        let all = canvases.filter { !$0.used.isEmpty }.flatMap { canvas in
            let image = canvas.sheet.layers[0].image
            guard !canvas.isPlain else { return canvas.used.sorted().map { image[canvas.area(ofTile: $0).x, canvas.area(ofTile: $0).y] } }
            return canvas.isSharp ? image.dominantColors(limit: 64) : image.typicalColors(limit: 32)
        }
        return Palette.sorted(Array(Palette.unique(all).prefix(64)))
    }
}
