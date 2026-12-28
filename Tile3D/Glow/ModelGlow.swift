import Foundation

/// A finger that lights things one after another. When it begins on something that shines, it puts them out instead, or lets them move.
struct LightingStroke {
    let effect: GlowEffect
    /// What it has reached already, by sheet.
    var done: [(sheet: UUID, mask: PixelMask)] = []
}

/// The glow tool of Model mode, so that nobody has to leave it for a lamp. It works like a tap in Pixel mode.
extension ModelingController {
    /// The pixel of a sheet below a finger.
    private func pixel(_ touch: CanvasTouch) -> (sheet: Sheet, point: PixelPoint)? {
        guard let hit = sceneHit(touch), let uv = hit.mesh.textureCoordinate(on: hit.face, at: hit.point), let sheet = editor.project.sheet(hit.mesh.faces[hit.face].sheet) else { return nil }
        let area = hit.mesh.faces[hit.face].pixelArea
        return (sheet, PixelPoint(x: min(max(Int(uv.x.rounded(.down)), area.x), area.maxX - 1), y: min(max(Int(uv.y.rounded(.down)), area.y), area.maxY - 1)))
    }

    func beginLighting(_ touch: CanvasTouch) {
        guard let place = pixel(touch) else { return }
        editor.beginChange(.glow)
        moveLighting(LightingStroke(effect: editor.pixels.glowEffect(at: place.point, on: place.sheet)), touch)
    }

    func moveLighting(_ lighting: LightingStroke, _ touch: CanvasTouch) {
        var lighting = lighting
        stroke = .light(lighting)
        guard let place = pixel(touch), !lighting.done.contains(where: { $0.sheet == place.sheet.id && $0.mask.contains(place.point.x, place.point.y) }),
              let index = editor.project.sheetIndex(place.sheet.id) else { return }
        guard lighting.effect == .light || place.sheet.glow(at: place.point) > 0 else { return }
        let masks = editor.pixels.glowMasks(around: place.point, on: place.sheet, in: PixelRegion(area: place.sheet.bounds))
        guard !masks.isEmpty else { return }
        lighting.done += masks.map { (place.sheet.id, $0) }
        stroke = .light(lighting)
        editor.change { project in for mask in masks { editor.pixels.apply(lighting.effect, to: mask, on: &project.sheets[index]) } }
    }

    func endLighting(_ lighting: LightingStroke) {
        guard !lighting.done.isEmpty else { return editor.cancelChange() }
        editor.change { project in for index in project.sheets.indices { project.sheets[index].dropLostGlow() } }
        editor.pixels.noteGlow(since: editor.projectBeforeChange)
        editor.endChange()
    }
}
