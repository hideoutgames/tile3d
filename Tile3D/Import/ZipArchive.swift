import Compression
import Foundation

/// Reads ZIP files, which is how most kits of models are shared. Nothing in them is trusted: they come from anywhere.
nonisolated struct ZipArchive {
    /// A file in the archive.
    struct Entry {
        /// The names of the folders that it is in, followed by its own name.
        var path: [String]
        /// How many bytes it has once it is unpacked.
        var size: Int
        fileprivate var packedSize: Int
        fileprivate var method: UInt16
        fileprivate var isLocked: Bool
        fileprivate var checksum: UInt32
        /// Where the archive repeats what it knows about the file, right before the content.
        fileprivate var start: Int
    }

    let entries: [Entry]
    private let data: Data

    init(_ data: Data) throws {
        self.data = data
        var reader = ByteReader(data), entries: [Entry] = []
        let (start, count) = try Self.list(in: data)
        reader.position = start
        for _ in 0..<count { if let entry = try Self.entry(&reader) { entries.append(entry) } }
        self.entries = entries
    }

    // MARK: List of files

    /// What the parts of an archive begin with.
    private enum Mark {
        static let file: UInt32 = 0x0403_4B50, entry: UInt32 = 0x0201_4B50, end: UInt32 = 0x0605_4B50
        static let longEnd: UInt32 = 0x0606_4B50, longPlace: UInt32 = 0x0706_4B50
    }

    /// Where the list of all files begins, and how many there are.
    private static func list(in data: Data) throws -> (start: Int, count: Int) {
        // This is written at the very end, where only a comment may follow.
        let last = data.count - 22
        guard last >= 0 else { throw ImportError.unreadable }
        let end = data.withUnsafeBytes { bytes in
            stride(from: last, through: max(last - 0xFFFF, 0), by: -1).first { place in
                // The mark may be part of the comment. What follows it tells how long the comment is.
                UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: place, as: UInt32.self)) == Mark.end
                    && Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: place + 20, as: UInt16.self))) <= last - place
            }
        }
        guard let end else { throw ImportError.unreadable }
        var reader = ByteReader(data)
        reader.position = end + 10
        let count = try reader.next(UInt16.self)
        reader.position += 4
        let start = try reader.next(UInt32.self)
        guard count == .max || start == .max, end >= 20 else { return (Int(start), Int(count)) }
        // Numbers that are too large for their place are further ahead.
        reader.position = end - 20
        guard try reader.next(UInt32.self) == Mark.longPlace else { return (Int(start), Int(count)) }
        reader.position += 4
        reader.position = try length(reader.next(UInt64.self))
        guard try reader.next(UInt32.self) == Mark.longEnd else { throw ImportError.unreadable }
        reader.position += 28
        let longCount = try length(reader.next(UInt64.self))
        reader.position += 8
        return (try length(reader.next(UInt64.self)), longCount)
    }

    /// Nil for folders, and for everything that systems add for themselves.
    private static func entry(_ reader: inout ByteReader) throws -> Entry? {
        guard try reader.next(UInt32.self) == Mark.entry else { throw ImportError.unreadable }
        let system = try reader.next(UInt16.self) >> 8
        reader.position += 2
        let flags = try reader.next(UInt16.self), method = try reader.next(UInt16.self)
        reader.position += 4
        let checksum = try reader.next(UInt32.self), shortPackedSize = try reader.next(UInt32.self), shortSize = try reader.next(UInt32.self)
        let lengths = (name: Int(try reader.next(UInt16.self)), extra: Int(try reader.next(UInt16.self)), comment: Int(try reader.next(UInt16.self)))
        reader.position += 4
        let kind = try reader.next(UInt32.self) >> 28, shortStart = try reader.next(UInt32.self)
        let name = try reader.bytes(lengths.name), extra = try reader.bytes(lengths.extra)
        _ = try reader.bytes(lengths.comment)
        var long = longNumbers(in: extra)
        /// The number itself, or the next one of those that did not fit.
        func number(_ short: UInt32) throws -> Int { short == .max && !long.isEmpty ? try length(long.removeFirst()) : Int(short) }
        let size = try number(shortSize), packedSize = try number(shortPackedSize), start = try number(shortStart)
        // A link leads to anywhere.
        let isLink = system == 3 && kind == 0xA
        guard !isLink, let path = path(name) else { return nil }
        return Entry(path: path, size: size, packedSize: packedSize, method: method, isLocked: flags & 1 == 1, checksum: checksum, start: start)
    }

    private static func longNumbers(in extra: Data) -> [UInt64] {
        var reader = ByteReader(Data(extra))
        while let id = try? reader.next(UInt16.self), let size = try? reader.next(UInt16.self) {
            if id == 1 { return (0..<Int(size) / 8).compactMap { _ in try? reader.next(UInt64.self) } }
            reader.position += Int(size)
        }
        return []
    }

    private static func length(_ number: UInt64) throws -> Int {
        guard let length = Int(exactly: number), length < 1 << 48 else { throw ImportError.unreadable }
        return length
    }

    private static let oldEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))

    /// The folders and the name of a file. Nil when it is no file, is hidden, or would leave the folder that the archive is unpacked into.
    private static func path(_ bytes: Data) -> [String]? {
        // Not every app says that its names are in Unicode, and some separate folders the way Windows does.
        guard let name = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: oldEncoding), !name.contains("\0") else { return nil }
        let separators: Set<Character> = ["/", "\\"]
        guard let last = name.last, !separators.contains(last) else { return nil }
        let path = name.split(whereSeparator: separators.contains).map(String.init).filter { $0 != "." }
        guard !path.isEmpty, path.allSatisfy({ !$0.hasPrefix(".") && $0 != "__MACOSX" && $0.utf8.count < 256 }) else { return nil }
        return path
    }

    // MARK: Unpacking

    /// Writes one of the files to disk. That happens in pieces, so even a large one needs little memory.
    func unpack(_ entry: Entry, to file: URL) throws {
        guard !entry.isLocked else { throw ImportError.locked }
        var reader = ByteReader(data)
        reader.position = entry.start
        guard try reader.next(UInt32.self) == Mark.file else { throw ImportError.unreadable }
        reader.position += 22
        let name = Int(try reader.next(UInt16.self)), extra = Int(try reader.next(UInt16.self))
        reader.position += name + extra
        var content = ByteReader(try reader.bytes(entry.packedSize))

        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var size = 0, checksum: UInt32 = 0
        func write(_ piece: Data) throws {
            try Task.checkCancellation()
            size += piece.count
            // More than was announced can only be a trap.
            guard size <= entry.size else { throw ImportError.unreadable }
            checksum = piece.withUnsafeBytes { PNG.crc32($0, after: checksum) }
            try output.write(contentsOf: piece)
        }
        switch entry.method {
        case 0: while !content.isAtEnd { try write(content.bytes(upTo: Self.pieceSize)) }
        case 8:
            do {
                let unpacking = try InputFilter(.decompress, using: .zlib) { content.bytes(upTo: $0) }
                while let piece = try unpacking.readData(ofLength: Self.pieceSize), !piece.isEmpty { try write(piece) }
            } catch is FilterError { throw ImportError.unreadable }
        default: throw ImportError.unpackFirst
        }
        guard size == entry.size, checksum == entry.checksum else { throw ImportError.unreadable }
    }

    private static let pieceSize = 1 << 18
}

nonisolated extension ZipArchive {
    static func isArchive(_ url: URL) -> Bool { url.pathExtension.lowercased() == "zip" }

    /// How much one archive may become. No kit comes close to it, but some files are made to fill up a whole disk.
    private struct Room {
        var files = 50_000
        var bytes = 4 << 30
    }

    /// Unpacks what is needed of a ZIP file into a folder that has its name.
    @concurrent static func unpack(_ file: URL, where isNeeded: @Sendable ([String]) -> Bool = ModelImport.isUseful) async throws -> (folder: URL, room: TemporaryFolder) {
        let access = ScopedAccess(file), room = TemporaryFolder()
        defer { withExtendedLifetime(access) {} }
        let folder = room.url.appending(path: file.deletingPathExtension().lastPathComponent, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var limit = Room()
        try unpack(file, into: folder, limit: &limit, opensArchives: true, where: isNeeded)
        return (folder, room)
    }

    private static func unpack(_ file: URL, into folder: URL, limit: inout Room, opensArchives: Bool, where isNeeded: ([String]) -> Bool) throws {
        guard let data = ImportFiles.read(file) else { throw ImportError.unreadable }
        let archive = try ZipArchive(data)
        for entry in archive.entries {
            let target = entry.path.reduce(folder) { $0.appending(path: $1, directoryHint: .notDirectory) }, isArchive = isArchive(target)
            guard isArchive ? opensArchives : isNeeded(entry.path) else { continue }
            limit.files -= 1
            limit.bytes -= entry.size
            guard limit.files >= 0, limit.bytes >= 0 else { throw ImportError.unpackFirst }
            try archive.unpack(entry, to: target)
            // Some sites put the archive that somebody has uploaded into another one.
            if isArchive {
                try? unpack(target, into: target.deletingPathExtension(), limit: &limit, opensArchives: false, where: isNeeded)
                try? FileManager.default.removeItem(at: target)
                try Task.checkCancellation()
            }
        }
    }
}
