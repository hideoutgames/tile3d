import Foundation
import simd

/// What a timelapse looks like.
nonisolated struct TimelapseSettings: Codable, Equatable, Sendable {
    enum Camera: String, CaseIterable, Identifiable, Codable, Sendable {
        /// One slow turn around the model.
        case turntable
        /// From where people looked while they worked.
        case mine
        case still

        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .turntable: "Turntable"
            case .mine: "My View"
            case .still: "Still"
            }
        }
    }

    var seconds = 20
    var camera = Camera.turntable
    /// Whether a sheet shows in the corner while people draw on it.
    var showsSheets = true

    static let lengths = [10, 15, 20, 30, 45, 60, 120]
}

/// A sheet in the corner of a finished picture.
nonisolated struct SheetCard: Equatable, Sendable {
    var sheet: UUID
    /// Below 1 while it comes and goes.
    var opacity: Float
}

/// Puts the moments of a reel into a video: which of them every image shows, from where, and with what in the corner.
///
/// Every step gets the same time, whether somebody thought about it for a second or for a day. The video ends with the finished model, exactly the
/// way people have composed its picture.
nonisolated struct TimelapseCut: Sendable {
    struct Image: Equatable, Sendable {
        /// The number of the state that it shows.
        var state: Int
        var view: StepView
        var card: SheetCard?
    }

    /// How people have composed the picture of the finished model.
    struct Frame: Equatable, Sendable {
        var camera: PictureCamera
        /// Width divided by height.
        var aspect: Float
    }

    private(set) var images: [Image]
    /// How far the finished model reaches from its middle, along every axis.
    private let size: SIMD3<Float>

    /// The model stays the way it began for a moment, and longer the way it ends.
    private static let start = 0.4
    static func rest(of seconds: Int) -> Double { min(max(Double(seconds) * 0.12, 2), 4) }

    init(_ reel: TimelapseReel, _ settings: TimelapseSettings, framesPerSecond rate: Double, frame: Frame) {
        let moments = Self.moments(of: reel, withSheets: settings.showsSheets), last = moments.count - 1
        let count = max(Int((Double(settings.seconds) * rate).rounded()), 1), end = count - Int((Self.rest(of: settings.seconds) * rate).rounded()), start = Int(Self.start * rate)
        let places = (0..<count).map { $0 >= end ? last : min(max($0 - start, 0) * moments.count / max(end - start, 1), last) }
        let views = CameraPath(moments: moments, places: places, end: end, rate: rate, frame: frame).views(settings.camera)
        let cards = settings.showsSheets ? Self.cards(moments, places, rate) : Array(repeating: nil, count: count)
        images = (0..<count).map { Image(state: moments[places[$0]].state, view: views[$0], card: cards[$0]) }
        let points = moments[last].points
        size = points.first.map { (points.reduce($0, simd_max) - points.reduce($0, simd_min)) / 2 } ?? .one
    }

    /// Everything that can be seen, on the model or on a sheet in the corner. A new sheet cannot before somebody draws on it. It begins with the first
    /// thing that there is to see, because that image stands for the whole video wherever somebody shares it.
    private static func moments(of reel: TimelapseReel, withSheets: Bool) -> [TimelapseReel.Moment] {
        let moments = reel.moments.filter { $0.changesModel || withSheets && $0.sheet != nil }
        guard let first = moments.firstIndex(where: { !$0.points.isEmpty || withSheets && $0.sheet != nil }) else { return moments }
        return Array(moments[first...])
    }

    /// Puts a camera where it is in one of the images. Its place in the picture stays the same.
    func aim(_ camera: inout OrbitCamera, at index: Int) {
        let view = images[index].view
        (camera.target, camera.yaw, camera.pitch, camera.distance) = (view.target, view.yaw, view.pitch, view.distance)
    }

    /// How large the model is in one of the images, as far as the camera tells.
    func size(at index: Int) -> SIMD3<Float> { size * images[index].view.distance / max(images[images.count - 1].view.distance, 0.01) }

    // MARK: The corner

    /// In seconds: how long the sheet stays after a stroke, how long people can do something else before it goes, and how long that takes.
    private static let stay = 0.9, patience = 1.6, fade = 0.25

    private static func cards(_ moments: [TimelapseReel.Moment], _ places: [Int], _ rate: Double) -> [SheetCard?] {
        /// The images in which a new stroke shows.
        var strokes: [(image: Int, sheet: UUID)] = []
        for (image, place) in places.enumerated() {
            let first = image == 0 ? 0 : places[image - 1] + 1
            if first <= place, let sheet = moments[first...place].last(where: { $0.sheet != nil })?.sheet { strokes.append((image, sheet)) }
        }
        var result = [SheetCard?](repeating: nil, count: places.count), index = 0
        let stay = Int(stay * rate), patience = Int(patience * rate), fade = max(Int(fade * rate), 1)
        while index < strokes.count {
            let first = index
            while index + 1 < strokes.count, strokes[index + 1].image - strokes[index].image <= patience { index += 1 }
            let from = strokes[first].image - fade, to = strokes[index].image + stay + fade
            var stroke = first
            for image in max(from, 0)..<min(to, places.count) {
                while stroke < index, strokes[stroke + 1].image <= image { stroke += 1 }
                let opacity = min(Float(image - from + 1), Float(to - image)) / Float(fade)
                result[image] = SheetCard(sheet: strokes[stroke].sheet, opacity: min(opacity, 1))
            }
            index += 1
        }
        return result
    }
}

// MARK: The camera

/// Leads the camera through a timelapse. Steps come much faster than anybody could follow, so every movement is a smooth one.
private nonisolated struct CameraPath {
    let moments: [TimelapseReel.Moment]
    /// The moment that every image shows.
    let places: [Int]
    /// The image from which on only the finished model shows.
    let end: Int
    let rate: Double
    let frame: TimelapseCut.Frame

    /// How far the camera sees ahead, in seconds. It is on its way before the model gets larger.
    private static let calm = 1.0
    /// Somebody at work looks here and there all the time.
    private static let calmForViews = 2.4
    /// How long one turn takes at least where nobody knows a view.
    private static let turn = 15.0
    /// How close and how far away somebody may be, next to the distance from which everything can be seen. From too close, nobody could tell
    /// what is going on.
    private static let nearest: Float = 0.35, farthest: Float = 2.5

    func views(_ camera: TimelapseSettings.Camera) -> [StepView] {
        switch camera {
        case .still: return following(frame.camera.isFitted ? needs(turns: false) : nil)
        case .turntable: return turntable
        case .mine: return mine
        }
    }

    // MARK: Following the model

    private var final: StepView { StepView(target: frame.camera.target, yaw: frame.camera.yaw, pitch: frame.camera.pitch, distance: frame.camera.distance) }

    /// What the model needs in every image: where its middle is, and how far away the camera has to be to see all of it.
    private struct Need {
        var middle: SIMD3<Float>
        var distance: Float
    }

    /// Moments without anything to see take over from the next one that has something.
    private var points: [[SIMD3<Float>]] {
        var result = moments.map(\.points), next: [SIMD3<Float>] = result.last { !$0.isEmpty } ?? [.zero]
        for index in result.indices.reversed() { if result[index].isEmpty { result[index] = next } else { next = result[index] } }
        return result
    }

    /// With `turns`, there is room for all of it no matter from which side the camera looks. `pitch` tells how steep it does.
    private func needs(turns: Bool, pitch: Float? = nil) -> [Need] {
        var camera = frame.camera
        camera.pitch = pitch ?? camera.pitch
        let points = points, radius = Int(Self.calm * rate)
        let right = SIMD3(cos(camera.yaw), 0, -sin(camera.yaw)), back = SIMD3(sin(camera.yaw) * cos(camera.pitch), sin(camera.pitch), cos(camera.yaw) * cos(camera.pitch)), up = cross(back, right)
        let middles = points.map { points -> SIMD3<Float> in
            if turns { return (points.reduce(points[0], simd_min) + points.reduce(points[0], simd_max)) / 2 }
            let seen = points.map { SIMD3(dot($0, right), dot($0, up), dot($0, back)) }, middle = (seen.reduce(seen[0], simd_min) + seen.reduce(seen[0], simd_max)) / 2
            return right * middle.x + up * middle.y + back * middle.z
        }
        let calm = Self.smooth(places.map { SIMD4(middles[$0], 0) }, radius).map { SIMD3($0.x, $0.y, $0.z) }
        // The shorter side shows this much at the middle. The margin is the one that a picture has.
        let short = camera.width / 2 * 0.8, across = short * max(frame.aspect, 1), high = short * max(1 / frame.aspect, 1)
        func distance(_ x: Float, _ y: Float, _ z: Float) -> Float { max(abs(x) / across, abs(y) / high) + (camera.isOrthographic ? 0 : z) }
        let distances = places.indices.map { image -> Float in
            let middle = calm[image], points = points[places[image]]
            var most: Float = 0.01
            if turns {
                // Everything around the axis takes up as much room as a drum.
                var reach: Float = 0, low = Float.infinity, top = -Float.infinity
                for point in points { (reach, low, top) = (max(reach, simd_length(SIMD2(point.x - middle.x, point.z - middle.z))), min(low, point.y - middle.y), max(top, point.y - middle.y)) }
                for step in 0...12 {
                    let angle = Float(step) / 12 * .pi, x = reach * sin(angle), ahead = reach * cos(angle)
                    for height in [low, top] { most = max(most, distance(x, height * cos(camera.pitch) - ahead * sin(camera.pitch), height * sin(camera.pitch) + ahead * cos(camera.pitch))) }
                }
            } else {
                for point in points { most = max(most, distance(dot(point - middle, right), dot(point - middle, up), dot(point - middle, back))) }
            }
            return most
        }
        // The farthest of what comes soon and of what has just been there. So nothing sticks out of the picture on the way.
        let logs = distances.map { SIMD4(log($0), 0, 0, 0) }, widest = logs.indices.map { image in logs[max(image - radius, 0)...min(image + radius, logs.count - 1)].map(\.x).max()! }
        let smooth = Self.smooth(widest.map { SIMD4($0, 0, 0, 0) }, radius)
        return places.indices.map { Need(middle: calm[$0], distance: exp(smooth[$0].x)) }
    }

    /// The picture stays the way people have composed it, only closer to the model as long as that is small. Somebody who has chosen the distance
    /// as well gets exactly that one.
    private func following(_ needs: [Need]?) -> [StepView] {
        let final = final
        guard let needs, let last = needs.last else { return Array(repeating: final, count: places.count) }
        return needs.map { need in
            let share = need.distance / last.distance
            return StepView(target: need.middle + (final.target - last.middle) * share, yaw: final.yaw, pitch: final.pitch, distance: final.distance * share)
        }
    }

    /// Goes around the model once, and ends where it has begun.
    private var turntable: [StepView] {
        let needs = frame.camera.isFitted ? needs(turns: true) : nil, views = following(needs)
        let points = points[points.count - 1], middle = (points.reduce(points[0], simd_min) + points.reduce(points[0], simd_max)) / 2
        return views.indices.map { image in
            var view = views[image]
            let angle = Float(image) / Float(views.count) * 2 * .pi, axis = needs?[image].middle ?? middle
            view.target = axis + (view.target - axis).turned(by: angle)
            view.yaw += angle
            return view
        }
    }

    // MARK: Following people

    /// Steps of older versions do not know from where somebody looked. Until the first one that does, or until the end, the camera goes around the model.
    private var mine: [StepView] {
        let final = final, first = moments.firstIndex { $0.view != nil }, known = first.flatMap { moments[$0].view } ?? final
        let begin = first.flatMap { first in places.firstIndex { $0 >= first } } ?? end, needs = needs(turns: true, pitch: known.pitch), points = points
        // Steps in between without a view are seen from where the one before was.
        var last = known
        let views = moments.map { moment -> StepView in
            if let view = moment.view {
                // The short way around.
                last = StepView(target: view.target, yaw: last.yaw + (view.yaw - last.yaw).remainder(dividingBy: 2 * .pi), pitch: view.pitch, distance: view.distance)
            }
            return last
        }
        let slow = Float(2 * Double.pi / max(Self.turn * rate, Double(begin)))
        var places: [SIMD4<Float>] = [], angles: [SIMD4<Float>] = []
        for (image, place) in self.places.enumerated() {
            let need = needs[image]
            if image < begin {
                // One turn at most, which arrives at the first view.
                places.append(SIMD4(need.middle, log(need.distance)))
                angles.append(SIMD4(known.yaw - slow * Float(begin - image), known.pitch, 0, 0))
            } else {
                let view = views[place], all = points[place]
                let target = simd_clamp(view.target, all.reduce(all[0], simd_min), all.reduce(all[0], simd_max))
                places.append(SIMD4(target, log(min(max(view.distance, need.distance * Self.nearest), need.distance * Self.farthest))))
                angles.append(SIMD4(view.yaw, view.pitch, 0, 0))
            }
        }
        let radius = Int(Self.calmForViews * rate)
        (places, angles) = (Self.smooth(places, radius), Self.smooth(angles, radius))
        // The end is the picture that people have composed. The way there may be half a turn, so it begins a little early.
        let turn = angles[angles.count - 1].x, yaw = turn + (final.yaw - turn).remainder(dividingBy: 2 * .pi)
        let start = max(end - Int(1.5 * rate), 0), way = Float(max(places.count - start - Int(0.5 * rate), 1))
        return places.indices.map { image in
            let share = simd_smoothstep(0, 1, Float(image - start) / way)
            let place = simd_mix(places[image], SIMD4(final.target, log(final.distance)), SIMD4(repeating: share)), angle = simd_mix(angles[image], SIMD4(yaw, final.pitch, 0, 0), SIMD4(repeating: share))
            return StepView(target: SIMD3(place.x, place.y, place.z), yaw: angle.x, pitch: angle.y, distance: exp(place.w))
        }
    }

    // MARK: Calm

    /// Mixes every value with those around it. Past both ends, it goes on the way it is there.
    private static func smooth(_ values: [SIMD4<Float>], _ radius: Int) -> [SIMD4<Float>] {
        guard radius > 0, values.count > 1 else { return values }
        let weights = (-radius...radius).map { exp(-4.5 * pow(Float($0) / Float(radius), 2)) }, total = weights.reduce(0, +)
        return values.indices.map { index in
            var sum = SIMD4<Float>.zero
            for (step, weight) in weights.enumerated() { sum += values[min(max(index + step - radius, 0), values.count - 1)] * weight }
            return sum / total
        }
    }
}
