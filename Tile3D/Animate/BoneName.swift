/// What the name of a bone says about it.
///
/// Every app has its own way to write names, so they are taken apart into words first. `mixamorig:LeftUpLeg`, `thigh_l` and `leg.upper.L`
/// all mean the same, and a swing has no wing.
nonisolated struct BoneName {
    enum Part { case hips, body, spine, neck, head, shoulder, arm, forearm, leg, thigh, shin, foot, wing, tail, link }

    /// Nil when the name says nothing, or something that is no part of a body.
    private(set) var part: Part?
    /// Whether it belongs to the front or the back legs of an animal, when the name says so.
    private(set) var isFront: Bool?
    private(set) var isLeft: Bool?
    /// Whether it is the outer part of a wing.
    private(set) var isTip = false
    /// Whether it is known to be something else, such as a hand or a hat.
    private(set) var isOther = false

    init(_ name: String) {
        var isUpper = false, isLower = false, isFore = false, ends = false, letters: [String] = []
        let words = Self.words(in: name)
        for word in words {
            switch Self.meanings[word] {
            // The last one counts: the shoulder of an arm is a shoulder.
            case .part(let part): self.part = part
            case .side(let isLeft): self.isLeft = isLeft
            case .front: isFront = true
            case .fore: isFore = true
            case .back: isFront = false
            case .upper: isUpper = true
            case .lower: isLower = true
            case .end: ends = true
            case .other: isOther = true
            case nil: letters.append(word)
            }
        }
        // The back of a person, and not a leg at the back.
        if part == nil, isFront == false, isLeft == nil { part = .spine }
        switch part {
        case .leg where isUpper: part = .thigh
        case .leg where isLower, .thigh where isLower: part = .shin
        case .arm where isLower || isFore: part = .forearm
        case .body where isUpper: part = .spine
        case .body where isLower: part = .hips
        case .spine where isLower && words.contains("torso"): part = .hips
        case .wing: (isTip, ends) = (ends || words.contains("tip"), false)
        case .tail: ends = false
        default: break
        }
        if isOther || ends { part = nil }
        guard isLeg else {
            isFront = nil
            return
        }
        if isFore { isFront = true }
        // Legs are often told apart by letters alone, such as FL for the front left one.
        for word in letters {
            switch word {
            case "f": isFront = true
            case "b", "h": isFront = false
            case "fl", "lf": (isFront, isLeft) = (true, true)
            case "fr", "rf": (isFront, isLeft) = (true, false)
            case "bl", "hl", "rl", "lb", "lh": (isFront, isLeft) = (false, true)
            case "br", "hr", "rr", "rb", "rh": (isFront, isLeft) = (false, false)
            default: break
            }
        }
    }

    var isLeg: Bool { [.leg, .thigh, .shin, .foot].contains(part) }

    // MARK: Words

    private enum Meaning { case part(Part), side(isLeft: Bool), front, fore, back, upper, lower, end, other }

    private static let meanings: [String: Meaning] = {
        var result: [String: Meaning] = [
            "left": .side(isLeft: true), "l": .side(isLeft: true), "right": .side(isLeft: false), "r": .side(isLeft: false),
            "front": .front, "fore": .fore, "back": .back, "hind": .back, "rear": .back, "upper": .upper, "up": .upper, "lower": .lower,
            "end": .end, "nub": .end
        ]
        let parts: [(Part, String)] = [
            (.hips, "hip hips pelvis"), (.body, "body"), (.spine, "spine chest torso abdomen stomach belly waist rib ribs ribcage trunk"),
            (.neck, "neck"), (.head, "head skull"), (.shoulder, "shoulder clavicle collar collarbone scapula"),
            (.arm, "arm arms bicep humerus"), (.forearm, "forearm elbow"), (.leg, "leg legs"), (.thigh, "thigh femur"),
            (.shin, "shin calf knee tibia shank hock"), (.foot, "foot feet toe toes ankle ball paw hoof heel"),
            (.wing, "wing wings flipper"), (.tail, "tail"), (.link, "link chain rope segment tentacle")
        ]
        for (part, words) in parts { for word in words.split(separator: " ") { result[String(word)] = .part(part) } }
        // Hands and faces follow, and whatever is worn or held is no part of the body. Helpers of other apps move nothing.
        let others = """
            hand wrist palm finger fingers thumb pinky fist claw ear ears eye eyes jaw mouth beak snout nose horn tongue hair \
            hat helmet armor armour pad guard plate band strap belt bag pack cape scarf cloth skirt sword shield weapon light lamp mirror rest \
            chair wheel twist roll ik fk pole target ctrl control helper socket effector goal
            """
        for word in others.split(whereSeparator: \.isWhitespace) { result[String(word)] = .other }
        return result
    }()

    /// Words that say nothing, but are often written together with others.
    private static let fillers: Set<String> = ["mixamorig", "bone", "joint", "jnt", "bip", "tip"]

    private static func words(in name: String) -> [String] {
        let characters = Array(name)
        var words: [String] = [], word = ""
        for (index, character) in characters.enumerated() {
            // A new word begins at every capital, in a row of them at the last one, as in LArm.
            let isStart = character.isUppercase && index > 0 && (characters[index - 1].isLowercase || index + 1 < characters.count && characters[index + 1].isLowercase)
            if !character.isLetter || isStart {
                words.append(word)
                word = ""
            }
            if character.isLetter { word += character.lowercased() }
        }
        return (words + [word]).filter { !$0.isEmpty }.flatMap { divided($0[...]) ?? [$0] }
    }

    /// Finds the words in something like `leftupleg`. Nil when anything is left over.
    private static func divided(_ text: Substring) -> [String]? {
        guard !text.isEmpty else { return [] }
        for end in text.indices.reversed() {
            let word = String(text[...end])
            guard meanings[word] != nil || fillers.contains(word), let rest = divided(text[text.index(after: end)...]) else { continue }
            return [word] + rest
        }
        return nil
    }
}
