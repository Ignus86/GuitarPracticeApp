import Foundation

/// WAV files: diagnostic recordings (32-bit float) and guitar input for the fake device (PCM 16/24/32-bit
/// or float, mono or multi-channel, mixed down to mono).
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

    /// Decodes a WAV file to mono float samples. Nil for unsupported or damaged files.
    public static func samples(from data: Data) -> (samples: [Float], sampleRate: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 44, Array(bytes[0..<4]) == Array("RIFF".utf8), Array(bytes[8..<12]) == Array("WAVE".utf8) else { return nil }
        func u32(_ i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        var i = 12
        var rate = 0, format: UInt16 = 0, bits = 0, channels = 0
        while i + 8 <= bytes.count {
            let id = String(decoding: bytes[i..<i + 4], as: UTF8.self)
            let size = Int(u32(i + 4))
            let body = i + 8
            guard size >= 0, body + size <= bytes.count else { return nil }
            if id == "fmt " && size >= 16 {
                format = u16(body); channels = Int(u16(body + 2)); rate = Int(u32(body + 4)); bits = Int(u16(body + 14))
                if format == 0xFFFE && size >= 26 { format = u16(body + 24) }        // WAVE_FORMAT_EXTENSIBLE sub-format
            } else if id == "data" {
                guard channels > 0, rate > 0 else { return nil }
                let bytesPerSample = bits / 8
                guard (format == 1 && [2, 3, 4].contains(bytesPerSample)) || (format == 3 && bytesPerSample == 4) else { return nil }
                let frameBytes = bytesPerSample * channels
                let frames = size / frameBytes
                var out = [Float](repeating: 0, count: frames)
                for f in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let p = body + f * frameBytes + c * bytesPerSample
                        let v: Float
                        switch (format, bytesPerSample) {
                        case (3, 4): v = Float(bitPattern: u32(p))
                        case (1, 2): v = Float(Int16(bitPattern: u16(p))) / 32_768
                        case (1, 3):
                            let raw = Int32(bitPattern: UInt32(bytes[p]) << 8 | UInt32(bytes[p + 1]) << 16 | UInt32(bytes[p + 2]) << 24)
                            v = Float(raw >> 8) / 8_388_608
                        default: v = Float(Int32(bitPattern: u32(p))) / 2_147_483_648
                        }
                        sum += v
                    }
                    out[f] = sum / Float(channels)
                }
                return (out, rate)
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
    /// Residual latency used by the session (calibration).
    public var latency: Double
    public var songID: String?
    public var phraseName: String?
    /// Frames lost to input dropouts while recording.
    public var droppedFrames: Int

    public init(date: Date, sampleRate: Double, startTime: Double, clicks: [Double], downbeats: [Bool], latency: Double,
                songID: String? = nil, phraseName: String? = nil, droppedFrames: Int = 0) {
        self.date = date
        self.sampleRate = sampleRate
        self.startTime = startTime
        self.clicks = clicks
        self.downbeats = downbeats
        self.latency = latency
        self.songID = songID
        self.phraseName = phraseName
        self.droppedFrames = droppedFrames
    }
}

/// Diagnostic mode: fed with the same chunks the analysis reads from the ring (the ring has one consumer),
/// it keeps the clean signal and produces the WAV and JSON files to send for new tests.
public final class DiagnosticRecorder {
    public let sampleRate: Double
    /// Longest recording kept (older audio is dropped), seconds.
    public let maxSeconds: Double
    private var samples: [Float] = []
    private var startTime: Double?
    private var dropped = 0

    public init(sampleRate: Double, maxSeconds: Double = 600) {
        self.sampleRate = sampleRate
        self.maxSeconds = maxSeconds
    }

    public func append(_ chunk: TimedSampleRing.Chunk) {
        dropped += chunk.dropped
        guard !chunk.samples.isEmpty else { return }
        if startTime == nil { startTime = chunk.time }
        if chunk.dropped > 0 { samples += [Float](repeating: 0, count: chunk.dropped) }   // keep the timeline
        samples += chunk.samples
        let limit = Int(maxSeconds * sampleRate)
        if samples.count > limit {
            let excess = samples.count - limit
            samples.removeFirst(excess)
            startTime = startTime.map { $0 + Double(excess) / sampleRate }
        }
    }

    public var recordedSeconds: Double { Double(samples.count) / sampleRate }

    /// The WAV file and its JSON metadata.
    public func finish(clicks: [(time: Double, isDownbeat: Bool)], latency: Double, songID: String? = nil,
                       phraseName: String? = nil, date: Date = Date()) throws -> (wav: Data, json: Data) {
        let take = DiagnosticTake(date: date, sampleRate: sampleRate, startTime: startTime ?? 0, clicks: clicks.map(\.time),
                                  downbeats: clicks.map(\.isDownbeat), latency: latency, songID: songID,
                                  phraseName: phraseName, droppedFrames: dropped)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (WAVFile.data(samples: samples, sampleRate: Int(sampleRate.rounded())), try encoder.encode(take))
    }
}
