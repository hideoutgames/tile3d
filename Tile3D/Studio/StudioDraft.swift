import Observation
import SwiftUI
import simd

/// A sprite on its way to becoming a model. Nothing of it reaches a project before somebody is done.
@Observable
final class StudioDraft {
    /// What a finger does on the picture.
    enum Tool { case select, draw }

    private(set) var sprite: StudioSprite?
    private(set) var recipe = StudioRecipe(parts: [], owners: [])
    /// The box that the sprite shows from above at an angle. Nil when it shows something else.
    private(set) var box: IsometricBox?
    /// What comes out of it. It takes a moment to follow.
    private(set) var model = StudioModel()
    var name = ""
    var tool = Tool.select
    /// The part in hand.
    var selection: UUID?
    /// Counts up with every new sprite, so that the canvas shows it from the start.
    private(set) var opened = 0

    /// What somebody can go back to.
    private struct Step: Equatable {
        var recipe: StudioRecipe
        var isWhole: Bool
    }

    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored private var past: [Step] = []
    @ObservationIgnored private var future: [Step] = []
    /// How it was before a drag.
    @ObservationIgnored private var before: Step?
    private var now: Step { Step(recipe: recipe, isWhole: isWhole) }

    /// The picture with the plain color around its thing, and without it. Nil when there is no such color.
    private var looks: (whole: StudioSprite, cut: StudioSprite)?
    private var isWhole = false

    @ObservationIgnored private let pixelsPerUnit: Int
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isBehind = false

    /// Whatever is larger in pixels is no sprite any more.
    private nonisolated static let largest = 128

    init(pixelsPerUnit: Int = 16) { self.pixelsPerUnit = pixelsPerUnit }

    // MARK: Opening

    /// Divides a sprite right away. A tile comes along with the picture of its whole sheet. Returns whether there is anything to see.
    @discardableResult
    func open(_ image: PixelImage, on sheet: PixelImage? = nil, name: String) -> Bool {
        let picture = image.withoutEnlargement.reduced(to: Self.largest), background = PlainBackground(of: picture, on: sheet)
        guard let whole = StudioSprite(picture) else { return false }
        looks = background.flatMap { StudioSprite($0.cut(from: picture)) }.map { (whole, $0) }
        isWhole = background?.isLikely != true
        let sprite = isWhole ? whole : looks?.cut ?? whole
        (self.sprite, self.name, recipe, selection, tool) = (sprite, name, PartFinder.recipe(for: sprite).recipe, nil, .select)
        (past, future, before) = ([], [], nil)
        opened += 1
        refresh()
        return true
    }

    // MARK: Parts

    var index: Int? { recipe.parts.firstIndex { $0.id == selection } }
    var part: StudioPart? { index.map { recipe.parts[$0] } }

    /// Every part has a color of its own, on the picture, in the list and on the model.
    static func hue(_ index: Int) -> UIColor {
        [.systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal, .systemYellow, .systemRed, .systemIndigo, .systemMint][index % 10]
    }

    /// Changes the part in hand.
    func update(_ change: (inout StudioPart) -> Void) {
        guard let index else { return }
        self.change { change(&$0.parts[index]) }
    }

    /// The part at a pixel of the sprite, or beside it when there is nothing.
    func part(at pixel: PixelPoint) -> UUID? {
        guard let sprite, !isIsometric, sprite.image.contains(pixel.x, pixel.y) else { return nil }
        let owner = recipe.owners[pixel.y * sprite.width + pixel.x]
        return owner >= 0 ? recipe.parts[owner].id : nil
    }

    /// Gives pixels to the part in hand.
    func take(_ pixels: some Sequence<Int>) {
        guard let sprite, let index else { return }
        let new = pixels.filter { sprite.isSolid[$0] && recipe.owners[$0] != index }
        guard !new.isEmpty else { return }
        change { for pixel in new { $0.owners[pixel] = index } }
    }

    /// Gives everything to the part in hand that hangs together with a pixel and looks like it.
    func fill(at pixel: PixelPoint) {
        guard let sprite, sprite.image.contains(pixel.x, pixel.y), sprite.isSolid[pixel.y * sprite.width + pixel.x] else { return }
        let start = pixel.y * sprite.width + pixel.x
        var found: Set<Int> = [start], open = [start]
        while let index = open.popLast() {
            for next in sprite.neighbors(index) where sprite.isSolid[next] && sprite.isLine[next] == sprite.isLine[start] && sprite.isAlike(index, next) && found.insert(next).inserted { open.append(next) }
        }
        take(found)
    }

    /// A new part is empty until somebody has drawn it.
    func addPart() {
        let names = Set(recipe.parts.map(\.name))
        guard let name = ((recipe.parts.count + 1)...).lazy.map({ String(localized: "Part \($0)") }).first(where: { !names.contains($0) }) else { return }
        let part = StudioPart(name: name, shape: .flat, depth: 2)
        change { $0.parts.append(part) }
        (selection, tool) = (part.id, .draw)
    }

    /// The parts around it take over its pixels.
    func remove(_ id: UUID) {
        guard let sprite, recipe.parts.count > 1, let index = recipe.parts.firstIndex(where: { $0.id == id }) else { return }
        change { recipe in
            recipe.parts.remove(at: index)
            recipe.owners = recipe.owners.map { $0 == index ? -1 : $0 > index ? $0 - 1 : $0 }
            PartFinder.spread(&recipe.owners, over: sprite.isSolid, width: sprite.width)
        }
        if selection == id { selection = nil }
    }

    /// Makes one part out of two. It stays what the other one was like.
    func join(_ id: UUID, with other: UUID) {
        guard let index = recipe.parts.firstIndex(where: { $0.id == id }), let target = recipe.parts.firstIndex(where: { $0.id == other }), index != target else { return }
        change { recipe in
            recipe.owners = recipe.owners.map { owner in
                let next = owner == index ? target : owner
                return next > index ? next - 1 : next
            }
            recipe.parts.remove(at: index)
        }
        selection = other
    }

    func rename(_ id: UUID, _ name: String) {
        guard let index = recipe.parts.firstIndex(where: { $0.id == id }), !name.isEmpty, name != recipe.parts[index].name else { return }
        change { $0.parts[index].name = name }
    }

    /// Goes back to the parts that the sprite had in the beginning.
    func divideAgain() {
        guard let sprite else { return }
        change { $0 = PartFinder.recipe(for: sprite).recipe }
        selection = nil
    }

    /// Makes a single body out of everything. It stays what the largest part was like.
    func joinAll() {
        guard recipe.parts.count > 1 else { return }
        var sizes = recipe.parts.map { _ in 0 }
        for owner in recipe.owners where owner >= 0 { sizes[owner] += 1 }
        guard let largest = sizes.indices.max(by: { (sizes[$0], $1) < (sizes[$1], $0) }) else { return }
        var body = recipe.parts[largest]
        // A whole sprite is there only once.
        (body.name, body.isPaired) = (String(localized: "Body"), false)
        change { recipe in
            recipe.parts = [body]
            recipe.owners = recipe.owners.map { min($0, 0) }
        }
        selection = body.id
    }

    var keepsOutline: Bool {
        get { recipe.keepsOutline }
        set { change { $0.keepsOutline = newValue } }
    }

    /// Whether the sprite becomes the box that it shows, and is not divided into parts.
    var isIsometric: Bool {
        get { recipe.isIsometric && box != nil }
        set {
            change { $0.isIsometric = newValue }
            if isIsometric { (selection, tool) = (nil, .select) }
        }
    }

    /// Whether the picture has a plain color around its thing.
    var hasBackground: Bool { looks != nil }

    /// Whether that color stays. The picture shows something else without it, so its parts are found again.
    var keepsBackground: Bool {
        get { isWhole }
        set {
            guard let looks, let old = self.sprite, newValue != isWhole, before == nil else { return }
            past.append(now)
            let sprite = newValue ? looks.whole : looks.cut
            var recipe = PartFinder.recipe(for: sprite).recipe
            // Only what somebody has said about the outline counts for both.
            if keepsOutline != (old.hasOutline && !old.isOutlineLikely) { recipe.keepsOutline = keepsOutline }
            (self.sprite, self.recipe, isWhole, selection, future) = (sprite, recipe, newValue, nil, [])
            refresh()
        }
    }

    // MARK: Undo

    private func change(_ body: (inout StudioRecipe) -> Void) {
        var next = recipe
        body(&next)
        guard next != recipe else { return }
        if before == nil { past.append(now) }
        (recipe, future) = (next, [])
        refresh()
    }

    /// Everything until `endChange` is one step.
    func beginChange() { before = before ?? now }

    func endChange() {
        guard let old = before else { return }
        before = nil
        guard old != now else { return }
        (past, future) = (past + [old], [])
        refreshUndo()
    }

    func undo() {
        guard before == nil, let next = past.popLast() else { return }
        future.append(now)
        travel(to: next)
    }

    func redo() {
        guard before == nil, let next = future.popLast() else { return }
        past.append(now)
        travel(to: next)
    }

    private func travel(to next: Step) {
        (recipe, isWhole) = (next.recipe, next.isWhole)
        if let looks { sprite = isWhole ? looks.whole : looks.cut }
        if index == nil { selection = nil }
        refresh()
    }

    private func refreshUndo() { (canUndo, canRedo) = (!past.isEmpty, !future.isEmpty) }

    // MARK: Model

    /// While somebody drags a slider, there may be more to do than there is time for. Then only the latest one of all changes counts.
    private func refresh() {
        refreshUndo()
        box = sprite?.box(withOutline: keepsOutline)
        isBehind = true
        guard task == nil else { return }
        task = Task {
            while isBehind, let sprite {
                isBehind = false
                model = await StudioModel.made(of: sprite, recipe, name: name, pixelsPerUnit: pixelsPerUnit)
            }
            task = nil
        }
    }

    /// Waits until the model has everything.
    func finished() async -> Project? {
        await task?.value
        return model.project
    }
}
