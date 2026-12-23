import Foundation

/// Reads and writes PNG files without touching any color value.
///
/// The system decoder multiplies colors with their alpha, which loses detail in translucent pixels.
nonisolated enum PNG {
    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    // MARK: Writing

    /// A note is a text for whoever looks for it. All other apps skip it.
    static func encode(_ image: PixelImage, note: String? = nil) -> Data {
        let rowLength = image.width * 4
        var raw = [UInt8](repeating: 0, count: (rowLength + 1) * image.height)
        image.pixels.withUnsafeBytes { source in
            raw.withUnsafeMutableBytes { target in
                for y in 0..<image.height {
                    // Every row starts with a zero, which means that it is stored without a filter.
                    let start = y * (rowLength + 1) + 1
                    target.baseAddress!.advanced(by: start).copyMemory(from: source.baseAddress! + y * rowLength, byteCount: rowLength)
                }
            }
        }
        var data = Data(signature)
        append("IHDR", bigEndian(UInt32(image.width)) + bigEndian(UInt32(image.height)) + [8, 6, 0, 0, 0], to: &data)
        append("sRGB", [0], to: &data)
        if let note { append("tEXt", noteStart + Array(note.utf8), to: &data) }
        let deflated = (try? (Data(raw) as NSData).compressed(using: .zlib)) as Data? ?? Data()
        append("IDAT", [0x78, 0x9C] + [UInt8](deflated) + bigEndian(adler32(raw)), to: &data)
        append("IEND", [], to: &data)
        return data
    }

    private static func append(_ type: String, _ content: [UInt8], to data: inout Data) {
        let body = Array(type.utf8) + content
        data.append(contentsOf: bigEndian(UInt32(content.count)))
        data.append(contentsOf: body)
        data.append(contentsOf: bigEndian(crc32(body)))
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        bytes.withUnsafeBufferPointer { buffer in
            var index = 0
            while index < buffer.count {
                // The sums stay below 32 bits for this many bytes.
                let end = min(index + 5552, buffer.count)
                while index < end {
                    a &+= UInt32(buffer[index])
                    b &+= a
                    index += 1
                }
                a %= 65521
                b %= 65521
            }
        }
        return b << 16 | a
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        (0..<8).reduce(UInt32(value)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }

    /// The checksum that ZIP files use as well. It can go on where an earlier piece of the same data has ended.
    static func crc32(_ bytes: some Sequence<UInt8>, after start: UInt32 = 0) -> UInt32 {
        let table = crcTable
        return ~bytes.reduce(~start) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    // MARK: Notes

    private static let noteStart = Array("Tile3D".utf8) + [0]

    /// The note that this app has left in a file.
    static func note(in data: Data) -> String? {
        let bytes = data.startIndex == 0 ? data : Data(data)
        func number(_ at: Int) -> Int { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        guard bytes.count > 33, Array(bytes[0..<8]) == signature else { return nil }
        var position = 8
        while position + 12 <= bytes.count {
            let length = number(position), start = position + 8, type = String(decoding: bytes[position + 4..<start], as: UTF8.self)
            guard type != "IDAT", start + length + 4 <= bytes.count else { return nil }
            if type == "tEXt", Array(bytes[start..<start + min(length, noteStart.count)]) == noteStart {
                return String(decoding: bytes[start + noteStart.count..<start + length], as: UTF8.self)
            }
            position = start + length + 4
        }
        return nil
    }

    // MARK: Reading

    /// Decodes 8 bit RGB and RGBA files. Returns nil for every other kind, which the system decoder can handle.
    static func decode(_ data: Data) -> PixelImage? {
        let bytes = [UInt8](data)
        guard bytes.count > 33, Array(bytes[0..<8]) == signature else { return nil }
        func number(_ at: Int) -> Int { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        var position = 8, width = 0, height = 0, channels = 0
        var compressed = Data()
        while position + 12 <= bytes.count {
            let length = number(position), start = position + 8
            guard length >= 0, start + length + 4 <= bytes.count else { return nil }
            switch String(decoding: bytes[position + 4..<position + 8], as: UTF8.self) {
            case "IHDR":
                guard length == 13, bytes[start + 8] == 8, bytes[start + 12] == 0 else { return nil }
                (width, height) = (number(start), number(start + 4))
                switch bytes[start + 9] {
                case 6: channels = 4
                case 2: channels = 3
                default: return nil
                }
            // Other color spaces and keyed transparency need a conversion.
            case "iCCP", "tRNS": return nil
            case "IDAT": compressed.append(contentsOf: bytes[start..<start + length])
            case "IEND": position = bytes.count
            default: break
            }
            position += length + 12
        }
        guard width > 0, height > 0, width <= 16384, height <= 16384, compressed.count > 6 else { return nil }
        let stream = compressed.subdata(in: 2..<compressed.count - 4)
        guard let inflated = (try? (stream as NSData).decompressed(using: .zlib)) as Data? else { return nil }
        var raw = [UInt8](inflated)
        let rowLength = width * channels
        guard raw.count >= (rowLength + 1) * height else { return nil }

        var pixels = [RGBA](repeating: .clear, count: width * height)
        for y in 0..<height {
            let filter = raw[y * (rowLength + 1)], row = y * (rowLength + 1) + 1, above = row - rowLength - 1
            guard filter <= 4 else { return nil }
            if filter != 0 {
                for x in 0..<rowLength {
                    let left = x >= channels ? Int(raw[row + x - channels]) : 0
                    let up = y > 0 ? Int(raw[above + x]) : 0
                    let corner = x >= channels && y > 0 ? Int(raw[above + x - channels]) : 0
                    let guess = switch filter {
                    case 1: left
                    case 2: up
                    case 3: (left + up) / 2
                    default: paeth(left, up, corner)
                    }
                    raw[row + x] = raw[row + x] &+ UInt8(truncatingIfNeeded: guess)
                }
            }
            for x in 0..<width {
                let at = row + x * channels
                pixels[y * width + x] = RGBA(r: raw[at], g: raw[at + 1], b: raw[at + 2], a: channels == 4 ? raw[at + 3] : 255)
            }
        }
        return PixelImage(width: width, height: height, pixels: pixels)
    }

    private static func paeth(_ a: Int, _ b: Int, _ c: Int) -> Int {
        let p = a + b - c
        let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
        return pa <= pb && pa <= pc ? a : pb <= pc ? b : c
    }
}
