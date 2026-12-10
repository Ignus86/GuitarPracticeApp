import Foundation
import Testing
import PracticeCore
@testable import AudioCore

struct BackingRenderTests {
    @Test func sameRateAndSampleRateIsACopy() async throws {
        let source: [Float] = (0..<100).map { Float($0) }
        let out = try await SampleBackingRenderer(samples: source, sampleRate: 100).render(from: 0.2, duration: 0.5, rate: 1, sampleRate: 100)
        #expect(out == Array(source[20..<70]))
    }

    @Test func doubleRateHalvesTheLength() async throws {
        let source: [Float] = (0..<100).map { Float($0) }
        let out = try await SampleBackingRenderer(samples: source, sampleRate: 100).render(from: 0, duration: 1, rate: 2, sampleRate: 100)
        #expect(out.count == 50)
        #expect(out[10] == 20)
    }

    @Test func beforeAndAfterTheFileIsSilence() async throws {
        let source = [Float](repeating: 1, count: 100)
        let out = try await SampleBackingRenderer(samples: source, sampleRate: 100).render(from: -0.5, duration: 2, rate: 1, sampleRate: 100)
        #expect(out.count == 200)
        #expect(out[0..<50].allSatisfy { $0 == 0 })
        #expect(out[50..<149].allSatisfy { $0 == 1 })
        #expect(out[151...].allSatisfy { $0 == 0 })
    }

    @Test func preparedBackingSplitsLeadAndPassExactly() async throws {
        let source = [Float](repeating: 0.5, count: 48_000 * 4)
        let segment = BackingSegment(audioStart: 0, stretch: 1, leadDuration: 1, passDuration: 2)
        let prepared = try await BackingPreparer.prepare(segment, renderer: SampleBackingRenderer(samples: source, sampleRate: 48_000),
                                                         sampleRate: 48_000)
        #expect(prepared.lead.count == 48_000)
        #expect(prepared.pass.count == 96_000)
        #expect(prepared.pass[200] == 0.5)
        #expect(prepared.pass[0] == 0)                                     // faded in
        #expect(prepared.pass[prepared.pass.count - 1] == 0)                                   // faded: no click when looping
    }

    @Test func shortRecordingIsPaddedWithSilence() async throws {
        let segment = BackingSegment(audioStart: 0, stretch: 1, leadDuration: 0, passDuration: 1)
        let prepared = try await BackingPreparer.prepare(segment, renderer: SampleBackingRenderer(samples: [1, 1], sampleRate: 100),
                                                         sampleRate: 100)
        #expect(prepared.pass.count == 100)
        #expect(prepared.lead.count == 0)
    }

    @Test func passPiecesComeFromTheirOwnPlaceInTheRecording() async throws {
        // Recording: second n has value n. Lead 1 s from 2 s; pass = 1 s from 4 s, then 2 s from 8 s.
        let source = (0..<1200).map { Float($0 / 100) }
        let segment = BackingSegment(audioStart: 2, stretch: 1, leadDuration: 1,
                                     pieces: [BackingPiece(audioStart: 4, outputDuration: 1), BackingPiece(audioStart: 8, outputDuration: 2)])
        let prepared = try await BackingPreparer.prepare(segment, renderer: SampleBackingRenderer(samples: source, sampleRate: 100),
                                                         sampleRate: 100)
        #expect(prepared.lead.count == 100 && prepared.lead[50] == 2)
        #expect(prepared.pass.count == 300)
        #expect(prepared.pass[50] == 4)
        #expect(prepared.pass[150] == 8 && prepared.pass[250] == 9)
    }

    @Test func tooLongBackingIsRefused() async {
        let segment = BackingSegment(audioStart: 0, stretch: 1, leadDuration: 0, passDuration: BackingPreparer.maxSeconds + 1)
        await #expect(throws: BackingError.tooLong) {
            _ = try await BackingPreparer.prepare(segment, renderer: SampleBackingRenderer(samples: [], sampleRate: 100), sampleRate: 100)
        }
    }

    @Test func firstSoundFindsWhereTheMusicStarts() {
        let rate = 8_000.0
        let silence = [Float](repeating: 0.0001, count: Int(1.25 * rate))
        let music = (0..<Int(rate)).map { Float(0.5 * sin(Double($0) * 0.3)) }
        let found = BackingPreparer.firstSound(in: silence + music, sampleRate: rate)
        #expect(abs((found ?? 0) - 1.25) < 0.011)
        #expect(BackingPreparer.firstSound(in: [Float](repeating: 0, count: 1000), sampleRate: rate) == nil)
    }
}

@MainActor
struct BackingRunnerTests {
    private func value(_ io: FakeAudioIO, at time: Double) -> Float {
        io.output[Int((time * sr).rounded())]
    }

    @Test func backingPlaysUnderTheCountInThenEveryPass() async throws {
        let settings = PracticeSettings(loop: true, metronome: false, guide: false)
        let session = try PracticeSession(song: song(), phrase: phrase, settings: settings, sampleRate: sr)
        let countIn = session.countInDuration, pass = session.timeline.duration
        let backing = PreparedBacking(lead: [Float](repeating: 0.25, count: Int((countIn * sr).rounded())),
                                      pass: [Float](repeating: 0.5, count: Int((pass * sr).rounded())))
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        io.feed([Float](repeating: 0, count: Int((countIn + 3 * pass + 2) * sr)))
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false, backing: backing)
        #expect(runner.hasBacking)
        let start = io.earliestScheduleTime(lead: io.latency.scheduleLead)
        try await runner.start()
        io.pump(blocks: Int((start + countIn + 2.5 * pass) * sr) / 128)
        #expect(value(io, at: start - 0.01) == 0)
        #expect(value(io, at: start + 0.05) == 0.25)                       // lead under the count-in
        #expect(value(io, at: start + countIn + 0.05) == 0.5)               // first pass
        #expect(value(io, at: start + countIn + pass + 0.05) == 0.5)        // looped
        await runner.stop()
        #expect(isSilent(io))
        await runner.close()
    }

    @Test func resumeAfterAPausePlaysTheLeadAgain() async throws {
        let settings = PracticeSettings(loop: true, metronome: false, guide: false)
        let session = try PracticeSession(song: song(), phrase: phrase, settings: settings, sampleRate: sr)
        let countIn = session.countInDuration, pass = session.timeline.duration
        let backing = PreparedBacking(lead: [Float](repeating: 0.25, count: Int((countIn * sr).rounded())),
                                      pass: [Float](repeating: 0.5, count: Int((pass * sr).rounded())))
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        io.feed([Float](repeating: 0, count: Int((2 * countIn + 2 * pass + 4) * sr)))
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false, backing: backing)
        try await runner.start()
        io.pump(blocks: Int((countIn + 1) * sr) / 128)
        await runner.pause()
        #expect(isSilent(io))                                               // nothing plays while paused
        let resumeAt = io.earliestScheduleTime(lead: io.latency.scheduleLead)
        try await runner.resume()
        io.pump(blocks: Int((resumeAt - io.streamTime + countIn + 0.5) * sr) / 128 + 1)
        #expect(value(io, at: resumeAt + 0.05) == 0.25)                     // lead again under the new count-in
        #expect(value(io, at: resumeAt + countIn + 0.05) == 0.5)
        await runner.close()
    }

    @Test func listenPlaysThePassWithoutTheLead() async throws {
        let settings = PracticeSettings(metronome: false, guide: false)
        let session = try PracticeSession(song: song(), phrase: phrase, settings: settings, sampleRate: sr)
        let pass = session.timeline.duration
        let backing = PreparedBacking(lead: [Float](repeating: 0.25, count: 1000),
                                      pass: [Float](repeating: 0.5, count: Int((pass * sr).rounded())))
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        io.mixer.setGain(0, for: .guide)                                    // "Ascolta" always plays the guide
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false, backing: backing)
        let start = io.earliestScheduleTime(lead: io.latency.scheduleLead)
        try runner.listen()
        io.pump(blocks: Int((start + pass + 1) * sr) / 128)
        #expect(value(io, at: start + 0.05) == 0.5)
        #expect(!io.output.contains(0.25))
        #expect(value(io, at: start + pass + 0.5) == 0)                     // played once
        await runner.close()
    }

    @Test func listenWithTheMetronomeOnPlaysClicks() async throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: true, guide: false),
                                          sampleRate: sr)
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false)
        try runner.listen()
        io.pump(blocks: Int((session.timeline.duration + 1) * sr) / 128)
        #expect(io.output.contains { abs($0) > 0.1 })
        await runner.close()
    }

    private func isSilent(_ io: FakeAudioIO) -> Bool {
        let before = io.output.count
        io.pump(blocks: Int(sr) / io.blockSize)
        return io.output[before...].allSatisfy { $0 == 0 }
    }
}
