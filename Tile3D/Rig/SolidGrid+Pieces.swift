import simd

nonisolated extension SolidGrid {
    /// Fills one piece after the other with cells, and joins those that belong to the same block.
    struct PieceBuilder {
        let lines: [[Float]]
        let middles: [[Float]]
        let count: SIMD3<Int>
        let strides: [Int]
        var cells: [Cell] = []
        var links: [Link] = []
        /// Cells of the same block lead to the same one.
        private var parents: [Int32] = []
        /// What is known about every place while a piece is being filled.
        private var slots: [Int32]
        private var votes: [UInt8]
        private var walls: [UInt8]
        /// The number of places that are filled, however many pieces fill them.
        private var filled = 0
        private var isFilled: [Bool]
        private let crease: Float
        private let isLinked: Bool

        init(lines: [[Float]], count: SIMD3<Int>, isLinked: Bool) {
            (self.lines, self.count, self.isLinked) = (lines, count, isLinked)
            crease = lines.map { $0[$0.count - 1] - $0[0] }.max()! * SolidGrid.flat
            middles = lines.map { lines in zip(lines, lines.dropFirst()).map { ($0 + $1) / 2 } }
            strides = [1, count.x, count.x * count.y]
            let size = count.x * count.y * count.z
            slots = [Int32](repeating: -1, count: size)
            votes = [UInt8](repeating: 0, count: size)
            walls = [UInt8](repeating: 0, count: size)
            isFilled = [Bool](repeating: false, count: size)
        }

        /// The number of cells. Those in the same place count more, because each one is compared with the others.
        var effort: Int { cells.count * max(cells.count / max(filled, 1), 1) }

        mutating func root(_ cell: Int32) -> Int32 {
            var cell = cell
            while parents[Int(cell)] != cell {
                parents[Int(cell)] = parents[Int(parents[Int(cell)])]
                cell = parents[Int(cell)]
            }
            return cell
        }

        private mutating func join(_ a: Int32, _ b: Int32) {
            let a = root(a), b = root(b)
            if a != b { parents[Int(max(a, b))] = min(a, b) }
        }

        private mutating func fill(_ place: Int, _ piece: Int32) -> Int32 {
            if slots[place] >= 0 { return slots[place] }
            let index = SIMD3(place % count.x, place / count.x % count.y, place / (count.x * count.y))
            let low = SIMD3(lines[0][index.x], lines[1][index.y], lines[2][index.z]), high = SIMD3(lines[0][index.x + 1], lines[1][index.y + 1], lines[2][index.z + 1])
            let size = high - low
            slots[place] = Int32(cells.count)
            if !isFilled[place] { (isFilled[place], filled) = (true, filled + 1) }
            parents.append(Int32(cells.count))
            cells.append(Cell(place: Int32(place), piece: piece, block: -1, center: (low + high) / 2, volume: size.x * size.y * size.z))
            return slots[place]
        }

        mutating func add(_ faces: [Int], of mesh: Mesh, _ places: [SIMD3<Float>], number: Int32, blocks: inout [Int32]) {
            let start = cells.count
            var touched: [Int] = []
            fillInside(faces, mesh, places, number, &touched)
            for face in faces { blocks[face] = fillBehind(mesh.faces[face], places, number, &touched) }
            joinInside(from: start)
            for index in start..<cells.count {
                let place = Int(cells[index].place)
                for axis in 0..<3 {
                    let next = place + strides[axis]
                    guard next < slots.count, slots[next] >= 0 else { continue }
                    let isOne = walls[place] & 1 << axis == 0
                    if isOne { cells[index].ties |= 1 << axis }
                    guard isLinked else { continue }
                    links.append(Link(a: Int32(index), b: slots[next], area: isOne ? side(place, axis) + flat(place, next, axis) * crease : side(place, axis) * SolidGrid.touch))
                }
            }
            for index in start..<cells.count { touched.append(Int(cells[index].place)) }
            for place in touched { (slots[place], votes[place], walls[place]) = (-1, 0, 0) }
        }

        private func side(_ place: Int, _ axis: Int) -> Float {
            let index = [place % count.x, place / count.x % count.y, place / (count.x * count.y)]
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            return (lines[u][index[u] + 1] - lines[u][index[u]]) * (lines[v][index[v] + 1] - lines[v][index[v]])
        }

        /// How long the line between two cells is on the surface, where that goes on straight ahead. People see the end of a part where it turns.
        private func flat(_ place: Int, _ next: Int, _ axis: Int) -> Float {
            let index = [place % count.x, place / count.x % count.y, place / (count.x * count.y)]
            var length: Float = 0
            for side in 0..<3 where side != axis {
                let other = 3 - axis - side
                for way in [strides[side], -strides[side]] {
                    func isOpen(_ place: Int) -> Bool { !slots.indices.contains(place + way) || slots[place + way] < 0 }
                    if isOpen(place), isOpen(next) { length += lines[other][index[other] + 1] - lines[other][index[other]] }
                }
            }
            return length
        }

        /// The cells whose middle lies between two values.
        private func range(_ axis: Int, _ low: Float, _ high: Float) -> Range<Int> {
            func first(_ value: Float) -> Int {
                var range = 0..<middles[axis].count
                while !range.isEmpty {
                    let middle = (range.lowerBound + range.upperBound) / 2
                    range = middles[axis][middle] >= value ? range.lowerBound..<middle : middle + 1..<range.upperBound
                }
                return range.lowerBound
            }
            let start = first(low)
            return start..<max(first(high), start)
        }

        private struct Crossing {
            var column: Int32
            var height: Float
        }

        /// Looks through the piece along every axis. What two of them find inside is solid, so holes on one side do no harm.
        private mutating func fillInside(_ faces: [Int], _ mesh: Mesh, _ places: [SIMD3<Float>], _ piece: Int32, _ touched: inout [Int]) {
            for axis in 0..<3 {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                var crossings: [Crossing] = []
                for index in faces {
                    let face = mesh.faces[index], a = places[face[0]], b = places[face[1]], c = places[face[2]], d = face.count == 4 ? places[face[3]] : c
                    let normal = cross(c - a, d - b)
                    guard abs(normal[axis]) > 1e-3 * simd_length(normal), abs(normal[axis]) > 1e-12 else { continue }
                    let low = simd_min(simd_min(a, b), simd_min(c, d)), high = simd_max(simd_max(a, b), simd_max(c, d)), center = (a + b + c + d) / 4
                    let us = range(u, low[u], high[u]), vs = range(v, low[v], high[v])
                    guard !us.isEmpty, !vs.isEmpty else { continue }
                    let corners = face.count == 4 ? [a, b, c, d] : [a, b, c], isRectangle = Self.isRectangle(corners, u, v)
                    for row in vs {
                        for column in us {
                            let x = middles[u][column], y = middles[v][row]
                            if !isRectangle, !Self.contains(corners, u, v, x, y) { continue }
                            let height = center[axis] - (normal[u] * (x - center[u]) + normal[v] * (y - center[v])) / normal[axis]
                            crossings.append(Crossing(column: Int32(row * count[u] + column), height: height))
                        }
                    }
                }
                crossings.sort { ($0.column, $0.height) < ($1.column, $1.height) }
                var index = 0
                while index < crossings.count {
                    var end = index
                    while end < crossings.count, crossings[end].column == crossings[index].column { end += 1 }
                    if (end - index).isMultiple(of: 2) {
                        let column = Int(crossings[index].column), base = column % count[u] * strides[u] + column / count[u] * strides[v]
                        for pair in stride(from: index, to: end, by: 2) {
                            for step in range(axis, crossings[pair].height, crossings[pair + 1].height) {
                                let place = base + step * strides[axis]
                                votes[place] += 1
                                if votes[place] == 1 { touched.append(place) }
                                if votes[place] == 2 { _ = fill(place, piece) }
                            }
                        }
                    }
                    index = end
                }
            }
        }

        /// Whether the sides of a tile run along two axes.
        private static func isRectangle(_ corners: [SIMD3<Float>], _ u: Int, _ v: Int) -> Bool {
            guard corners.count == 4 else { return false }
            let low = corners.reduce(corners[0], simd_min), high = corners.reduce(corners[0], simd_max)
            return corners.allSatisfy { ($0[u] - low[u] < 1e-4 || high[u] - $0[u] < 1e-4) && ($0[v] - low[v] < 1e-4 || high[v] - $0[v] < 1e-4) }
        }

        private static func contains(_ corners: [SIMD3<Float>], _ u: Int, _ v: Int, _ x: Float, _ y: Float) -> Bool {
            var isInside = false, last = corners[corners.count - 1]
            for corner in corners {
                if (corner[v] > y) != (last[v] > y), x < (last[u] - corner[u]) * (y - corner[v]) / (last[v] - corner[v]) + corner[u] { isInside.toggle() }
                last = corner
            }
            return isInside
        }

        /// Makes one block of everything right behind a tile. Returns one of its cells.
        private mutating func fillBehind(_ face: Face, _ places: [SIMD3<Float>], _ piece: Int32, _ touched: inout [Int]) -> Int32 {
            let a = places[face[0]], b = places[face[1]], c = places[face[2]], d = face.count == 4 ? places[face[3]] : c
            let normal = cross(c - a, d - b).normalizedOrZero, inward = normal * -1e-3
            var block: Int32 = -1
            func cell(at point: SIMD3<Float>) -> Int? {
                guard let x = SolidGrid.index(point.x, lines[0]), let y = SolidGrid.index(point.y, lines[1]), let z = SolidGrid.index(point.z, lines[2]) else { return nil }
                return (z * count.y + y) * count.x + x
            }
            func take(_ point: SIMD3<Float>) {
                guard let place = cell(at: point + inward) else { return }
                let cell = fill(place, piece)
                if block < 0 { block = cell } else { join(block, cell) }
            }
            if let axis = (0..<3).first(where: { abs(normal[$0]) > 0.9999 }), face.count == 4, Self.isRectangle([a, b, c, d], (axis + 1) % 3, (axis + 2) % 3) {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                let low = simd_min(simd_min(a, b), simd_min(c, d)), high = simd_max(simd_max(a, b), simd_max(c, d)), center = (a + b + c + d) / 4
                let us = range(u, low[u], high[u]), vs = range(v, low[v], high[v])
                let line = SolidGrid.index(center[axis] + 5e-4, lines[axis]).flatMap { abs(lines[axis][$0] - center[axis]) < 1e-3 ? $0 : nil }
                for row in vs {
                    for column in us {
                        var point = center
                        (point[u], point[v]) = (middles[u][column], middles[v][row])
                        take(point)
                        guard let line, line > 0 else { continue }
                        let place = column * strides[u] + row * strides[v] + (line - 1) * strides[axis]
                        if walls[place] == 0 { touched.append(place) }
                        walls[place] |= 1 << axis
                    }
                }
            } else {
                let fine = zip(lines[0], lines[0].dropFirst()).map { $1 - $0 }.min() ?? 1
                let columns = min(max(Int((max(simd_distance(a, b), simd_distance(d, c)) / fine).rounded(.up)), 1), 64), rows = min(max(Int((max(simd_distance(a, d), simd_distance(b, c)) / fine).rounded(.up)), 1), 64)
                for row in 0..<rows {
                    let t = (Float(row) + 0.5) / Float(rows), left = a + (d - a) * t, right = b + (c - b) * t
                    for column in 0..<columns { take(left + (right - left) * ((Float(column) + 0.5) / Float(columns))) }
                }
            }
            if block < 0 { take((a + b + c + d) / 4) }
            return block
        }

        /// What lies between two sides of the same block belongs to it.
        private mutating func joinInside(from start: Int) {
            for axis in 0..<3 {
                let step = strides[axis]
                for index in start..<cells.count {
                    let place = Int(cells[index].place), before = place - step
                    if before >= 0, slots[before] >= 0, walls[before] & 1 << axis == 0 { continue }
                    var end = place
                    while end + step < slots.count, slots[end + step] >= 0, walls[end] & 1 << axis == 0 { end += step }
                    guard end > place + step, root(slots[place]) == root(slots[end]) else { continue }
                    for inner in stride(from: place + step, to: end, by: step) { join(slots[place], slots[inner]) }
                }
            }
        }
    }
}
