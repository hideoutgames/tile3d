import Foundation

/// Tells whether a picture is complete. While a file is still being written, the system shows the missing part as empty and says nothing about it.
nonisolated extension Data {
    var isWholePicture: Bool {
        withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            func number(_ place: Int, _ size: Int) -> Int { (place..<place + size).reduce(0) { $0 << 8 | Int(bytes[$1]) } }
            func has(_ text: String, at place: Int) -> Bool { bytes.count >= place + text.utf8.count && zip(text.utf8, bytes[place...]).allSatisfy { $0 == $1 } }

            if has("PNG", at: 1) {
                // Its parts say how long they are, and the last one has a name of its own.
                var place = 8
                while place + 12 <= bytes.count {
                    let isLast = has("IEND", at: place + 4)
                    place += 12 + number(place, 4)
                    if isLast { return place <= bytes.count }
                }
                return false
            }
            if bytes.count > 2, number(0, 2) == 0xFFD8 { return hasEndOfJPEG(bytes) }
            if has("ftyp", at: 4) {
                // The same goes for the parts of HEIC, without a last one. A length of 0 means the rest of the file.
                var place = 0
                while place + 16 <= bytes.count {
                    let length = number(place, 4) == 1 ? number(place + 8, 8) : number(place, 4)
                    if length < 8 { return length == 0 }
                    place += length
                }
                return place == bytes.count
            }
            return !bytes.isEmpty
        }
    }

    private func hasEndOfJPEG(_ bytes: UnsafeRawBufferPointer) -> Bool {
        var place = 2
        while place + 2 <= bytes.count, bytes[place] == 0xFF {
            let mark = bytes[place + 1]
            switch mark {
            case 0xD9: return true
            case 0xFF: place += 1
            case 0x01, 0xD0...0xD7: place += 2
            default:
                guard place + 4 <= bytes.count else { return false }
                place += 2 + Int(bytes[place + 2]) << 8 + Int(bytes[place + 3])
                guard mark == 0xDA else { continue }
                // After this mark, pixels go on until the next one. Two values stand for no mark there.
                while place + 1 < bytes.count, bytes[place] != 0xFF || bytes[place + 1] == 0 || (0xD0...0xD7).contains(bytes[place + 1]) { place += 1 }
            }
        }
        return false
    }
}
