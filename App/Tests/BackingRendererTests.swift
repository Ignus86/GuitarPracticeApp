import Foundation
import Testing
import AudioCore
import AudioEngine

/// The iOS backing-track renderer on real files (simulator): decoding, silence before the file, sample-rate
/// conversion and time-stretching must keep the music where the alignment says it is.
struct BackingRendererTests {
    /// 3 s at 44.1 kHz: silence, then a 50 ms burst at exactly 1.0 s, then silence.
    private func burstFile() throws -> URL {
        let rate = 44_100
        var samples = [Float](repeating: 0, count: 3 * rate)
        for i in 0..<(rate / 20) { samples[rate + i] = Float(0.6 * sin(Double(i) * 2 * .pi * 440 / Double(rate))) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("burst-\(UUID().uuidString).wav")
        try WAVFile.data(samples: samples, sampleRate: rate).write(to: url)
        return url
    }

    /// Onset of the burst (10 ms windows), printed so the CI log shows the real timing error.
    private func onset(_ samples: [Float], rate: Double = 48_000, _ label: String = #function) -> Double {
        let t = BackingPreparer.firstSound(in: samples, sampleRate: rate) ?? -1
        print("backing onset \(label): \(t)")
        return t
    }

    @Test func durationIsRead() throws {
        let url = try burstFile()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(abs((FileBackingRenderer.duration(of: url) ?? 0) - 3) < 0.01)
    }

    @Test func normalSpeedKeepsTheTimingAcrossSampleRates() async throws {
        let url = try burstFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let out = try await FileBackingRenderer(url: url).render(from: 0.5, duration: 2, rate: 1, sampleRate: 48_000)
        #expect(out.count == 96_000)
        #expect(abs(onset(out) - 0.5) < 0.015)
    }

    @Test func halfSpeedDoublesTimesWithoutShiftingThem() async throws {
        let url = try burstFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let out = try await FileBackingRenderer(url: url).render(from: 0, duration: 3, rate: 0.5, sampleRate: 48_000)
        #expect(out.count == 288_000)
        // Time-stretching smears the attack: CI measured 20 ms at half speed (10 ms windows); allow 30 ms.
        #expect(abs(onset(out) - 2.0) < 0.03)
    }

    @Test func fasterSpeedAndSilenceBeforeTheFile() async throws {
        let url = try burstFile()
        defer { try? FileManager.default.removeItem(at: url) }
        // From -1 s of audio at 1.25x: 0.8 s of silence, then the burst 1 s later in audio = 0.8 s → 1.6 s.
        let out = try await FileBackingRenderer(url: url).render(from: -1, duration: 3, rate: 1.25, sampleRate: 48_000)
        #expect(out.count == 115_200)
        #expect(abs(onset(out) - 1.6) < 0.03)
    }

    @Test func firstSoundSuggestsTheStart() async throws {
        let url = try burstFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let found = await FileBackingRenderer.firstSound(in: url)
        #expect(abs((found ?? 0) - 1.0) < 0.015)
    }

    @Test func unreadableFileThrows() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).mp3")
        await #expect(throws: BackingFileError.self) {
            _ = try await FileBackingRenderer(url: url).render(from: 0, duration: 1, rate: 1, sampleRate: 48_000)
        }
    }
}
