import Foundation
import Testing
import simd
@testable import Tile3D

struct PaletteTests {
    private let red = RGBA(r: 255, g: 0, b: 0, a: 255)

    // MARK: Files

    @Test func hexListsAreRead() {
        let colors = PaletteFile.colors(in: Data("; made by hand\n1a1c2c\n#5D275D\n\nffB13E53\n1a1c2c\n".utf8))
        #expect(colors == [RGBA(r: 0x1A, g: 0x1C, b: 0x2C, a: 255), RGBA(r: 0x5D, g: 0x27, b: 0x5D, a: 255), RGBA(r: 0xB1, g: 0x3E, b: 0x53, a: 255)])
    }

    @Test func gimpPalettesAreRead() {
        let text = "GIMP Palette\nName: Test\nColumns: 4\n#\n 26  28  44\tNight\n255 0 0 Red\n"
        #expect(PaletteFile.colors(in: Data(text.utf8)) == [RGBA(r: 26, g: 28, b: 44, a: 255), red])
    }

    @Test func jascPalettesAreRead() {
        #expect(PaletteFile.colors(in: Data("JASC-PAL\r\n0100\r\n2\r\n255 0 0\r\n0 0 255\r\n".utf8)) == [red, RGBA(r: 0, g: 0, b: 255, a: 255)])
    }

    @Test func windowsPalettesAreRead() {
        var data = Data("RIFF".utf8) + Data([24, 0, 0, 0]) + Data("PAL data".utf8)
        data += Data([12, 0, 0, 0, 0, 3, 2, 0, 255, 0, 0, 0, 1, 2, 3, 0])
        #expect(PaletteFile.colors(in: data) == [red, RGBA(r: 1, g: 2, b: 3, a: 255)])
    }

    @Test func swatchExchangeFilesAreRead() {
        func number(_ value: Int, _ count: Int) -> Data { Data((0..<count).reversed().map { UInt8(value >> ($0 * 8) & 0xFF) }) }
        func float(_ value: Float) -> Data { number(Int(value.bitPattern), 4) }
        func block(_ model: String, _ values: [Float]) -> Data {
            let body = number(2, 2) + Data([0, 65, 0, 0]) + Data(model.utf8) + values.reduce(Data()) { $0 + float($1) } + number(0, 2)
            return number(1, 2) + number(body.count, 4) + body
        }
        let group = number(0xC001, 2) + number(4, 4) + number(1, 2) + number(0, 2)
        let data = Data("ASEF".utf8) + number(0x10000, 4) + number(4, 4) + group + block("RGB ", [1, 0, 0]) + block("Gray", [0]) + block("CMYK", [0, 0, 0, 0])
        #expect(PaletteFile.colors(in: data) == [red, .black, .white])
        // A file that ends too early must not be read past its end.
        #expect(PaletteFile.colors(in: data.prefix(60)) == [red])
    }

    @Test func picturesGiveTheirColorsInOrder() {
        var image = PixelImage(width: 3, height: 1, fill: red)
        image[1, 0] = .black
        #expect(PaletteFile.colors(in: image.pngData) == [red, .black])
        #expect(PaletteFile.colors(in: Data("nothing to see".utf8)) == nil)
        #expect(PaletteFile.colors(in: Data()) == nil)
    }

    @Test func hexNumbersGoBothWays() {
        #expect(RGBA(hex: "#f00") == red)
        #expect(RGBA(hex: "FF000080") == RGBA(r: 255, g: 0, b: 0, a: 128))
        #expect(red.hex == "FF0000")
        #expect(RGBA(hex: "FF00") == nil && RGBA(hex: "red") == nil && RGBA(hex: "+F0000") == nil)
    }

    // MARK: Steps

    @Test func shadingWalksAlongARamp() {
        // The standard palette keeps every hue in a column of five steps from light to dark.
        let steps = PaletteSteps(Palette.standard)
        for hue in 0..<8 {
            let column = (0..<5).map { Palette.standard[$0 * 8 + hue] }
            for index in 0..<4 {
                #expect(steps.step(from: column[index], lighter: false) == column[index + 1], "hue \(hue), step \(index)")
                #expect(steps.step(from: column[index + 1], lighter: true) == column[index], "hue \(hue), step \(index)")
            }
        }
    }

    @Test func shadingKeepsTheHueInAnUnsortedPalette() {
        // Colors in the order in which they were found on a sheet. The brown right above the slate is no step of it.
        let found = ["CB815E", "6F3E43", "AB6158", "F4AC66", "ECB06E", "C88563", "F3D8B4", "DFDFDF",
                     "565656", "AEAFB0", "FFFFFF", "9FA5BD", "434A5F", "727890", "DCE1E7"].compactMap(RGBA.init(hex:))
        let steps = PaletteSteps(found), slate = [found[12], found[13], found[11], found[14]]
        for (dark, light) in zip(slate, slate.dropFirst()) { #expect(steps.step(from: dark, lighter: true) == light) }
        #expect(steps.step(from: slate[2], lighter: false) == slate[1] && steps.step(from: slate[1], lighter: false) == slate[0])
        // Orange gets darker as brown, although a gray is right below it.
        #expect(steps.step(from: found[0], lighter: false) == found[2] && steps.step(from: found[2], lighter: false) == found[1])
    }

    @Test func shadingWalksAlongRampsInRows() {
        let steps = PaletteSteps(BuiltInPalette.own[0].colors), row = BuiltInPalette.own[0].colors.prefix(8)
        for (dark, light) in zip(row, row.dropFirst()) {
            #expect(steps.step(from: dark, lighter: true) == light && steps.step(from: light, lighter: false) == dark)
        }
    }

    @Test func shadingStopsAtTheEndsAndKeepsOpacity() {
        let steps = PaletteSteps([.black, RGBA(r: 128, g: 128, b: 128, a: 255), .white])
        #expect(steps.step(from: .white, lighter: true) == .white)
        #expect(steps.step(from: .clear, lighter: true) == .clear)
        #expect(steps.step(from: RGBA(r: 0, g: 0, b: 0, a: 90), lighter: true) == RGBA(r: 128, g: 128, b: 128, a: 90))
        #expect(PaletteSteps([]).step(from: red, lighter: true) == red)
    }

    @Test func blendsStayInsideThePalette() {
        let palette = Palette.standard, start = palette[0], end = palette[32]
        let blend = PaletteBlend(from: start, to: end, palette: palette)
        #expect(blend.steps.first == start && blend.steps.last == end)
        #expect(blend.steps.count >= 4)
        #expect(Set(blend.steps).isSubset(of: Set(palette)))
        for value in [-1, 0, 0.3, 0.5, 1, 2] {
            for x in 0..<4 { #expect(palette.contains(blend.color(at: value, x: x, y: 1, isDithered: true))) }
        }
        #expect(blend.color(at: 0, x: 0, y: 0, isDithered: true) == start)
        #expect(blend.color(at: 1, x: 3, y: 3, isDithered: true) == end)
        #expect(PaletteBlend(from: start, to: start, palette: palette).steps == [start])
    }

    @Test func blendsFollowTheRampsOfThePalette() {
        // Whites, grays and black sit in the last row of the standard palette.
        let grays = Array(Palette.standard.suffix(8))
        #expect(PaletteBlend(from: grays[0], to: grays[7], palette: Palette.standard).steps == grays)
        for palette in BuiltInPalette.all where palette.id == "Dusk" || palette.id == "Ember" {
            let ramp = Array(palette.colors[palette.id == "Dusk" ? 0..<8 : 8..<16])
            #expect(PaletteBlend(from: ramp[0], to: ramp[7], palette: palette.colors).steps == ramp)
        }
        // From orange to a cool gray, cream lies on the way and dark gray does not.
        let rock = ["CB815E", "F4AC66", "ECB06E", "F3D8B4", "DFDFDF", "565656", "AEAFB0", "DCE1E7"].compactMap { RGBA(hex: $0) }
        let steps = PaletteBlend(from: rock[0], to: rock[7], palette: rock).steps
        #expect(steps.contains(rock[3]) && !steps.contains(rock[5]) && !steps.contains(rock[6]))
        #expect(PaletteBlend(from: .black, to: .white, palette: []).steps == [.black, .white])
    }

    @Test func rampsGetSteadilyLighter() {
        let ramp = [RGBA.black] + Palette.ramp(from: .black, to: .white, steps: 5) + [.white]
        #expect(ramp.count == 7)
        for (a, b) in zip(ramp, ramp.dropFirst()) { #expect(a.lab.x < b.lab.x) }
    }

    @Test func labGoesBothWays() {
        for color in Palette.standard {
            let back = RGBA(lab: color.lab)
            #expect(abs(Int(back.r) - Int(color.r)) <= 2 && abs(Int(back.g) - Int(color.g)) <= 2 && abs(Int(back.b) - Int(color.b)) <= 2)
        }
    }

    @Test func builtInPalettesAreClean() {
        for palette in BuiltInPalette.all {
            #expect(Set(palette.colors).count == palette.colors.count, "\(palette.id) repeats a color")
            #expect(palette.colors.allSatisfy { $0.a == 255 })
        }
        #expect(Set(BuiltInPalette.all.map(\.id)).count == BuiltInPalette.all.count)
        #expect(BuiltInPalette.popular.map(\.colors.count) == [16, 16, 32, 32, 46, 64, 64, 64])
        #expect(BuiltInPalette.popular.allSatisfy { Set($0.colors).count == $0.colors.count })
        #expect(BuiltInPalette.popular[0].colors[8] == RGBA(r: 255, g: 0, b: 77, a: 255))
    }

    @Test func sortingKeepsEveryColor() {
        let shuffled = Array(Palette.standard.reversed())
        let sorted = Palette.sorted(shuffled)
        #expect(Set(sorted) == Set(shuffled) && sorted.count == shuffled.count)
        #expect(Palette.sorted(sorted) == sorted)
    }
}
