/// Divides things that hang together into two sides, so that as little as possible has to be cut.
///
/// This is the maximum flow through a network, found with the method of Dinic: whatever limits the flow is the narrowest place.
nonisolated struct NarrowestCut {
    private struct Way {
        var to: Int
        /// The same way in the other direction.
        var back: Int
        var room: Float
    }

    private var ways: [Way]
    /// Where the ways of each thing begin.
    private var first: [Int]
    /// How much each thing belongs to the first side, or to the second one when below zero.
    private var pull: [Float]
    /// How many steps each thing is away from something that still has something to give, or -1.
    private var steps: [Int]
    /// The way that each thing tries next.
    private var next: [Int]
    /// Rounding would let tiny amounts flow forever.
    private let least: Float

    init(pull: [Float], links: [(a: Int, b: Int, strength: Float)]) {
        self.pull = pull
        steps = [Int](repeating: -1, count: pull.count)
        first = [Int](repeating: 0, count: pull.count + 1)
        for link in links {
            first[link.a + 1] += 1
            first[link.b + 1] += 1
        }
        for index in pull.indices { first[index + 1] += first[index] }
        next = first
        ways = [Way](repeating: Way(to: 0, back: 0, room: 0), count: links.count * 2)
        least = max((links.map(\.strength).max() ?? 0) * 1e-5, 1e-9)
        for link in links {
            let a = next[link.a], b = next[link.b]
            ways[a] = Way(to: link.b, back: b, room: link.strength)
            ways[b] = Way(to: link.a, back: a, room: link.strength)
            next[link.a] += 1
            next[link.b] += 1
        }
    }

    /// Whether each thing ends up on the first side.
    mutating func solve() -> [Bool] {
        while findWays() {
            next = first
            for source in pull.indices where steps[source] == 0 { drain(source) }
        }
        return steps.map { $0 >= 0 }
    }

    /// Counts the steps to everything that can still be reached. Tells whether something there takes what flows in.
    private mutating func findWays() -> Bool {
        var queue: [Int] = [], start = 0, isFound = false
        queue.reserveCapacity(pull.count)
        for index in pull.indices {
            steps[index] = pull[index] > least ? 0 : -1
            if steps[index] == 0 { queue.append(index) }
        }
        while start < queue.count {
            let here = queue[start]
            start += 1
            if pull[here] < -least { isFound = true }
            for number in first[here]..<first[here + 1] where ways[number].room > least && steps[ways[number].to] < 0 {
                steps[ways[number].to] = steps[here] + 1
                queue.append(ways[number].to)
            }
        }
        return isFound
    }

    /// Lets as much as possible flow away from one thing, always one step further at a time.
    private mutating func drain(_ source: Int) {
        var path: [Int] = [], here = source
        while pull[source] > least {
            if pull[here] < -least {
                let amount = path.reduce(min(pull[source], -pull[here])) { min($0, ways[$1].room) }
                pull[source] -= amount
                pull[here] += amount
                for number in path {
                    ways[number].room -= amount
                    ways[ways[number].back].room += amount
                }
                path.removeAll(keepingCapacity: true)
                here = source
            } else if let number = (next[here]..<first[here + 1]).first(where: { ways[$0].room > least && steps[ways[$0].to] == steps[here] + 1 }) {
                next[here] = number
                path.append(number)
                here = ways[number].to
            } else {
                // Nothing leads on from here, so the step before has to try another way.
                steps[here] = -1
                guard let last = path.popLast() else { return }
                here = ways[ways[last].back].to
                next[here] += 1
            }
        }
    }
}
