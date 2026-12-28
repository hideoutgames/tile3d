import Foundation
import simd

/// Light that belongs to the pixels of a sheet. People never see it as a layer. They only see what shines.
nonisolated extension Sheet {
    /// How strongly a pixel shines, from 0 to 255.
    func glow(at point: PixelPoint) -> UInt8 { glow?.image[point.x, point.y].a ?? 0 }

    /// Whether any light on the sheet gets darker and brighter by itself.
    var hasMovingLight: Bool { glow?.image.pixels.contains { $0.a > 0 && $0.r < 255 } ?? false }

    /// Whether nothing is left of a pixel on any layer, also on those that are hidden.
    func isEmpty(at point: PixelPoint) -> Bool { layers.allSatisfy { $0.image[point.x, point.y].a == 0 } }

    /// Changes the light in place. A sheet without any gets a dark picture first.
    mutating func updateGlow(_ change: (inout PixelImage) -> Void) {
        if glow == nil { glow = PixelLayer(name: "", image: PixelImage(width: width, height: height)) }
        change(&glow!.image)
    }

    mutating func setGlow(_ strength: UInt8, _ motion: LightMotion? = nil, of mask: PixelMask) {
        guard glow != nil || strength > 0 else { return }
        updateGlow { $0.recolor(mask) { _, _, _ in RGBA.glow(strength, motion) } }
    }

    /// Takes the light away from pixels that were erased. Without any light left, nothing remains of it.
    mutating func dropLostGlow() {
        guard let old = glow?.image.pixels else { return }
        let pictures = layers.map(\.image.pixels)
        var shines = false, lost: [PixelPoint] = []
        for index in old.indices where old[index].a > 0 {
            if pictures.contains(where: { $0[index].a > 0 }) { shines = true } else { lost.append(PixelPoint(x: index % width, y: index / width)) }
        }
        if !shines { return glow = nil }
        if let area = PixelRect(around: lost) {
            let width = width
            glow?.image.edit(in: area) { out in for point in lost { out[point.y * width + point.x] = .clear } }
        }
    }

    /// The colors of everything that shines, as bright as its light, on black. This is what other apps expect.
    var emission: PixelImage? {
        guard let glow else { return nil }
        let colors = composite
        var result = PixelImage(width: width, height: height, fill: .black)
        result.edit { out in
            for index in out.indices where glow.image.pixels[index].a > 0 {
                let color = colors.pixels[index].glowing(glow.image.pixels[index].a)
                out[index] = RGBA(r: color.r, g: color.g, b: color.b, a: 255)
            }
        }
        return result
    }
}

nonisolated extension Sheet {
    /// A part of the sheet for a small picture of it. At night, only what shines keeps its colors, like on the flat sheet.
    func picture(of area: PixelRect, isNight: Bool) -> PixelImage {
        var result = composite.cropped(to: area)
        guard isNight else { return result }
        let light = glow?.image.cropped(to: area)
        result.recolor(PixelMask(result.bounds)) { x, y, old in
            let color = SIMD3(Float(old.r), Float(old.g), Float(old.b)), gray = SIMD3(repeating: dot(color, SIMD3(0.3, 0.59, 0.11)))
            let dark = simd_mix(color, gray, SIMD3(repeating: 0.4)) * SIMD3(0.24, 0.29, 0.42)
            let shown = simd_mix(dark, color, SIMD3(repeating: pow(Float(light?[x, y].a ?? 0) / 255, 0.6)))
            return RGBA(r: UInt8(shown.x), g: UInt8(shown.y), b: UInt8(shown.z), a: old.a)
        }
        return result
    }
}

nonisolated extension RGBA {
    /// The light that a pixel of this color gives off, multiplied with how strong it is.
    func glowing(_ strength: UInt8) -> RGBA {
        let share = (UInt16(a) * UInt16(strength) + 127) / 255
        func part(_ value: UInt8) -> UInt8 { UInt8((UInt16(value) * share + 127) / 255) }
        return RGBA(r: part(r), g: part(g), b: part(b), a: UInt8(share))
    }
}
