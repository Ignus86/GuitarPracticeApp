import Foundation
import Testing
@testable import TabImport

/// Raw DEFLATE fixtures produced by .NET `System.IO.Compression.DeflateStream` (an independent encoder).
enum DeflateFixtures {
    static let shortText = "hello hello hello hello"
    static let shortDeflated = "y0jNyclXyEAnAQ=="

    /// 60 lines `<Note id="i"><Fret>i%24</Fret><String>i%6</String></Note>`, joined by "\n" (3261 bytes).
    static var longText: String {
        (1...60).map { "<Note id=\"\($0)\"><Fret>\($0 % 24)</Fret><String>\($0 % 6)</String></Note>" }.joined(separator: "\n")
    }
    static let longDeflated = "nZQ7asRAEAVzn8LsBXb6Nx8YK3ToxFfwYjaxYdH9MWs8vdBBY71IEqgCvSnVfPveL8/Xj5cTnbb5ervsG83z73W+77fr1+f9+e9unu9vb0/TIV4QB4gTSBYkAZIE0gVpgDSBbEEWIEuguqAaoJJAbUHtwHp9Qf3AemNB48B6VPx0y4H96CFFtCJbkFwLil5kG5KLQdGMbEVyNSi6ke1ILgdFO9IlXQ+KfqRLuiAUDUmXdEUoOpIu6ZJQtCT9m90SjpZkS7JbwtGSbEl+xCNaki3JbglHS7Il2S2Jn5YNyQZVsSJZ5IZ0kTsSRh5IGaUgaRRC2iiMxFEEqaMoVEcxqI5SoTpKg+ooHaqjDKiOWqA6KkF1VIbqqALVURWqoxpUR61QHbVBddSO1FEHUkcrSB2NkDoaI3U0QepoitTRDKmjVaSO1pA6WofqaAOqYy3/r+MP"

    static func bytes(_ base64: String) -> [UInt8] { [UInt8](Data(base64Encoded: base64)!) }
}

struct InflateTests {
    @Test func decodesFixedHuffmanStream() throws {
        let out = try Inflate.decompress(DeflateFixtures.bytes(DeflateFixtures.shortDeflated))
        #expect(String(decoding: out, as: UTF8.self) == DeflateFixtures.shortText)
    }

    @Test func decodesDynamicHuffmanStream() throws {
        let out = try Inflate.decompress(DeflateFixtures.bytes(DeflateFixtures.longDeflated))
        #expect(out.count == 3261)
        #expect(String(decoding: out, as: UTF8.self) == DeflateFixtures.longText)
    }

    @Test func decodesStoredBlocks() throws {
        // Two stored blocks: "abc" (not final) + "de" (final).
        let stream: [UInt8] = [0x00, 0x03, 0x00, 0xFC, 0xFF, 0x61, 0x62, 0x63,
                               0x01, 0x02, 0x00, 0xFD, 0xFF, 0x64, 0x65]
        #expect(try Inflate.decompress(stream) == Array("abcde".utf8))
    }

    @Test func rejectsTruncatedStream() {
        let truncated = Array(DeflateFixtures.bytes(DeflateFixtures.longDeflated).prefix(40))
        #expect(throws: Inflate.Failure.unexpectedEnd) { try Inflate.decompress(truncated) }
    }

    @Test func rejectsInvalidBlockType() {
        #expect(throws: Inflate.Failure.invalidBlockType) { try Inflate.decompress([0x07]) }
    }

    @Test func rejectsBadStoredLength() {
        #expect(throws: Inflate.Failure.invalidStoredLength) {
            try Inflate.decompress([0x01, 0x03, 0x00, 0x00, 0x00, 0x61, 0x62, 0x63])
        }
    }

    @Test func enforcesOutputLimit() {
        #expect(throws: Inflate.Failure.outputTooLarge) {
            try Inflate.decompress(DeflateFixtures.bytes(DeflateFixtures.longDeflated), maxOutputSize: 100)
        }
    }
}

struct ZipArchiveTests {
    @Test func crc32KnownValue() {
        #expect(CRC32.checksum(Array("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func readsStoredAndDeflatedEntries() throws {
        var writer = TestZipWriter()
        writer.add("VERSION", "7.0")
        writer.add("Content/score.gpif", content: Array(DeflateFixtures.longText.utf8),
                   deflated: DeflateFixtures.bytes(DeflateFixtures.longDeflated))
        let archive = try ZipArchive(bytes: [UInt8](writer.data()))

        #expect(archive.entries.map(\.path) == ["VERSION", "Content/score.gpif"])
        #expect(try archive.extract(#require(archive.entry(named: "VERSION"))) == Array("7.0".utf8))
        let score = try archive.extract(#require(archive.entry(named: "Content/score.gpif")))
        #expect(String(decoding: score, as: UTF8.self) == DeflateFixtures.longText)
    }

    @Test func detectsChecksumMismatch() throws {
        var writer = TestZipWriter()
        writer.add("a.txt", "hello")
        let archive = try ZipArchive(bytes: [UInt8](writer.data(corruptCRC: true)))
        #expect(throws: ZipArchive.Failure.checksumMismatch("a.txt")) {
            try archive.extract(archive.entries[0])
        }
    }

    @Test func rejectsNonZipAndTruncatedData() {
        #expect(throws: ZipArchive.Failure.notAZip) { try ZipArchive(bytes: Array("not a zip file at all, really".utf8)) }
        var writer = TestZipWriter()
        writer.add("a.txt", "hello")
        let bytes = [UInt8](writer.data())
        #expect(throws: (any Error).self) { try ZipArchive(bytes: Array(bytes.suffix(30))) }
    }
}
