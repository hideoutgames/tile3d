import Foundation

/// The magnifier that shows which color gets picked.
struct Loupe: Equatable {
    /// In the window.
    var location: CGPoint
    var sheet: UUID
    var point: PixelPoint
    /// Nil over empty pixels.
    var color: RGBA?
    /// The colors around the finger, row by row, when they come from a picture to build from instead of a sheet.
    var picture: [RGBA]?
}

/// Choosing colors, and changing the palette.
extension PixelController {
    // MARK: Picking

    func pick(at point: PixelPoint, sheet id: UUID, location: CGPoint) {
        guard let sheet = editor.project.sheet(id) else { return }
        if playsPictures { playsPictures = false }
        let found = sheet.bounds.contains(point.x, point.y) ? sheet.composite[point.x, point.y] : .clear
        loupe = Loupe(location: location, sheet: id, point: point, color: found.a > 0 ? found : nil)
    }

    func endPicking(keeping: Bool) {
        if keeping, let picked = loupe?.color { choose(picked) }
        if loupe != nil { loupe = nil }
        if isPicking { isPicking = false }
    }

    /// Takes a color that somebody asked for. Whoever does that while moving around wants to draw next.
    func choose(_ color: RGBA) {
        self.color = color
        if tool == .move { tool = drawingTool.usesColor ? drawingTool : .pencil }
    }

    func swapColors() { (color, secondColor) = (secondColor, color) }

    /// The colors that a gradient goes through. Finding them takes a moment, so the last answer is kept.
    var blend: PaletteBlend {
        let key = [color, secondColor] + editor.project.palette
        if let knownBlend, knownBlend.key == key { return knownBlend.blend }
        let blend = PaletteBlend(from: color, to: secondColor, palette: editor.project.palette)
        knownBlend = (key, blend)
        return blend
    }

    static let recentLimit = 8

    /// Keeps a color at hand after it has been drawn with.
    func noteUse(of color: RGBA) {
        guard recentColors.first != color else { return }
        recentColors = Array(([color] + recentColors.filter { $0 != color }).prefix(Self.recentLimit))
    }

    // MARK: Palette

    private func changePalette(_ colors: [RGBA]) {
        let colors = Palette.unique(colors)
        guard colors != editor.project.palette else { return }
        editor.change(StepName("Palette", "paintpalette")) { $0.palette = colors }
    }

    func addColorToPalette() { changePalette(editor.project.palette + [color]) }
    func removeFromPalette(_ color: RGBA) { changePalette(editor.project.palette.filter { $0 != color }) }
    func sortPalette() { changePalette(Palette.sorted(editor.project.palette)) }
    func usePalette(_ colors: [RGBA]) { changePalette(colors) }

    /// Moves a color in front of another one, or to the end.
    func movePaletteColor(_ color: RGBA, before other: RGBA?) {
        var colors = editor.project.palette.filter { $0 != color }
        colors.insert(color, at: other.flatMap(colors.firstIndex) ?? colors.count)
        changePalette(colors)
    }

    /// Fills the gap between a palette color and the current one with even steps, right behind the palette color.
    func addRamp(from start: RGBA, steps: Int) {
        var colors = editor.project.palette
        guard let index = colors.firstIndex(of: start) else { return }
        let known = Set(colors), ramp = Palette.ramp(from: start, to: color, steps: steps).filter { !known.contains($0) }
        colors.insert(contentsOf: ramp + (known.contains(color) ? [] : [color]), at: index + 1)
        changePalette(colors)
    }

    func useSheetColorsAsPalette() {
        guard let colors = sheet?.composite.dominantColors(limit: 64), !colors.isEmpty else { return }
        usePalette(Palette.sorted(colors))
    }

    /// Changes a color in the palette and everywhere on the sheet.
    func replaceEverywhere(_ old: RGBA, with new: RGBA) {
        guard old != new, let index = editor.project.sheetIndex(sheet?.id) else { return }
        editor.change(StepName("Replace Color", "rectangle.2.swap")) { project in
            project.palette = Palette.unique(project.palette.map { $0 == old ? new : $0 })
            for layer in project.sheets[index].layers.indices {
                let image = project.sheets[index].layers[layer].image
                guard let mask = PixelMask(old, of: image, in: PixelRegion(area: image.bounds)) else { continue }
                project.sheets[index].layers[layer].image.recolor(mask) { _, _, _ in new }
            }
        }
    }

    // MARK: Adjusting

    func beginAdjusting() {
        cancel()
        adjustment = ColorAdjustment()
    }

    /// Shows the change without keeping it yet. A selection only covers its own layer, everything else all layers.
    func showAdjustment() {
        guard let adjustment, let place, let mask = editedArea else { return }
        let base = editor.project
        if live == nil { live = base }
        for layer in base.sheets[place.sheet].layers.indices where selection == nil || layer == place.layer {
            guard !base.sheets[place.sheet].layers[layer].isLocked else { continue }
            adjustment.apply(to: &live!.sheets[place.sheet].layers[layer].image, in: mask, over: base.sheets[place.sheet].layers[layer].image)
        }
    }

    func finishAdjusting(keeping: Bool) {
        guard adjustment != nil else { return }
        if keeping { commit(StepName("Adjust Colors", "slider.horizontal.3")) }
        live = nil
        adjustment = nil
    }
}
