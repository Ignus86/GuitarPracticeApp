import Foundation
import Testing
import PracticeCore
import Scoring
import TabSynth
@testable import AudioCore

@MainActor
struct PracticeRunnerTests {
    /// Fake device whose guitar plays the phrase perfectly, starting at the first pass of a take started now.
    private func device(for session: PracticeSession, passes: Int = 1) -> FakeAudioIO {
        let guitar = TabSynth(sampleRate: sr).render(Performance.notes(for: session.timeline), duration: session.timeline.duration)
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        let start = io.earliestScheduleTime(lead: io.latency.scheduleLead) + session.countInDuration
        var input = [Float](repeating: 0, count: Int((start * sr).rounded()))
        for _ in 0..<passes { input += guitar + [Float](repeating: 0, count: max(0, Int(session.timeline.duration * sr) - guitar.count)) }
        io.feed(input + [Float](repeating: 0, count: Int(sr)))
        return io
    }

    @Test func aTakeIsPlayedScoredAndReported() async throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(metronome: true), sampleRate: sr)
        let io = device(for: session)
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false)
        var reported: [PassResult] = []
        runner.onPassFinished = { reported.append($0) }
        try await runner.start()
        #expect(runner.mode == .practicing)
        #expect(try #require(runner.position(at: io.streamTime)) < 0)          // count-in
        while runner.mode == .practicing && io.streamTime < 10 {
            io.pump(blocks: 8)
            await runner.update()
        }
        #expect(runner.mode == .finished)
        #expect(reported.count == 1)
        #expect(reported.first?.result.summary.percentage == 100)
        #expect(runner.outcomes.values.allSatisfy { $0 == .perfect })
        #expect(io.mixer.gain(for: .metronome) >= 0)
        runner.close()
    }

    @Test func interruptionPausesAndResumeRestartsWithCountIn() async throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr)
        let io = device(for: session)
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false)
        try await runner.start()
        io.pump(blocks: 40)
        await runner.update()
        await runner.handle(.interrupted)
        #expect(runner.mode == .paused && runner.pauseReason == .interrupted)
        #expect(runner.position(at: io.streamTime) == nil)
        await runner.handle(.interruptionEnded(shouldResume: true))
        #expect(runner.mode == .paused)                                         // resumes with a tap only
        try await runner.resume()
        #expect(runner.mode == .practicing)
        #expect(try #require(runner.position(at: io.streamTime)) < 0)          // count-in again
        await runner.stop()
        #expect(runner.mode == .finished)
        runner.close()
    }

    @Test func listenPlaysTheGuideOnceAndEnds() async throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let io = FakeAudioIO(sampleRate: sr, blockSize: 256)
        let runner = PracticeRunner(audio: io, session: session, automaticUpdates: false)
        try runner.listen()
        #expect(runner.mode == .listening)
        io.pump(blocks: Int((session.countInDuration + session.timeline.duration + 1) * sr / 256))
        #expect(io.output.contains { abs($0) > 0.01 })                         // the guide was heard
        await runner.update()
        #expect(runner.mode == .idle)
        runner.close()
    }

    @Test func positionLoopsAndStopsAfterTheLastPass() throws {
        let session = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(), sampleRate: sr)
        let once = try #require(session.start(at: 1))
        let d = once.passDuration
        #expect(PracticeRunner.position(of: once, at: once.firstPassStart - 0.5) == -0.5)
        #expect(PracticeRunner.position(of: once, at: once.firstPassStart + d + 3) == d)
        let loopSession = try PracticeSession(song: song(), phrase: phrase, settings: PracticeSettings(loop: true), sampleRate: sr)
        let looped = try #require(loopSession.start(at: 1))
        #expect(abs(PracticeRunner.position(of: looped, at: looped.firstPassStart + 2 * d + 0.25) - 0.25) < 1e-9)
    }

    @Test func calibrationMeasuresTheResidualLatency() async throws {
        // The player answers every click 30 ms late (pluck rendered by the synth).
        let io = FakeAudioIO(sampleRate: sr, blockSize: 128)
        let start = io.earliestScheduleTime(lead: io.latency.scheduleLead)
        let pluck = TabSynth(sampleRate: sr).render([PerformedNote(time: 0, duration: 0.4, pitch: 57)], duration: 0.6)
        var input = [Float](repeating: 0, count: Int(((start + 0.03) * sr).rounded()))
        for _ in 0..<8 {
            input += pluck + [Float](repeating: 0, count: Int(0.75 * sr) - pluck.count)
        }
        io.feed(input + [Float](repeating: 0, count: Int(sr)))
        let estimate = try await LatencyCalibration.run(on: io, pump: { io.pump(blocks: 16) })
        let latency = try #require(estimate?.latency)
        #expect(abs(latency - 0.03) < 0.006, "\(latency)")
        #expect(io.mixer.gain(for: .countIn) >= 0)
    }
}
