import Foundation
import Synchronization

nonisolated extension Sheet {
    /// All visible layers merged into one bitmap.
    var composite: PixelImage {
        let visible = layers.filter { $0.isVisible && $0.opacity > 0 }
        if visible.count == 1, visible[0].opacity >= 1 { return visible[0].image }
        return CompositeCache.shared.composite(of: self, layers: visible)
    }
}

/// Keeps the merged layers of the latest sheets and only merges again what has changed.
private nonisolated final class CompositeCache: Sendable {
    static let shared = CompositeCache()

    private struct Source: Equatable {
        var layer: UUID
        var opacity: Float
        var revision: Revision
    }

    private struct Entry {
        var sheet: UUID
        var sources: [Source]
        var image: PixelImage
    }

    private static let limit = 6
    /// The sheet used last comes last.
    private let entries = Mutex<[Entry]>([])

    func composite(of sheet: Sheet, layers: [PixelLayer]) -> PixelImage {
        let sources = layers.map { Source(layer: $0.id, opacity: $0.opacity, revision: $0.image.revision) }
        return entries.withLock { entries in
            var entry = entries.firstIndex { $0.sheet == sheet.id }.map { entries.remove(at: $0) }
                ?? Entry(sheet: sheet.id, sources: [], image: PixelImage(width: sheet.width, height: sheet.height))
            if entry.image.width != sheet.width || entry.image.height != sheet.height {
                entry = Entry(sheet: sheet.id, sources: [], image: PixelImage(width: sheet.width, height: sheet.height))
            }
            if entry.sources != sources {
                let area = Self.changedArea(from: entry.sources, to: sources, layers: layers) ?? sheet.bounds
                entry.image.merge(layers, in: area)
                entry.sources = sources
            }
            if entries.count == Self.limit { entries.removeFirst() }
            entries.append(entry)
            return entry.image
        }
    }

    private static func changedArea(from old: [Source], to new: [Source], layers: [PixelLayer]) -> PixelRect? {
        guard old.count == new.count else { return nil }
        var area = PixelRect(x: 0, y: 0, width: 0, height: 0)
        for index in new.indices {
            guard old[index].layer == new[index].layer, old[index].opacity == new[index].opacity,
                  let changed = layers[index].image.area(changedSince: old[index].revision) else { return nil }
            area = area.union(changed)
        }
        return area
    }
}

private nonisolated extension PixelImage {
    mutating func merge(_ layers: [PixelLayer], in area: PixelRect) {
        let area = area.intersection(bounds), width = width
        edit(in: area) { out in
            for y in area.y..<area.maxY {
                (out.baseAddress! + y * width + area.x).update(repeating: .clear, count: area.width)
            }
            for layer in layers {
                let opacity = layer.opacity
                layer.image.pixels.withUnsafeBufferPointer { source in
                    for y in area.y..<area.maxY {
                        for index in y * width + area.x..<y * width + area.maxX where source[index].a > 0 {
                            out[index] = source[index].over(out[index], opacity: opacity)
                        }
                    }
                }
            }
        }
    }
}
