import Metal
import Observation
import SwiftUI
import simd

/// Pictures to build from. Most are cards that float over the canvas, and some stand in the scene.
///
/// They belong to the project, but not to the model: nothing here is a step for undo.
@Observable
final class ReferenceController {
    unowned let editor: Editor

    /// Takes all pictures out of sight and leaves them as they are.
    var isHidden = false { didSet { if isHidden { selection = nil } } }
    /// The picture whose controls show.
    var selection: Reference.ID?
    /// The card in hand, and where the finger has taken it.
    private(set) var held: (id: Reference.ID, frame: CGRect)?
    var layout = CardLayout()
    /// Bars that come and go with the tools. A card stays clear of them when it is put down, but does not jump whenever one gets longer.
    var bars: [CGRect] = []

    /// What a picker or an alert is asking right now, and which picture gets replaced by the answer.
    var question: Question?
    var replaced: Reference.ID?
    /// How many pictures are still being read.
    private(set) var waiting = 0

    /// The finger on a picture in the scene, where it has taken the picture, and how large that is.
    var grip: PictureGrip?
    var dragged: PictureStand?
    var dragLabel: String?

    enum Question { case photos, files, camera, removal }

    /// Takes pictures from other apps, for every view that they can be dropped on.
    @ObservationIgnored private(set) lazy var drop = PictureDrop(self)

    init(editor: Editor) { self.editor = editor }

    // MARK: Pictures

    private(set) var all: [Reference] {
        get { editor.document.references }
        set {
            editor.document.references = newValue
            loaded = loaded.filter { entry in newValue.contains { $0.id == entry.key } }
        }
    }

    subscript(id: Reference.ID?) -> Reference? { all.first { $0.id == id } }

    /// A picture that is being composed in Export has the canvas for itself.
    var isAllowed: Bool { editor.mode != .export || editor.export.tab == .model }
    var isShown: Bool { !isHidden && isAllowed }
    var cards: [Reference] { all.filter { $0.stand == nil } }

    func update(_ id: Reference.ID, _ change: (inout Reference) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
    }

    /// Called after undo, and when the file was changed by somebody else.
    func validate() {
        if selection != nil, self[selection] == nil {
            selection = nil
            cancelStroke()
        }
        if let id = held?.id, self[id] == nil { held = nil }
    }

    @Observable
    final class Loaded {
        fileprivate(set) var picture: ReferencePicture?
        /// Only for pictures in the scene.
        fileprivate(set) var texture: (any MTLTexture)?
        @ObservationIgnored fileprivate var isUploading = false

        fileprivate init(_ picture: ReferencePicture? = nil) { self.picture = picture }
    }

    @ObservationIgnored private var loaded: [Reference.ID: Loaded] = [:]

    /// Answers at once, and decodes a picture in the background when nobody has asked for it yet.
    func picture(of reference: Reference) -> ReferencePicture? { entry(of: reference).picture }

    func texture(of reference: Reference) -> (any MTLTexture)? {
        let entry = entry(of: reference)
        if entry.texture == nil, !entry.isUploading, let picture = entry.picture, let device = RenderPipelines.shared?.device {
            entry.isUploading = true
            Task { entry.texture = await picture.texture(on: device) }
        }
        return entry.texture
    }

    private func entry(of reference: Reference) -> Loaded {
        if let known = loaded[reference.id] { return known }
        let entry = Loaded(), data = reference.picture
        loaded[reference.id] = entry
        Task { entry.picture = await ReferencePicture.open(data) }
        return entry
    }

    // MARK: Adding

    /// Finds out what is behind the answer of a picker, a drop or the clipboard, which may take a while and never holds up the interface.
    typealias Source = @concurrent @Sendable () async -> Data?

    /// Lets people choose a picture, or shoot one.
    func ask(_ question: Question, replacing id: Reference.ID? = nil) { (replaced, self.question) = (id, question) }

    /// Adds pictures as cards, around a point of the window or where there is room. The first one can take the place of another picture.
    func add(_ sources: [Source], at point: CGPoint? = nil, replacing replaced: Reference.ID? = nil) {
        guard !sources.isEmpty else { return }
        isHidden = false
        waiting += sources.count
        Task { [weak editor = editor] in
            for (index, source) in sources.enumerated() {
                let data = await source()
                let made = if let data { await Reference.make(from: data) } else { nil as (reference: Reference, picture: ReferencePicture)? }
                // A picture from iCloud may take longer than people stay in the project.
                guard let editor else { return }
                withAnimation(.snappy(duration: 0.3)) {
                    if let made, let replaced, index == 0, self[replaced] != nil {
                        replace(replaced, with: made)
                    } else if let made {
                        insert(made, around: point.map { CGPoint(x: $0.x + CGFloat(index) * 28, y: $0.y + CGFloat(index) * 28) }, isAlone: sources.count == 1)
                    }
                    // Comes last. When something else changes before an animation, SwiftUI looks again while the picture is only announced,
                    // and nobody would tell it when the picture is there.
                    waiting -= 1
                }
                if made == nil { editor.problem = Editor.Problem(title: "The image can’t be opened.", CocoaError(data == nil ? .fileReadUnknown : .fileReadCorruptFile)) }
            }
        }
    }

    private func insert(_ made: (reference: Reference, picture: ReferencePicture), around point: CGPoint?, isAlone: Bool) {
        var card = made.reference, place = layout.first(for: card, around: cards.map(frame(of:)))
        if let point { place = layout.free(CGRect(x: point.x - place.width / 2, y: point.y - place.height / 2, width: place.width, height: place.height), around: bars) }
        layout.put(&card, at: place)
        loaded[card.id] = Loaded(made.picture)
        all.append(card)
        // Shows what can be done with it.
        selection = isAlone ? card.id : nil
    }

    /// The new picture keeps everything but the shape of the old one.
    private func replace(_ id: Reference.ID, with made: (reference: Reference, picture: ReferencePicture)) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        var next = made.reference
        let old = all[index]
        (next.place, next.size, next.opacity, next.stand) = (old.place, old.size, old.opacity, old.stand)
        next.stand?.size.y = (old.stand?.size.x ?? 1) * Float(next.height) / Float(next.width)
        loaded[next.id] = Loaded(made.picture)
        all[index] = next
        if selection == id { selection = next.id }
    }

    func removeSelected() {
        guard let selection else { return }
        withAnimation(.snappy(duration: 0.25)) {
            all.removeAll { $0.id == selection }
            self.selection = nil
        }
    }

    // MARK: Cards

    /// Where a card shows, in the window.
    func frame(of card: Reference) -> CGRect { held?.id == card.id ? held!.frame : layout.frame(of: card) }

    func select(_ id: Reference.ID) {
        _ = editor.pictureCamera.putAway()
        raise(id)
        selection = id
    }

    /// Shows the controls of a card, or hides them again.
    func tapCard(_ id: Reference.ID) {
        guard !editor.hidesTools else { return }
        if selection == id { selection = nil } else { select(id) }
    }

    /// Hides the controls. A tap that does so should do nothing else, which is why this tells whether there were any.
    func putAway() -> Bool {
        guard selection != nil else { return false }
        selection = nil
        return true
    }

    /// Puts a card on top of the others.
    private func raise(_ id: Reference.ID) {
        guard all.last?.id != id, let index = all.firstIndex(where: { $0.id == id }) else { return }
        all.append(all.remove(at: index))
    }

    func hold(_ id: Reference.ID, at frame: CGRect) { held = (id, frame) }

    /// Puts the card in hand down. It glides on a little, and then moves out of the way of panels.
    func letGo(velocity: CGVector = .zero) {
        guard let (id, frame) = held else { return }
        let way: CGFloat = hypot(velocity.dx, velocity.dy) > 300 ? 0.12 : 0, isCalm = UIAccessibility.isReduceMotionEnabled
        let end = layout.free(frame.offsetBy(dx: isCalm ? 0 : velocity.dx * way, dy: isCalm ? 0 : velocity.dy * way), around: bars)
        withAnimation(isCalm ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.12)) {
            update(id) { layout.put(&$0, at: end) }
            raise(id)
            held = nil
        }
    }
}
