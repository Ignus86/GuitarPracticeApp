import Foundation
@testable import TabImport

/// Builds zip archives in memory for tests. Entries are either stored (method 0)
/// or pre-deflated bytes produced by an external, independent compressor.
struct TestZipWriter {
    struct Entry {
        var path: String
        var content: [UInt8]
        /// Raw DEFLATE data for `content`; nil = stored.
        var deflated: [UInt8]?
    }

    var entries: [Entry] = []

    mutating func add(_ path: String, _ content: String) {
        entries.append(Entry(path: path, content: Array(content.utf8), deflated: nil))
    }

    mutating func add(_ path: String, content: [UInt8], deflated: [UInt8]) {
        entries.append(Entry(path: path, content: content, deflated: deflated))
    }

    func data(corruptCRC: Bool = false) -> Data {
        var out: [UInt8] = []
        var central: [UInt8] = []
        for entry in entries {
            let offset = out.count
            let payload = entry.deflated ?? entry.content
            let method: UInt16 = entry.deflated == nil ? 0 : 8
            var crc = CRC32.checksum(entry.content)
            if corruptCRC { crc ^= 0xFFFF }
            let name = Array(entry.path.utf8)

            out += le32(0x0403_4B50) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0)
            out += le32(crc) + le32(UInt32(payload.count)) + le32(UInt32(entry.content.count))
            out += le16(UInt16(name.count)) + le16(0) + name + payload

            central += le32(0x0201_4B50) + le16(20) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0)
            central += le32(crc) + le32(UInt32(payload.count)) + le32(UInt32(entry.content.count))
            central += le16(UInt16(name.count)) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(UInt32(offset)) + name
        }
        let centralOffset = out.count
        out += central
        out += le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        out += le32(UInt32(central.count)) + le32(UInt32(centralOffset)) + le16(0)
        return Data(out)
    }

    private func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) } }
}
