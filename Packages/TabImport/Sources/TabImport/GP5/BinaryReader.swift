import Foundation
/// Little-endian reader for Guitar Pro 3-5 binary files. Every read is bounds-checked.
struct BinaryReader {
    private let bytes: [UInt8]
    private(set) var position = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool { position >= bytes.count }

    private mutating func take(_ n: Int) throws(TabImportError) -> ArraySlice<UInt8> {
        guard n >= 0, position + n <= bytes.count else {
            throw .invalidContent("unexpected end of file at byte \(position)")
        }
        defer { position += n }
        return bytes[position..<position + n]
    }

    mutating func skip(_ n: Int) throws(TabImportError) {
        _ = try take(n)
    }

    mutating func u8() throws(TabImportError) -> Int { Int(try take(1).first!) }

    mutating func i8() throws(TabImportError) -> Int { Int(Int8(bitPattern: try take(1).first!)) }

    mutating func bool() throws(TabImportError) -> Bool { try u8() != 0 }

    mutating func i16() throws(TabImportError) -> Int {
        let b = try take(2)
        return Int(Int16(bitPattern: UInt16(b[b.startIndex]) | UInt16(b[b.startIndex + 1]) << 8))
    }

    mutating func i32() throws(TabImportError) -> Int {
        let b = try take(4)
        let s = b.startIndex
        let raw = UInt32(b[s]) | UInt32(b[s + 1]) << 8 | UInt32(b[s + 2]) << 16 | UInt32(b[s + 3]) << 24
        return Int(Int32(bitPattern: raw))
    }

    /// One length byte, then a fixed field of `size` bytes holding the string.
    mutating func byteSizeString(_ size: Int) throws(TabImportError) -> String {
        let length = try u8()
        let field = try take(size)
        return Self.decode(field.prefix(min(length, size)))
    }

    /// Int32 count, then that many bytes.
    mutating func intSizeString() throws(TabImportError) -> String {
        let length = try i32()
        guard length >= 0 else { throw .invalidContent("negative string length at byte \(position)") }
        return Self.decode(try take(length))
    }

    /// Int32 field size (length byte + text), then length byte, then the field.
    mutating func intByteSizeString() throws(TabImportError) -> String {
        let fieldSize = try i32()
        guard fieldSize >= 1, fieldSize <= 256 else { throw .invalidContent("bad string size \(fieldSize) at byte \(position)") }
        return try byteSizeString(fieldSize - 1)
    }

    /// GP files use the Windows code page; decode as Windows-1252 when the bytes are not valid UTF-8.
    private static func decode(_ bytes: ArraySlice<UInt8>) -> String {
        if let utf8 = String(bytes: bytes, encoding: .utf8) { return utf8 }   // String(validating:) needs iOS 18
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            let code = (0x80...0x9F).contains(byte) ? cp1252High[Int(byte) - 0x80] : UInt32(byte)
            scalars.append(Unicode.Scalar(code) ?? "?")
        }
        return String(scalars)
    }

    /// Windows-1252 code points for bytes 0x80...0x9F (undefined bytes map to themselves).
    private static let cp1252High: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]
}
