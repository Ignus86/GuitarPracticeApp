import Foundation

/// Diagnostic mode: the clean input signal saved as a WAV file, plus the click times and the take
/// metadata as JSON next to it, so real takes can be turned into new automatic tests.
public enum WAVFile {
    /// 32-bit float mono WAV (format 3, IEEE float).
    public static func data(samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataBytes = UInt32(samples.count * 4)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(3); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 4)); u16(4); u16(32)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        for s in samples { withUnsafeBytes(of: s.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    /// Reads back a file written by `data(samples:sampleRate:)` (tests use real recordings this way).
    public static func samples(from data: Data) -> (samples: [Float], sampleRate: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 44, Array(bytes[0..<4]) == Array("RIFF".utf8), Array(bytes[8..<12]) == Array("WAVE".utf8) else { return nil }
        func u32(_ i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        var i = 12
        var rate = 0, format: UInt16 = 0, bits: UInt16 = 0, channels: UInt16 = 0
        while i + 8 <= bytes.count {
            let id = String(decoding: bytes[i..<i + 4], as: UTF8.self)
            let size = Int(u32(i + 4))
            let body = i + 8
            guard body + size <= bytes.count else { return nil }
            if id == "fmt " && size >= 16 {
                format = u16(body); channels = u16(body + 2); rate = Int(u32(body + 4)); bits = u16(body + 14)
            } else if id == "data" {
                guard format == 3, bits == 32, channels == 1 else { return nil }
                let samples = stride(from: body, to: body + size - 3, by: 4).map { Float(bitPattern: u32($0)) }
                return (samples, rate)
            }
            i = body + size + (size & 1)
        }
        return nil
    }
}

/// Metadata saved with a diagnostic recording.
public struct DiagnosticTake: Sendable, Codable, Hashable {
    public var date: Date
    public var sampleRate: Double
    /// Stream time of the first recorded sample.
    public var startTime: Double
    /// Click times (stream time) the player heard, and whether each was a downbeat.
    public var clicks: [Double]
    public var downbeats: [Bool]
    public var latency: Double
    public var songID: String?
    public var phraseName: String?

    public init(date: Date, sampleRate: Double, startTime: Double, clicks: [Double], downbeats: [Bool], latency: Double,
                songID: String? = nil, phraseName: String? = nil) {
        self.date = date
        self.sampleRate = sampleRate
        self.startTime = startTime
        self.clicks = clicks
        self.downbeats = downbeats
        self.latency = latency
        self.songID = songID
        self.phraseName = phraseName
    }
}
