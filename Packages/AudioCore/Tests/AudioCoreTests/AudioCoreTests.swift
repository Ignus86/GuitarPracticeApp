import Foundation
import Testing
import PracticeCore
import TabModel
import TabSynth
import Timeline
@testable import AudioCore

private func write(_ ring: TimedSampleRing, _ values: [Float], time: Double) {
    values.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: values.count, time: time) }
}

struct RingTests {
    @Test func readsWhatWasWrittenWithTimes() {
        let ring = TimedSampleRing(capacity: 1024, sampleRate: 1000)
        write(ring, [1, 2, 3], time: 10)
        write(ring, [4, 5], time: 10.003)
        let chunk = ring.read()
        #expect(chunk.samples == [1, 2, 3, 4, 5])
        #expect(chunk.time == 10)
        #expect(chunk.dropped == 0)
        write(ring, [6], time: 10.005)
        #expect(ring.read().time == 10.005)
    }

    @Test func wrapsAround() {
        let ring = TimedSampleRing(capacity: 64, sampleRate: 1000)
        var expected: [Float] = []
        var next: Float = 0
        for _ in 0..<10 {
            let block = (0..<40).map { _ -> Float in next += 1; return next }
            write(ring, block, time: Double(next))
            expected = block
            #expect(ring.read().samples == expected)
        }
    }

    @Test func overrunReportsDroppedFramesAndResyncs() {
        let ring = TimedSampleRing(capacity: 64, sampleRate: 1000)
        for b in 0..<4 { write(ring, [Float](repeating: Float(b), count: 32), time: Double(b) * 0.032) }   // 128 frames into 64
        let chunk = ring.read()
        #expect(chunk.dropped == 64)
        #expect(chunk.samples.count == 64)
        #expect(chunk.samples.first == 2)
        #expect(abs((chunk.time ?? 0) - 0.064) < 1e-9)
    }

    @Test func maxFramesAndEmptyReads() {
        let ring = TimedSampleRing(capacity: 64, sampleRate: 1000)
        #expect(ring.read().samples.isEmpty)
        write(ring, [1, 2, 3, 4], time: 0)
        #expect(ring.read(maxFrames: 3).samples == [1, 2, 3])
        #expect(ring.availableFrames == 1)
        #expect(ring.read().samples == [4])
    }

    @Test(arguments: [4096, 64])
    func concurrentProducerAndConsumerStayInOrder(capacity: Int) {
        let ring = TimedSampleRing(capacity: capacity, sampleRate: 48_000)
        let total = 400_000
        let producer = Thread {
            var buffer = [Float](repeating: 0, count: 128)
            var value: Float = 0
            var written = 0
            while written < total {
                for i in 0..<128 { buffer[i] = value; value += 1 }
                buffer.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 128, time: Double(written) / 48_000) }
                written += 128
                if capacity > 64 && written % 4096 == 0 { Thread.sleep(forTimeInterval: 0.0002) }
            }
        }
        producer.start()
        var received = 0
        var dropped = 0
        var last: Float = -1
        var ordered = true
        var timesOK = true
        let deadline = Date().addingTimeInterval(20)
        while received + dropped < total && Date() < deadline {
            let chunk = ring.read()
            dropped += chunk.dropped
            if let t = chunk.time, let first = chunk.samples.first { if abs(t - Double(first) / 48_000) > 1e-6 { timesOK = false } }
            for v in chunk.samples {
                if v <= last { ordered = false }
                last = v
            }
            received += chunk.samples.count
            if chunk.samples.isEmpty { Thread.sleep(forTimeInterval: 0.0001) }
        }
        #expect(ordered)
        #expect(timesOK)
        #expect(received + dropped == total)
        if capacity == 64 { #expect(dropped > 0, "the small ring must overrun") }
    }
}

struct MixerTests {
    private func render(_ mixer: PlaybackMixer, frames: Int, time: Double) -> [Float] {
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { mixer.render(into: $0.baseAddress!, frames: frames, time: time) }
        return out
    }

    @Test func oneShotLandsOnTheRightSample() {
        let mixer = PlaybackMixer(sampleRate: 1000)
        mixer.set(ScheduledAudio(start: 1.005, samples: [1, 2, 3]), for: .countIn)
        let out = render(mixer, frames: 10, time: 1.0)
        #expect(out == [0, 0, 0, 0, 0, 1, 2, 3, 0, 0])
        #expect(render(mixer, frames: 4, time: 1.006) == [2, 3, 0, 0])
        #expect(render(mixer, frames: 4, time: 2) == [0, 0, 0, 0])
    }

    @Test func repeatingTrackFollowsPeriodAndCount() {
        let mixer = PlaybackMixer(sampleRate: 1000)
        mixer.set(ScheduledAudio(start: 0, samples: [1, 1], period: 0.005, repeats: 2), for: .metronome)
        #expect(render(mixer, frames: 15, time: 0) == [1, 1, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test func unlimitedRepeatsAndGain() {
        let mixer = PlaybackMixer(sampleRate: 1000)
        mixer.set(ScheduledAudio(start: 0, samples: [1], period: 0.003, repeats: 0), for: .guide)
        mixer.setGain(0.5, for: .guide)
        #expect(render(mixer, frames: 9, time: 30) == [0.5, 0, 0, 0.5, 0, 0, 0.5, 0, 0])
        mixer.setGain(.nan, for: .guide)
        #expect(mixer.gain(for: .guide) == 1)
    }

    @Test func tracksAreSummedAndCanBeCleared() {
        let mixer = PlaybackMixer(sampleRate: 1000)
        mixer.set(ScheduledAudio(start: 0, samples: [1, 1]), for: .countIn)
        mixer.set(ScheduledAudio(start: 0, samples: [2]), for: .guide)
        #expect(render(mixer, frames: 2, time: 0) == [3, 1])
        mixer.set(nil, for: .guide)
        #expect(render(mixer, frames: 2, time: 0) == [1, 1])
    }
}

struct MeterTests {
    @Test func peakRMSAndWarnings() {
        let meter = LevelMeter()
        let loud = [Float](repeating: 0.99, count: 64)
        loud.withUnsafeBufferPointer { meter.measure($0.baseAddress!, count: 64) }
        let r = meter.read()
        #expect(r.peak == 0.99 && abs(r.rmsDB - 20 * log10(0.99)) < 0.01)
        #expect(meter.warning(for: r) == .clipping)
        #expect(meter.read().peak == 0)                     // reset after reading
        let quiet = [Float](repeating: 0.001, count: 64)
        quiet.withUnsafeBufferPointer { meter.measure($0.baseAddress!, count: 64) }
        #expect(meter.warning(for: meter.read()) == .tooLow)
        let good = [Float](repeating: 0.2, count: 64)
        good.withUnsafeBufferPointer { meter.measure($0.baseAddress!, count: 64) }
        #expect(meter.warning(for: meter.read()) == nil)
    }
}

// MARK: - Planner and fake device with a real practice session

let sr = 48_000.0

func song() -> Song {
    let pitches = [(1, 5), (1, 8), (2, 5), (2, 8), (3, 5), (3, 7), (2, 8), (1, 5)]
    let beats = pitches.map { Beat(duration: Duration(.eighth), notes: [Note(string: $0.0, fret: $0.1)]) }
    return Song(masterBars: [MasterBar()], tempoChanges: [TempoChange(barIndex: 0, bpm: 120)],
                tracks: [Track(bars: [Bar(voices: [Voice(beats: beats)])])])
}

let phrase = Phrase(songID: "s", name: "p", trackIndex: 0, firstBar: 0, lastBar: 0)

@MainActor
struct PlannerTests {
    /// Onset times (seconds) of clicks in a rendered output.
    private func onsets(_ out: [Float], start: Double) -> [Double] {
        var result: [Double] = []
        var lastHit = -1_000_000
        for (i, v) in out.enumerated() where abs(v) > 0.05 && i - lastHit > Int(0.05 * sr) {
            result.append(start + Double(i) / sr)
            lastHit = i
        }
        return result
    }

    @Test func clicksArePlayedAtScheduledTimes() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true, metronome: true), sampleRate: sr)
        let io = FakeAudioIO(sampleRate: sr, startTime: 0)
        try io.start()
        let plan = try #require(session.start(at: 0.1))
        PlaybackPlanner(sampleRate: sr).apply(plan, to: io.mixer)
        io.pump(blocks: Int(6.2 * sr / 256))
        let played = onsets(io.output, start: 0)
        let expected = plan.clicks(from: 0, to: io.streamTime).map(\.time)
        #expect(played.count == expected.count, "\(played) vs \(expected)")
        for (p, e) in zip(played, expected) { #expect(abs(p - e) < 0.0005, "\(p) vs \(e)") }
    }

    @Test func guideIsRenderedAndRepeated() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true, metronome: false, guide: true), sampleRate: sr)
        let plan = try #require(session.start(at: 0))
        let tracks = PlaybackPlanner(sampleRate: sr).tracks(for: plan)
        let guide = try #require(tracks.guide)
        #expect(guide.start == plan.firstPassStart && guide.period == plan.passDuration && guide.repeats == 0)
        #expect(tracks.metronome == nil)
        #expect(tracks.countIn != nil)
    }
}

@MainActor
struct FakeDeviceTests {
    @Test func practiceSessionThroughRingAndFakeDevice() throws {
        // The guitar plays the phrase after the count-in; the input reaches the ring 20 ms late.
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr, latency: 0.02)
        let guitar = TabSynth(sampleRate: sr).render(Performance.notes(for: session.timeline), duration: session.timeline.duration)
        let input = [Float](repeating: 0, count: Int((0.5 + session.countInDuration + 0.02) * sr)) + guitar
            + [Float](repeating: 0, count: Int(sr))
        let io = FakeAudioIO(sampleRate: sr, input: input, blockSize: 128)
        try io.start()
        io.pump(blocks: Int(0.5 * sr / 128))
        let plan = try #require(session.start(at: io.streamTime))
        PlaybackPlanner(sampleRate: sr).apply(plan, to: io.mixer)
        _ = io.input.read()                                    // discard pre-take audio
        var finished: [PassResult] = []
        while session.state != .finished && io.streamTime < 10 {
            io.pump(blocks: 4)
            let chunk = io.input.read()
            if let t = chunk.time, !chunk.samples.isEmpty { session.process(chunk.samples, at: t) }
            finished += session.tick(now: io.streamTime).newlyFinished
        }
        #expect(finished.count == 1)
        #expect(finished.first?.result.summary.percentage == 100)
        #expect(abs(finished.first?.result.summary.meanOffsetMs ?? 99) < 5)
    }

    @Test func eventsAreForwarded() {
        let io = FakeAudioIO()
        var received: [AudioEvent] = []
        io.onEvent = { received.append($0) }
        io.send(.interrupted)
        io.send(.interruptionEnded(shouldResume: true))
        #expect(received == [.interrupted, .interruptionEnded(shouldResume: true)])
    }
}

struct DiagnosticTests {
    @Test func wavRoundTrip() throws {
        let samples: [Float] = [0, 0.5, -0.25, 1, -1]
        let data = WAVFile.data(samples: samples, sampleRate: 48_000)
        #expect(data.count == 44 + 20)
        let back = try #require(WAVFile.samples(from: data))
        #expect(back.samples == samples && back.sampleRate == 48_000)
        #expect(WAVFile.samples(from: Data([1, 2, 3])) == nil)
    }

    @Test func takeMetadataRoundTrip() throws {
        let take = DiagnosticTake(date: Date(timeIntervalSince1970: 5), sampleRate: 48_000, startTime: 1, clicks: [1, 1.5], downbeats: [true, false], latency: 0.02)
        #expect(try JSONDecoder().decode(DiagnosticTake.self, from: JSONEncoder().encode(take)) == take)
    }
}
