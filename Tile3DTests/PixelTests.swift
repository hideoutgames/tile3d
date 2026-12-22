import CoreGraphics
import Foundation
import Testing
@testable import Tile3D

private let red = RGBA(r: 255, g: 0, b: 0, a: 255)
private let blue = RGBA(r: 0, g: 0, b: 255, a: 255)

private func at(_ x: Int, _ y: Int) -> PixelPoint { PixelPoint(x: x, y: y) }

/// The pixels of one color, as a picture made of text.
private func drawing(_ image: PixelImage, _ color: RGBA = red) -> [String] {
    (0..<image.height).map { y in String((0..<image.width).map { image[$0, y] == color ? "#" : "." }) }
}

struct PixelLineTests {
    private func stroke(_ points: [PixelPoint], size: Int = 1, width: Int = 8, height: Int = 8, region: PixelRegion? = nil, ink: Ink = Ink(effect: .color(red)), symmetry: Symmetry = Symmetry()) -> PixelImage {
        let base = PixelImage(width: width, height: height)
        var image = base
        var stroke = PixelStroke(base: base, region: region ?? PixelRegion(area: base.bounds), ink: ink, tip: BrushTip(size: size), isThin: size == 1, symmetry: symmetry)
        for point in points { stroke.add(point, to: &image) }
        return image
    }

    @Test func linesHaveNoGaps() {
        let points = PixelImage.line(from: at(0, 0), to: at(7, -3))
        #expect(points.count == 8)
        for (a, b) in zip(points, points.dropFirst()) { #expect(abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1) }
    }

    @Test func thinLinesLoseTheirCorners() {
        let image = stroke([at(0, 0), at(1, 0), at(1, 1), at(2, 1), at(2, 2)], width: 3, height: 3)
        #expect(drawing(image) == ["#..", ".#.", "..#"])
    }

    @Test func realCornersStay() {
        // Two pixels in each direction are a bend that was meant, not a step.
        let image = stroke([at(0, 0), at(2, 0), at(2, 2)], width: 3, height: 3)
        #expect(drawing(image) == ["##.", "..#", "..#"])
    }

    @Test func takingBackACornerLeavesOlderPartsOfTheLine() {
        // The line runs through the later corner first, so the corner has to stay.
        let image = stroke([at(0, 1), at(4, 1), at(4, 4), at(1, 4), at(1, 2), at(1, 1), at(2, 1), at(2, 0)], width: 6, height: 6)
        #expect(image[2, 1] == red)
        #expect(image[1, 1] == red)
    }

    @Test func translucentStrokesDoNotBuildUp() {
        let ink = RGBA(r: 0, g: 0, b: 0, a: 128)
        for size in [1, 3] {
            let once = stroke([at(1, 4), at(6, 4)], size: size, ink: Ink(effect: .color(ink)))
            let twice = stroke([at(1, 4), at(6, 4), at(1, 4), at(6, 4)], size: size, ink: Ink(effect: .color(ink)))
            #expect(once.pixels == twice.pixels)
        }
    }

    @Test func linesWrapAroundTheBorder() {
        let region = PixelRegion(area: PixelRect(x: 4, y: 0, width: 4, height: 4), wraps: true)
        let image = stroke([at(6, 1), at(9, 1)], height: 4, region: region)
        #expect(drawing(image) == ["........", "....####", "........", "........"])
        let thick = stroke([at(4, 0)], size: 3, height: 4, region: region)
        #expect(drawing(thick) == ["....##.#", "....##.#", "........", "....##.#"])
    }

    @Test func wrappingKeepsOldPixelsOutsideOfTheTile() {
        let region = PixelRegion(area: PixelRect(x: 0, y: 0, width: 4, height: 4), wraps: true)
        let image = stroke([at(-9, -9), at(20, 13)], region: region)
        for y in 0..<8 {
            for x in 0..<8 where x > 3 || y > 3 { #expect(image[x, y] == .clear) }
        }
    }

    @Test func brushesStayInsideTheArea() {
        let image = stroke([at(0, 0), at(3, 3)], size: 5, region: PixelRegion(area: PixelRect(x: 0, y: 0, width: 4, height: 4)))
        #expect(image[3, 3] == red)
        #expect(image[4, 3] == .clear)
        #expect(image[3, 4] == .clear)
    }

    @Test func roundTipsLoseTheirCorners() {
        func shape(_ size: Int) -> [String] {
            (0..<size).map { y in String((0..<size).map { BrushTip(size: size, isRound: true).covers($0, y) ? "#" : "." }) }
        }
        #expect(shape(1) == ["#"])
        #expect(shape(2) == ["##", "##"])
        #expect(shape(3) == [".#.", "###", ".#."])
        #expect(shape(5) == [".###.", "#####", "#####", "#####", ".###."])
    }

    @Test(arguments: [1, 2, 3, 4]) func mirroredStrokesAreSymmetric(size: Int) {
        let image = stroke([at(1, 1), at(4, 2)], size: size, symmetry: Symmetry(isHorizontal: true, isVertical: true, tileSize: 8))
        for y in 0..<8 {
            for x in 0..<8 { #expect(image[x, y] == image[7 - x, y] && image[x, y] == image[x, 7 - y]) }
        }
    }

    @Test func mirroringStaysInEachTile() {
        #expect(Symmetry(isHorizontal: true, tileSize: 8).copies(of: at(9, 3)) == [at(9, 3), at(14, 3)])
    }

    @Test func lockedAlphaKeepsEmptyPixelsEmpty() {
        var base = PixelImage(width: 3, height: 1)
        base[1, 0] = RGBA(r: 0, g: 255, b: 0, a: 100)
        let ink = Ink(effect: .color(red), locksAlpha: true)
        #expect(ink.result(over: base[0, 0], x: 0, y: 0) == .clear)
        #expect(ink.result(over: base[1, 0], x: 1, y: 0) == RGBA(r: 255, g: 0, b: 0, a: 100))
        #expect(Ink(effect: .erase, locksAlpha: true).result(over: red, x: 0, y: 0) == red)
    }

    @Test func ditheringLeavesARegularPattern() {
        let image = stroke([at(0, 0)], size: 4, width: 4, height: 4, region: nil, ink: Ink(effect: .dither(red, level: 2)))
        // A brush of four reaches one pixel to the left of its middle.
        #expect(drawing(image) == ["#.#.", ".#.#", "#.#.", "...."].map { String($0.prefix(3)) + "." })
        let counts = (1...3).map { level in (0..<16).count { Ink.isDithered($0 % 4, $0 / 4, level: level) } }
        #expect(counts == [4, 8, 12])
    }
}

struct PixelShapeTests {
    @Test func ellipseIsSymmetric() {
        let points = Set(PixelImage.outline(of: .ellipse, from: at(0, 0), to: at(8, 6), filled: false))
        for point in points {
            #expect(points.contains(at(8 - point.x, point.y)))
            #expect(points.contains(at(point.x, 6 - point.y)))
        }
    }

    @Test func outlinesAreOnePixelThin() {
        let points = Set(PixelImage.outline(of: .ellipse, from: at(0, 0), to: at(15, 15), filled: false))
        for point in points {
            // No pixel sits in the corner between two others.
            let hasBoth = (points.contains(at(point.x + 1, point.y)) || points.contains(at(point.x - 1, point.y)))
                && (points.contains(at(point.x, point.y + 1)) || points.contains(at(point.x, point.y - 1)))
            #expect(!hasBoth)
        }
    }

    @Test func regularShapesHaveEvenSides() {
        #expect(PixelImage.regularEnd(of: .rectangle, from: at(2, 2), to: at(9, 5)) == at(9, 9))
        #expect(PixelImage.regularEnd(of: .ellipse, from: at(9, 9), to: at(2, 7)) == at(2, 2))
        #expect(PixelImage.regularEnd(of: .line, from: at(0, 0), to: at(10, 1)) == at(10, 0))
        #expect(PixelImage.regularEnd(of: .line, from: at(0, 0), to: at(10, 9)) == at(10, 10))
        // Every step of a line at half the slope is two pixels long.
        let end = PixelImage.regularEnd(of: .line, from: at(0, 0), to: at(11, 6))
        let line = PixelImage.line(from: at(0, 0), to: end)
        #expect((0...end.y).allSatisfy { y in line.count { $0.y == y } == 2 })
    }

    @Test func turningFourTimesChangesNothing() {
        var image = PixelImage(width: 3, height: 2)
        image[0, 0] = red
        #expect(image.turned[1, 0] == red)
        #expect(image.turned.turned.turned.turned.pixels == image.pixels)
    }

    @Test func scalingRepeatsWholePixels() {
        var image = PixelImage(width: 2, height: 1)
        image[1, 0] = red
        #expect(drawing(image.scaled(width: 6, height: 2)) == ["...###", "...###"])
        #expect(image.scaled(width: 6, height: 3).scaled(width: 2, height: 1).pixels == image.pixels)
    }

    @Test func shiftingWrapsAround() {
        var image = PixelImage(width: 4, height: 4)
        image[1, 1] = red
        image[3, 3] = blue
        image.shift(PixelRect(x: 0, y: 0, width: 2, height: 2), x: 1, y: -2)
        #expect(image[0, 1] == red)
        #expect(image[3, 3] == blue)
        #expect(image.pixels.count { $0.a > 0 } == 2)
    }
}

struct PixelMaskTests {
    private func image(_ rows: [String]) -> PixelImage {
        PixelImage(width: rows[0].count, height: rows.count, pixels: rows.flatMap { $0.map { $0 == "#" ? red : $0 == "o" ? blue : .clear } })
    }

    private func picture(_ mask: PixelMask?, width: Int, height: Int) -> [String] {
        (0..<height).map { y in String((0..<width).map { mask?.contains($0, y) == true ? "#" : "." }) }
    }

    @Test func fillStopsAtOtherColorsAndAreaEdges() {
        let image = image(["..#..", "..#..", "..#..", "....."])
        let limited = PixelMask(connectedTo: at(0, 0), of: image, in: PixelRegion(area: PixelRect(x: 0, y: 0, width: 5, height: 3)))
        #expect(picture(limited, width: 5, height: 4) == ["##...", "##...", "##...", "....."])
        let full = PixelMask(connectedTo: at(0, 0), of: image, in: PixelRegion(area: image.bounds))
        #expect(picture(full, width: 5, height: 4) == ["##.##", "##.##", "##.##", "#####"])
    }

    @Test func fillRunsAcrossTheBorderWhenTilesRepeat() {
        let image = image(["..#..", "..#..", "..#.."])
        let mask = PixelMask(connectedTo: at(0, 0), of: image, in: PixelRegion(area: image.bounds, wraps: true))
        #expect(picture(mask, width: 5, height: 3) == ["##.##", "##.##", "##.##"])
    }

    @Test func fillStaysInsideTheSelection() {
        let empty = PixelImage(width: 4, height: 2)
        let region = PixelRegion(area: empty.bounds, mask: PixelMask(PixelRect(x: 1, y: 0, width: 2, height: 2)))
        #expect(picture(PixelMask(connectedTo: at(1, 0), of: empty, in: region), width: 4, height: 2) == [".##.", ".##."])
        #expect(PixelMask(connectedTo: at(0, 0), of: empty, in: region) == nil)
    }

    @Test func colorsAreFoundEverywhere() {
        let image = image(["#.o#", ".o..", "#..#"])
        let mask = PixelMask(red, of: image, in: PixelRegion(area: image.bounds))
        #expect(picture(mask, width: 4, height: 3) == ["#..#", "....", "#..#"])
    }

    @Test func outlineGoesAroundShapes() {
        let image = image([".....", "..#..", "....."])
        let edge = PixelMask(aroundShapesOf: image, in: PixelRegion(area: image.bounds))
        #expect(picture(edge, width: 5, height: 3) == ["..#..", ".#.#.", "..#.."])
        let corner = self.image(["#...", "....", "....", "...."])
        let wrapped = PixelMask(aroundShapesOf: corner, in: PixelRegion(area: corner.bounds, wraps: true))
        #expect(picture(wrapped, width: 4, height: 4) == [".#.#", "#...", "....", "#..."])
    }

    @Test func lassoTakesTheInside() {
        let mask = PixelMask(lasso: [at(1, 0), at(5, 0), at(5, 4), at(1, 4)], in: PixelRect(x: 0, y: 0, width: 7, height: 5))
        #expect(mask?.bounds == PixelRect(x: 1, y: 0, width: 5, height: 5))
        #expect(mask?.isRectangle == true)
        let triangle = PixelMask(lasso: [at(0, 0), at(4, 4), at(0, 4)], in: PixelRect(x: 0, y: 0, width: 5, height: 5))
        #expect(picture(triangle, width: 5, height: 5) == ["#....", "##...", "###..", "####.", "#####"])
    }

    @Test func masksShrinkToTheirPixels() {
        let bits = [false, false, false, true, true, false, false, false, false]
        let mask = PixelMask(PixelRect(x: 10, y: 10, width: 3, height: 3), bits: bits)
        #expect(mask?.bounds == PixelRect(x: 10, y: 11, width: 2, height: 1))
        #expect(mask?.isRectangle == true)
        #expect(PixelMask(PixelRect(x: 0, y: 0, width: 2, height: 1), bits: [false, false]) == nil)
    }

    @Test func outlinesAreClosedLoops() throws {
        // A ring has an outer and an inner border.
        let image = image(["###", "#.#", "###"])
        let mask = try #require(PixelMask(red, of: image, in: PixelRegion(area: image.bounds)))
        var loops = 0, corners = 0
        mask.outline.applyWithBlock { element in
            if element.pointee.type == .closeSubpath { loops += 1 } else { corners += 1 }
        }
        #expect(loops == 2)
        #expect(corners == 12 + 4)
        #expect(mask.outline.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 3, height: 3))
    }
}

struct PixelImageChangeTests {
    @Test func editsAreRemembered() {
        var image = PixelImage(width: 16, height: 16)
        let start = image.revision
        image[2, 3] = red
        let middle = image.revision
        image.clear(PixelRect(x: 8, y: 8, width: 2, height: 2))
        #expect(image.area(changedSince: start) == PixelRect(x: 2, y: 3, width: 8, height: 7))
        #expect(image.area(changedSince: middle) == PixelRect(x: 8, y: 8, width: 2, height: 2))
        #expect(image.area(changedSince: image.revision)?.isEmpty == true)
        #expect(image.area(changedSince: PixelImage(width: 1, height: 1).revision) == nil)
        for _ in 0..<40 { image[0, 0] = blue }
        #expect(image.area(changedSince: start) == nil)
    }

    @Test func differenceIsTight() {
        let old = PixelImage(width: 32, height: 32)
        var new = old
        #expect(new.difference(from: old).isEmpty)
        new[4, 7] = red
        new[20, 9] = red
        #expect(new.difference(from: old) == PixelRect(x: 4, y: 7, width: 17, height: 3))
    }

    @Test func mergedLayersMatchAFullMergeAfterEveryEdit() {
        var sheet = Sheet(name: "", width: 32, height: 32, tileSize: 8)
        for index in 0..<3 {
            var layer = PixelLayer(name: "", image: PixelImage(width: 32, height: 32))
            layer.opacity = [1, 0.5, 0.25][index]
            layer.image.recolor(PixelMask(PixelRect(x: index * 4, y: 0, width: 16, height: 32))) { x, y, _ in RGBA(r: UInt8(x * 8), g: UInt8(y * 8), b: 90, a: 200) }
            sheet.layers.append(layer)
        }
        func full(_ sheet: Sheet) -> [RGBA] {
            var out = [RGBA](repeating: .clear, count: 32 * 32)
            for layer in sheet.layers where layer.isVisible {
                for index in out.indices { out[index] = layer.image.pixels[index].over(out[index], opacity: layer.opacity) }
            }
            return out
        }
        #expect(sheet.composite.pixels == full(sheet))
        for step in 0..<20 {
            sheet.layers[step % 4].image[step, 31 - step] = step % 3 == 0 ? .clear : red
            if step == 9 { sheet.layers[2].isVisible = false }
            if step == 14 { sheet.layers.swapAt(1, 3) }
            #expect(sheet.composite.pixels == full(sheet))
        }
    }
}

struct SheetTests {
    @Test func spacingAndMarginAreRemoved() {
        var image = PixelImage(width: 2 + 3 * 4 + 2, height: 2 + 2 * 4 + 1, fill: .black)
        let grid = SheetGrid(tileSize: 4, margin: 1, spacing: 1)
        #expect(grid.columns(in: image.width) == 3 && grid.rows(in: image.height) == 2)
        image[1 + 2 * 5, 1 + 5] = red
        let packed = grid.pack(image)
        #expect(packed.width == 12 && packed.height == 8)
        #expect(packed[8, 4] == red)
        #expect(packed.pixels.count { $0 == red } == 1)
    }

    @Test func theGridIsGuessedFromTheGaps() {
        let grid = SheetGrid(tileSize: 16, margin: 0, spacing: 1)
        var image = PixelImage(width: 5 * 17 - 1, height: 4 * 17 - 1)
        for row in 0..<4 {
            for column in 0..<5 {
                image.recolor(PixelMask(grid.tile(column: column, row: row))) { x, y, _ in RGBA(r: UInt8(x), g: UInt8(y), b: 7, a: 255) }
            }
        }
        #expect(SheetGrid.guess(for: image) == grid)
        #expect(SheetGrid.guess(for: PixelImage(width: 128, height: 64, fill: red)) == SheetGrid(tileSize: 16))
        #expect(SheetGrid.guess(for: PixelImage(width: 90, height: 54, fill: red)).tileSize == 18)
    }

    @Test func mergingDownKeepsTheLook() {
        var sheet = Sheet(name: "", width: 2, height: 1, tileSize: 1)
        sheet.layers[0].image = PixelImage(width: 2, height: 1, fill: blue)
        sheet.layers[0].opacity = 0.5
        var top = PixelLayer(name: "", image: PixelImage(width: 2, height: 1))
        top.image[0, 0] = red
        top.opacity = 0.5
        sheet.layers.append(top)
        let before = sheet.composite
        sheet.mergeLayerDown(at: 1)
        #expect(sheet.layers.count == 1)
        for (a, b) in zip(before.pixels, sheet.composite.pixels) {
            #expect(abs(Int(a.r) - Int(b.r)) <= 2 && abs(Int(a.b) - Int(b.b)) <= 2 && abs(Int(a.a) - Int(b.a)) <= 2)
        }
    }

    @Test func layersWithoutAnAlphaLockStillOpen() throws {
        var layer = PixelLayer(name: "Old", image: PixelImage(width: 1, height: 1))
        layer.locksAlpha = true
        let data = try JSONEncoder().encode(layer)
        #expect(try JSONDecoder().decode(PixelLayer.self, from: data).locksAlpha)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["locksAlpha"] = nil
        #expect(try !JSONDecoder().decode(PixelLayer.self, from: JSONSerialization.data(withJSONObject: old)).locksAlpha)
    }

    @Test func theCheckerboardFitsIntoTilesAndStepsUpByWholeFactors() {
        for (tile, side) in [(16, 4), (18, 3), (20, 5), (24, 6), (32, 8), (8, 2), (17, 1), (4, 1), (1, 1)] {
            #expect(Checkerboard.side(forTile: tile, pointsPerPixel: 100) == side)
        }
        for zoom in stride(from: 0.02, through: 8, by: 0.07) {
            let side = Checkerboard.side(forTile: 16, pointsPerPixel: zoom)
            #expect(CGFloat(side) * zoom >= Checkerboard.smallestSide)
            #expect(side % 4 == 0 && side.nonzeroBitCount == 1)
            #expect(side == 4 || CGFloat(side) * zoom < Checkerboard.smallestSide * 2)
        }
    }

    @Test func edgesAreTrimmedToWhatIsUsed() {
        var sheet = Sheet(name: "", width: 64, height: 64, tileSize: 16)
        #expect(sheet.filledSize(keeping: [at(1, 0)]) == PixelSize(width: 32, height: 16))
        sheet.layers[0].image[40, 20] = red
        #expect(sheet.filledSize(keeping: [at(1, 0)]) == PixelSize(width: 41, height: 21))
    }
}

struct ProjectMemoryTests {
    @Test func strokesOnlyKeepWhatTheyChanged() {
        let past = Project.starter()
        var present = past
        present.sheets[0].layers[0].image[5, 5] = red
        present.sheets[0].layers[0].image[9, 7] = red
        let memory = ProjectMemory(past, comparedTo: present)
        #expect(memory.pixelCount == 5 * 3)
        let restored = memory.restored(from: present)
        #expect(restored.sheets[0].layers[0].image.pixels == past.sheets[0].layers[0].image.pixels)
        #expect(restored.sheets[0].layers[0].image.revision == past.sheets[0].layers[0].image.revision)
    }

    @Test func aLongHistoryCanBeWalkedInBothDirections() {
        var states = [Project.starter()]
        for step in 1..<12 {
            var next = states[step - 1]
            switch step % 4 {
            case 0: next.sheets[0].layers.append(PixelLayer(name: "\(step)", image: PixelImage(width: next.sheets[0].width, height: next.sheets[0].height)))
            case 1: next.sheets[0].layers[0].image[step, step] = red
            case 2: next.sheets[0].resize(width: 128, height: 128 + step * 16)
            default: next.sheets[0].layers[next.sheets[0].layers.count - 1].image.clear(PixelRect(x: 0, y: 0, width: 128, height: 100))
            }
            states.append(next)
        }
        func matches(_ a: Project, _ b: Project) -> Bool {
            zip(a.sheets[0].layers, b.sheets[0].layers).allSatisfy { $0.image.pixels == $1.image.pixels } && a.sheets[0].layers.count == b.sheets[0].layers.count
        }
        let undo = zip(states, states.dropFirst()).map { ProjectMemory($0, comparedTo: $1) }
        let redo = zip(states, states.dropFirst()).map { ProjectMemory($1, comparedTo: $0) }
        var current = states[states.count - 1]
        for step in undo.indices.reversed() {
            current = undo[step].restored(from: current)
            #expect(matches(current, states[step]))
        }
        for step in redo.indices {
            current = redo[step].restored(from: current)
            #expect(matches(current, states[step + 1]))
        }
    }
}

struct ColorAdjustmentTests {
    @Test func neutralChangesNothing() {
        #expect(ColorAdjustment().apply(to: red) == red)
        for color in Palette.standard { #expect(RGBA(hsb: color.hsb) == color) }
    }

    @Test func hueTurnsAndBrightnessReachesBothEnds() {
        #expect(ColorAdjustment(hue: 1 / 3).apply(to: red) == RGBA(r: 0, g: 255, b: 0, a: 255))
        #expect(ColorAdjustment(brightness: 1).apply(to: red) == .white)
        #expect(ColorAdjustment(brightness: -1).apply(to: red) == .black)
        #expect(ColorAdjustment(saturation: -1).apply(to: red) == .white)
        #expect(ColorAdjustment(hue: 0.3).apply(to: .clear) == .clear)
    }
}
