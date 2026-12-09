/// Minimal read-only zip reader (PKWARE APPNOTE): central directory, stored and deflated entries, CRC check.
/// No ZIP64, encryption or multi-disk support: Guitar Pro files never use them.
struct ZipArchive {
    enum Failure: Error, Equatable {
        case notAZip
        case truncated
        case unsupported(String)
        case checksumMismatch(String)
    }

    struct Entry: Equatable {
        let path: String
        let method: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let bytes: [UInt8]
    let entries: [Entry]

    init(bytes: [UInt8]) throws {
        self.bytes = bytes
        self.entries = try ZipArchive.readCentralDirectory(bytes)
    }

    static func looksLikeZip(_ bytes: [UInt8]) -> Bool {
        bytes.count >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04
    }

    func entry(named path: String) -> Entry? {
        entries.first { $0.path == path }
    }

    func extract(_ entry: Entry, maxSize: Int = 64 << 20) throws -> [UInt8] {
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, bytes.u32(at: header) == 0x0403_4B50 else { throw Failure.truncated }
        let dataStart = header + 30 + Int(bytes.u16(at: header + 26)) + Int(bytes.u16(at: header + 28))
        guard dataStart + entry.compressedSize <= bytes.count else { throw Failure.truncated }
        guard entry.uncompressedSize <= maxSize else { throw Failure.unsupported("entry too large") }
        let raw = Array(bytes[dataStart..<dataStart + entry.compressedSize])

        let data: [UInt8]
        switch entry.method {
        case 0:
            data = raw
        case 8:
            data = try Inflate.decompress(raw, expectedSize: entry.uncompressedSize, maxOutputSize: maxSize)
        default:
            throw Failure.unsupported("compression method \(entry.method)")
        }
        guard data.count == entry.uncompressedSize, CRC32.checksum(data) == entry.crc32 else {
            throw Failure.checksumMismatch(entry.path)
        }
        return data
    }

    // MARK: - Central directory

    private static func readCentralDirectory(_ bytes: [UInt8]) throws -> [Entry] {
        guard bytes.count >= 22 else { throw Failure.notAZip }
        // End of central directory record: last occurrence, within the max comment length from the end.
        let lowest = max(0, bytes.count - 22 - 0xFFFF)
        var eocd: Int?
        var i = bytes.count - 22
        while i >= lowest {
            if bytes.u32(at: i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard let end = eocd else { throw Failure.notAZip }

        let count = Int(bytes.u16(at: end + 10))
        let directoryOffset = Int(bytes.u32(at: end + 16))
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw Failure.unsupported("ZIP64") }

        var entries: [Entry] = []
        var offset = directoryOffset
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, bytes.u32(at: offset) == 0x0201_4B50 else { throw Failure.truncated }
            let flags = bytes.u16(at: offset + 8)
            guard flags & 0x1 == 0 else { throw Failure.unsupported("encryption") }
            let nameLength = Int(bytes.u16(at: offset + 28))
            let extraLength = Int(bytes.u16(at: offset + 30))
            let commentLength = Int(bytes.u16(at: offset + 32))
            guard offset + 46 + nameLength <= bytes.count else { throw Failure.truncated }
            let name = String(decoding: bytes[offset + 46..<offset + 46 + nameLength], as: UTF8.self)
            entries.append(Entry(
                path: name,
                method: bytes.u16(at: offset + 10),
                crc32: bytes.u32(at: offset + 16),
                compressedSize: Int(bytes.u32(at: offset + 20)),
                uncompressedSize: Int(bytes.u32(at: offset + 24)),
                localHeaderOffset: Int(bytes.u32(at: offset + 42))
            ))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum<C: Collection>(_ data: C) -> UInt32 where C.Element == UInt8 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Array where Element == UInt8 {
    func u16(at i: Int) -> UInt16 {
        guard i + 2 <= count else { return 0 }
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func u32(at i: Int) -> UInt32 {
        guard i + 4 <= count else { return 0 }
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
