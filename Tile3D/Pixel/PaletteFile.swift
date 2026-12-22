import Foundation

/// Reads the color lists that other apps write.
nonisolated enum PaletteFile {
    static let limit = 256
    static let extensions = ["hex", "gpl", "pal", "ase", "txt"]

    /// Finds out by the content which kind of file it is. Pictures give their colors in the order in which they appear.
    static func colors(in data: Data) -> [RGBA]? {
        let found = adobe(data) ?? riff(data) ?? text(data) ?? picture(data)
        guard let found, !found.isEmpty else { return nil }
        return Array(Palette.unique(found).prefix(limit))
    }

    // MARK: Text

    private static func text(_ data: Data) -> [RGBA]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.first == "JASC-PAL" { return lines.dropFirst(3).compactMap(numbers) }
        if lines.first?.hasPrefix("GIMP Palette") == true {
            return lines.dropFirst().filter { !$0.hasPrefix("#") && !$0.contains(":") }.compactMap(numbers)
        }
        return lines.compactMap { line in
            line.hasPrefix(";") ? nil : line.split { " ,;\t".contains($0) }.first.flatMap { RGBA(paletteHex: String($0)) }
        }
    }

    /// Three numbers from 0 to 255 at the start of a line.
    private static func numbers(_ line: String) -> RGBA? {
        let parts = line.split { $0 == " " || $0 == "\t" }.prefix(3).compactMap { UInt8($0) }
        return parts.count == 3 ? RGBA(r: parts[0], g: parts[1], b: parts[2], a: 255) : nil
    }

    // MARK: Binary

    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        init(_ data: Data) { bytes = [UInt8](data) }

        mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, position + count <= bytes.count else { return nil }
            defer { position += count }
            return bytes[position..<position + count]
        }

        mutating func number(_ count: Int) -> Int? { take(count)?.reduce(0) { $0 << 8 | Int($1) } }
        mutating func float() -> Float? { number(4).map { Float(bitPattern: UInt32($0)) } }
        mutating func tag() -> String? { take(4).map { String(decoding: $0, as: UTF8.self) } }
    }

    /// Adobe Swatch Exchange: blocks with a name, a color model and its values.
    private static func adobe(_ data: Data) -> [RGBA]? {
        var reader = Reader(data)
        guard reader.tag() == "ASEF", reader.number(4) != nil, let blocks = reader.number(4) else { return nil }
        var colors: [RGBA] = []
        for _ in 0..<min(blocks, 65536) {
            guard let kind = reader.number(2), let length = reader.number(4) else { break }
            let end = reader.position + length
            if kind == 1, let nameLength = reader.number(2), reader.take(nameLength * 2) != nil, let model = reader.tag() {
                func byte(_ value: Float) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
                switch model {
                case "RGB ":
                    if let r = reader.float(), let g = reader.float(), let b = reader.float() {
                        colors.append(RGBA(r: byte(r), g: byte(g), b: byte(b), a: 255))
                    }
                case "Gray":
                    if let value = reader.float() { colors.append(RGBA(r: byte(value), g: byte(value), b: byte(value), a: 255)) }
                case "CMYK":
                    if let c = reader.float(), let m = reader.float(), let y = reader.float(), let k = reader.float() {
                        colors.append(RGBA(r: byte((1 - c) * (1 - k)), g: byte((1 - m) * (1 - k)), b: byte((1 - y) * (1 - k)), a: 255))
                    }
                default: break
                }
            }
            guard end <= reader.bytes.count else { break }
            reader.position = end
        }
        return colors
    }

    /// The Windows kind of .pal file: a RIFF container with four bytes per color.
    private static func riff(_ data: Data) -> [RGBA]? {
        var reader = Reader(data)
        guard reader.tag() == "RIFF", reader.take(4) != nil, reader.tag() == "PAL ", reader.tag() == "data",
              reader.take(6) != nil, let low = reader.number(1), let high = reader.number(1) else { return nil }
        return (0..<(high << 8 | low)).compactMap { _ in
            reader.take(4).map { RGBA(r: $0[$0.startIndex], g: $0[$0.startIndex + 1], b: $0[$0.startIndex + 2], a: 255) }
        }
    }

    // MARK: Pictures

    private static func picture(_ data: Data) -> [RGBA]? {
        guard let image = PixelImage(data: data) else { return nil }
        var colors: [RGBA] = [], seen: Set<RGBA> = []
        for pixel in image.pixels where pixel.a == 255 && seen.insert(pixel).inserted {
            colors.append(pixel)
            // A photo has far too many colors for this, so its most common ones have to do.
            if colors.count > limit { return image.dominantColors(limit: 32) }
        }
        return colors
    }
}

private nonisolated extension RGBA {
    /// Six digits, or eight with the opacity in front as some paint apps write them.
    init?(paletteHex text: String) {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit) else { return nil }
        self.init(hex: digits.count == 8 ? String(digits.suffix(6)) : digits)
    }
}
