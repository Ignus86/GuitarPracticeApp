import Foundation
import Testing
import PracticeCore
import TabModel
import TabSynth
import Timeline
@testable import AudioCore

struct RingClockJumpTests {
    @Test func chunkStopsAtAClockJump() {
        let ring = TimedSampleRing(capacity: 1024, sampleRate: 1000)
        [Float](repeating: 1, count: 10).withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 10, time: 5) }
        // Engine restarted: the next block's clock jumps 2 s ahead.
        [Float](repeating: 2, count: 10).withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 10, time: 7) }
        let first = ring.read()
        #expect(first.samples == [Float](repeating: 1, count: 10) && first.time == 5)
        let second = ring.read()
        #expect(second.samples == [Float](repeating: 2, count: 10) && second.time == 7)
    }

    @Test func timeComesFromTheStampBeforeTheChunk() {
        let ring = TimedSampleRing(capacity: 1024, sampleRate: 1000)
        [Float](repeating: 1, count: 10).withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 10, time: 1) }
        _ = ring.read(maxFrames: 4)
        let rest = ring.read()
        #expect(abs((rest.time ?? 0) - 1.004) < 1e-9)
    }
}

struct MixerConcurrencyTests {
    @Test func setFromSeveralThreadsWhileRendering() {
        let mixer = PlaybackMixer(sampleRate: 1000)
        let done = AtomicCounter()
        let renderer = Thread {
            var out = [Float](repeating: 0, count: 64)
            while done.value == 0 {
                out.withUnsafeMutableBufferPointer { mixer.render(into: $0.baseAddress!, frames: 64, time: 0) }
            }
        }
        renderer.start()
        DispatchQueue.concurrentPerform(iterations: 4) { worker in
            for i in 0..<500 {
                mixer.set(ScheduledAudio(start: 0, samples: [Float](repeating: Float(i), count: 32)), for: PlaybackMixer.Track(rawValue: worker % 3)!)
                if i % 50 == 0 { mixer.collectRetired() }
            }
        }
        done.store(1)
        #expect(Bool(true))     // reaching here without a crash is the test
    }
}

struct MeterFixTests {
    @Test func thresholdsComeFromInitAndPeakResetsAtomically() {
        let meter = LevelMeter(clipLevel: 0.5, lowDB: -30)
        let block = [Float](repeating: 0.6, count: 32)
        block.withUnsafeBufferPointer { meter.measure($0.baseAddress!, count: 32) }
        let r = meter.read()
        #expect(meter.warning(for: r) == .clipping)
        #expect(meter.read().peak == 0)
        #expect(meter.warning(for: LevelMeter.Reading(peak: 0.1, rmsDB: -60), smoothedDB: -20) == nil)
    }
}

@MainActor
struct FakeLatencyTests {
    private func onsets(_ out: [Float], start: Double, sampleRate: Double) -> [Double] {
        var result: [Double] = []
        var last = -1_000_000
        for (i, v) in out.enumerated() where abs(v) > 0.05 && i - last > Int(0.05 * sampleRate) {
            result.append(start + Double(i) / sampleRate)
            last = i
        }
        return result
    }

    @Test func clicksAreHeardOnTimeDespiteOutputLatency() throws {
        let io = FakeAudioIO(sampleRate: sr, blockSize: 256, outputLatency: 0.012)
        try io.start()
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: true), sampleRate: sr)
        let start = io.earliestScheduleTime(lead: io.latency.scheduleLead)
        #expect(start > io.streamTime + io.latency.outputLatency)
        let plan = try #require(session.start(at: start))
        PlaybackPlanner(sampleRate: sr).apply(plan, to: io.mixer)
        io.pump(blocks: Int(4.5 * sr / 256))
        // Output sample i is heard at i/sr + outputLatency.
        let heard = onsets(io.output, start: io.latency.outputLatency, sampleRate: sr)
        let expected = plan.clicks(from: 0, to: 4).map(\.time)
        #expect(heard.count == expected.count)
        for (h, e) in zip(heard, expected) { #expect(abs(h - e) < 0.0005, "\(h) vs \(e)") }
    }

    @Test func hardwareLatencyIsCompensatedWithoutCalibration() throws {
        // 15 ms input latency reported by the hardware: stream times are corrected, residual latency 0.
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0)
        let guitar = TabSynth(sampleRate: sr).render(Performance.notes(for: session.timeline), duration: session.timeline.duration)
        let start = 0.5
        let io = FakeAudioIO(sampleRate: sr, input: [Float](repeating: 0, count: Int((start + session.countInDuration) * sr)) + guitar
                             + [Float](repeating: 0, count: Int(sr)), blockSize: 128, inputLatency: 0.015)
        try io.start()
        _ = session.start(at: start)
        var results: [PassResult] = []
        while session.state != .finished && io.streamTime < 10 {
            io.pump(blocks: 4)
            let chunk = io.input.read()
            if let t = chunk.time, !chunk.samples.isEmpty { session.process(chunk.samples, at: t) }
            results += session.tick(now: io.streamTime).newlyFinished
        }
        #expect(results.first?.result.summary.percentage == 100)
        #expect(abs(results.first?.result.summary.meanOffsetMs ?? 99) < 5)
    }

    @Test func volumesSetEverySlider() {
        let io = FakeAudioIO()
        io.setVolumes(guitar: 0.7, metronome: 0.3, guide: 0.5, backing: 0.4)
        #expect(io.guitarVolume == 0.7)
        #expect(io.mixer.gain(for: .countIn) == 0.3 && io.mixer.gain(for: .metronome) == 0.3 && io.mixer.gain(for: .guide) == 0.5)
        #expect(io.mixer.gain(for: .backingLead) == 0.4 && io.mixer.gain(for: .backing) == 0.4)
    }

    @Test func fakeDeviceFromWAVFile() throws {
        let data = WAVFile.data(samples: [0.1, 0.2, 0.3, 0.4], sampleRate: 44_100)
        let io = try #require(FakeAudioIO(wav: data, blockSize: 4))
        #expect(io.sampleRate == 44_100)
        try io.start()
        io.pump()
        #expect(io.input.read().samples == [0.1, 0.2, 0.3, 0.4])
    }
}

struct WAVFormatTests {
    private func pcm(bits: Int, channels: Int, frames: [[Int32]]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytesPer = bits / 8
        let dataBytes = UInt32(frames.count * channels * bytesPer)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(UInt16(channels)); u32(48_000)
        u32(UInt32(48_000 * channels * bytesPer)); u16(UInt16(channels * bytesPer)); u16(UInt16(bits))
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        for frame in frames { for s in frame { for b in 0..<bytesPer { d.append(UInt8(truncatingIfNeeded: s >> (8 * b))) } } }
        return d
    }

    @Test func sixteenBitStereoIsMixedDown() throws {
        let file = try #require(WAVFile.samples(from: pcm(bits: 16, channels: 2, frames: [[16_384, 0], [-32_768, -32_768]])))
        #expect(file.samples == [0.25, -1])
    }

    @Test func twentyFourBitMono() throws {
        let file = try #require(WAVFile.samples(from: pcm(bits: 24, channels: 1, frames: [[4_194_304], [-8_388_608]])))
        #expect(file.samples == [0.5, -1])
    }
}

struct DiagnosticRecorderTests {
    @Test func recordsChunksKeepingTheTimeline() throws {
        let recorder = DiagnosticRecorder(sampleRate: 1000)
        recorder.append(TimedSampleRing.Chunk(samples: [1, 2], time: 3, dropped: 0))
        recorder.append(TimedSampleRing.Chunk(samples: [3], time: 3.005, dropped: 3))
        let (wav, json) = try recorder.finish(clicks: [(3.0, true)], latency: 0.01, date: Date(timeIntervalSince1970: 0))
        #expect(WAVFile.samples(from: wav)?.samples == [1, 2, 0, 0, 0, 3])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let take = try decoder.decode(DiagnosticTake.self, from: json)
        #expect(take.startTime == 3 && take.droppedFrames == 3 && take.clicks == [3])
    }
}

@MainActor
struct CalibrationRunTests {
    @Test func measuresTheResidualLatencyFromPluckedNotes() throws {
        // The player plucks 25 ms after each click (the residual round trip the calibration must find).
        let io = FakeAudioIO(sampleRate: sr, blockSize: 256)
        try io.start()
        let run = CalibrationRun(sampleRate: sr, start: 0.5, clickCount: 6, interval: 0.6)
        io.mixer.set(run.clickTrack(sampleRate: sr), for: .countIn)
        let synth = TabSynth(sampleRate: sr)
        let notes = run.clickTimes.map { PerformedNote(time: $0 + 0.025, duration: 0.4, pitch: 57, string: 5) }
        io.feed(synth.render(notes, duration: 5))
        while !run.isComplete(analysedUntil: io.streamTime - 0.2) {
            io.pump(blocks: 8)
            run.process(io.input.read())
        }
        io.pump(blocks: Int(0.3 * sr / 256))
        run.process(io.input.read())
        let estimate = try #require(run.finish())
        #expect(abs(estimate.latency - 0.025) < 0.004, "\(estimate)")
        #expect(estimate.notesUsed >= 5)
    }
}
